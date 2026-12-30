import Foundation

/// Sandboxed, zero-dependency Lua subset interpreter designed for real-time radio control
/// (repeaters, CW beacons, cross-band bridges, squelch/hang-time automation).
/// Enforces a strict per-call instruction budget so user scripts can never stall the DSP thread.
public final class RadioLuaRuntime: @unchecked Sendable {
    public static let builtinRepeaterScript = """
    -- ANA-LINE Built-in Repeater (Lua)
    state = state or "IDLE"

    function on_rx_frame(rx, tx, radio)
      local squelch_dbm = radio.param("squelch_dbm", -95.0)
      local snr_min_db = radio.param("snr_min_db", 6.0)
      local hang_ms = radio.param("hang_ms", 1200)
      local roger_hz = radio.param("roger_hz", 1000)
      local roger_ms = radio.param("roger_ms", 120)
      local min_offset_hz = radio.param("min_offset_hz", 100000)

      if math.abs(tx.freq - rx.freq) < min_offset_hz then
        tx.enabled = false
        radio.unroute_audio()
        state = "OFFSET_ERR"
        radio.set_status(state)
        return
      end

      if rx.rssi >= squelch_dbm and rx.snr >= snr_min_db then
        tx.enabled = true
        radio.route_audio(1.0)
        radio.timer_reset("hang", hang_ms)
        state = "REPEATING"
      elseif state == "REPEATING" then
        radio.unroute_audio()
        radio.beep(roger_hz, roger_ms)
        state = "HANG"
      elseif state == "HANG" and radio.timer_expired("hang") then
        tx.enabled = false
        state = "IDLE"
      end

      radio.set_status(state)
    end
    """

    public static let builtinCWBeaconScript = """
    -- ANA-LINE Built-in CW Beacon (Lua)
    function on_rx_frame(rx, tx, radio)
      local interval_ms = radio.param("interval_ms", 10000)
      local tx_ms = radio.param("tx_ms", 3000)

      if radio.timer_expired("beacon") then
        tx.enabled = true
        radio.timer_reset("beacon", interval_ms)
        radio.timer_reset("tx_window", tx_ms)
        radio.set_status("BEACON_TX")
      elseif radio.timer_expired("tx_window") then
        tx.enabled = false
        radio.set_status("BEACON_WAIT")
      end
    end
    """

    public static func presetScript(named preset: String) -> String {
        switch preset.lowercased() {
        case "cw_beacon", "beacon":
            return builtinCWBeaconScript
        default:
            return builtinRepeaterScript
        }
    }

    public struct RXSnapshot: Sendable {
        public var rssiDbm: Double
        public var snrDb: Double
        public var freqHz: Double
        public var mode: String
        public var overloaded: Bool
        public var sUnits: Double

        public init(rssiDbm: Double, snrDb: Double, freqHz: Double, mode: String, overloaded: Bool, sUnits: Double) {
            self.rssiDbm = rssiDbm
            self.snrDb = snrDb
            self.freqHz = freqHz
            self.mode = mode
            self.overloaded = overloaded
            self.sUnits = sUnits
        }
    }

    public struct TXControl: Sendable, Equatable {
        public var enabled: Bool
        public var freqHz: Double
        public var powerDbm: Double
        public var mode: String

        public init(enabled: Bool, freqHz: Double, powerDbm: Double, mode: String) {
            self.enabled = enabled
            self.freqHz = freqHz
            self.powerDbm = powerDbm
            self.mode = mode
        }
    }

    public struct StepResult: Sendable {
        public var tx: TXControl
        public var routeAudioGain: Double?
        public var beepRequest: (hz: Double, ms: Double)?
        public var status: String
        public var error: String?
    }

    private enum LuaValue {
        case `nil`
        case bool(Bool)
        case number(Double)
        case string(String)
        case table(LuaTable)
        case function([String], [Stmt])
        case native(([LuaValue]) throws -> LuaValue)

        var isTruthy: Bool {
            switch self {
            case .nil: return false
            case .bool(let b): return b
            default: return true
            }
        }

        var asNumber: Double? {
            switch self {
            case .number(let n): return n
            case .string(let s): return Double(s)
            default: return nil
            }
        }

        var asString: String {
            switch self {
            case .nil: return "nil"
            case .bool(let b): return b ? "true" : "false"
            case .number(let n):
                if n.isFinite && n.rounded() == n && abs(n) < 1e15 {
                    return String(Int64(n))
                }
                return String(n)
            case .string(let s): return s
            case .table: return "table"
            case .function, .native: return "function"
            }
        }
    }

    private final class LuaTable {
        var map: [String: LuaValue] = [:]
    }

    private enum LuaError: Error, LocalizedError {
        case syntax(String)
        case runtime(String)
        case budgetExceeded

        var errorDescription: String? {
            switch self {
            case .syntax(let m): return "Lua syntax error: \(m)"
            case .runtime(let m): return "Lua runtime error: \(m)"
            case .budgetExceeded: return "Lua instruction budget exceeded"
            }
        }
    }

    private enum ReturnSignal: Error, @unchecked Sendable {
        case returned(LuaValue)
        case breakLoop
    }

    // MARK: - Tokens & AST

    private enum Token: Equatable {
        case ident(String)
        case number(Double)
        case string(String)
        case keyword(String)
        case op(String)
        case lparen, rparen, lbrace, rbrace, lbracket, rbracket, comma, dot, eq, eof
    }

    private indirect enum Expr {
        case `nil`
        case bool(Bool)
        case number(Double)
        case string(String)
        case ident(String)
        case table([(String?, Expr)])
        case index(Expr, Expr)
        case field(Expr, String)
        case unary(String, Expr)
        case binary(String, Expr, Expr)
        case call(Expr, [Expr])
    }

    private enum Stmt {
        case localAssign([String], [Expr])
        case assign(Expr, Expr)
        case exprStmt(Expr)
        case ifStmt([(Expr, [Stmt])], [Stmt]?)
        case whileStmt(Expr, [Stmt])
        case forNum(String, Expr, Expr, Expr?, [Stmt])
        case funcDecl(String, [String], [Stmt], Bool)
        case returnStmt(Expr?)
        case breakStmt
    }

    // MARK: - Runtime State

    private let maxOpsPerStep = 10_000
    private var globals: [String: LuaValue] = [:]
    private var chunkLocals: [String: LuaValue] = [:]
    private var timersMs: [String: Double] = [:]
    private var params: [String: Double] = [:]
    private var nowMs: Double = 0
    private var currentStatus: String = "IDLE"
    private var routeGain: Double? = nil
    private var pendingBeep: (Double, Double)? = nil
    private var compiledSource: String = ""
    private var loadError: String? = nil
    private var opsUsed: Int = 0

    public init() {
        installStdlib()
    }

    public func load(source: String, params: [String: Double] = [:]) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? Self.builtinRepeaterScript : trimmed
        self.params = params
        if effective == compiledSource && loadError == nil {
            return
        }
        compiledSource = effective
        loadError = nil
        globals.removeAll()
        chunkLocals.removeAll()
        timersMs.removeAll()
        currentStatus = "IDLE"
        routeGain = nil
        pendingBeep = nil
        installStdlib()
        installRadioAPI()

        do {
            let tokens = try tokenize(effective)
            var parser = Parser(tokens: tokens)
            let stmts = try parser.parseBlock(stopKeywords: [])
            opsUsed = 0
            var env: [[String: LuaValue]] = [[:]]
            try execStatements(stmts, env: &env)
            chunkLocals = env[0]
        } catch {
            loadError = error.localizedDescription
            currentStatus = "LUA_ERR"
        }
    }

    public func updateParams(_ newParams: [String: Double]) {
        self.params = newParams
    }

    public func step(nowMs: Double, rx: RXSnapshot, tx: TXControl) -> StepResult {
        self.nowMs = nowMs
        self.pendingBeep = nil

        if let err = loadError {
            return StepResult(tx: tx, routeAudioGain: nil, beepRequest: nil, status: "LUA_ERR", error: err)
        }

        let rxTable = LuaTable()
        rxTable.map["rssi"] = .number(rx.rssiDbm)
        rxTable.map["snr"] = .number(rx.snrDb)
        rxTable.map["freq"] = .number(rx.freqHz)
        rxTable.map["mode"] = .string(rx.mode)
        rxTable.map["overloaded"] = .bool(rx.overloaded)
        rxTable.map["s_units"] = .number(rx.sUnits)

        let txTable = LuaTable()
        txTable.map["enabled"] = .bool(tx.enabled)
        txTable.map["freq"] = .number(tx.freqHz)
        txTable.map["power"] = .number(tx.powerDbm)
        txTable.map["mode"] = .string(tx.mode)

        let radioVal = globals["radio"] ?? .table(LuaTable())

        guard case .function(let argNames, let body) = globals["on_rx_frame"] else {
            return StepResult(tx: tx, routeAudioGain: routeGain, beepRequest: nil, status: currentStatus, error: nil)
        }

        do {
            opsUsed = 0
            var callScope: [String: LuaValue] = [:]
            let args: [LuaValue] = [.table(rxTable), .table(txTable), radioVal]
            for (idx, name) in argNames.enumerated() {
                callScope[name] = idx < args.count ? args[idx] : .nil
            }
            var env: [[String: LuaValue]] = [chunkLocals, callScope]
            do {
                try execBlock(body, env: &env)
            } catch ReturnSignal.returned {
                // normal function return
            }
            chunkLocals = env[0]
            let outTX = TXControl(
                enabled: txTable.map["enabled"]?.isTruthy ?? tx.enabled,
                freqHz: txTable.map["freq"]?.asNumber ?? tx.freqHz,
                powerDbm: txTable.map["power"]?.asNumber ?? tx.powerDbm,
                mode: txTable.map["mode"]?.asString ?? tx.mode
            )
            return StepResult(
                tx: outTX,
                routeAudioGain: routeGain,
                beepRequest: pendingBeep,
                status: currentStatus,
                error: nil
            )
        } catch {
            return StepResult(
                tx: tx,
                routeAudioGain: nil,
                beepRequest: nil,
                status: "LUA_ERR",
                error: error.localizedDescription
            )
        }
    }

    // MARK: - Stdlib & Radio API

    private func installStdlib() {
        let math = LuaTable()
        math.map["abs"] = .native { args in .number(abs(args.first?.asNumber ?? 0)) }
        math.map["floor"] = .native { args in .number(floor(args.first?.asNumber ?? 0)) }
        math.map["ceil"] = .native { args in .number(ceil(args.first?.asNumber ?? 0)) }
        math.map["min"] = .native { args in
            let nums = args.compactMap(\.asNumber)
            return .number(nums.min() ?? 0)
        }
        math.map["max"] = .native { args in
            let nums = args.compactMap(\.asNumber)
            return .number(nums.max() ?? 0)
        }
        math.map["clamp"] = .native { args in
            let v = args.count > 0 ? (args[0].asNumber ?? 0) : 0
            let lo = args.count > 1 ? (args[1].asNumber ?? 0) : 0
            let hi = args.count > 2 ? (args[2].asNumber ?? 1) : 1
            return .number(min(hi, max(lo, v)))
        }
        math.map["sin"] = .native { args in .number(sin(args.first?.asNumber ?? 0)) }
        math.map["cos"] = .native { args in .number(cos(args.first?.asNumber ?? 0)) }
        globals["math"] = .table(math)
        globals["tostring"] = .native { args in .string(args.first?.asString ?? "nil") }
        globals["tonumber"] = .native { args in
            if let n = args.first?.asNumber { return .number(n) }
            return .nil
        }
        globals["print"] = .native { _ in .nil }
    }

    private func installRadioAPI() {
        let radio = LuaTable()
        radio.map["param"] = .native { [weak self] args in
            guard let self else { return .nil }
            let key = args.first?.asString ?? ""
            if let v = self.params[key] {
                return .number(v)
            }
            return args.count > 1 ? args[1] : .nil
        }
        radio.map["route_audio"] = .native { [weak self] args in
            let g = args.first?.asNumber ?? 1.0
            self?.routeGain = max(0.0, min(4.0, g))
            return .nil
        }
        radio.map["unroute_audio"] = .native { [weak self] _ in
            self?.routeGain = nil
            return .nil
        }
        radio.map["beep"] = .native { [weak self] args in
            let hz = max(100.0, min(4000.0, args.count > 0 ? (args[0].asNumber ?? 1000.0) : 1000.0))
            let ms = max(20.0, min(1000.0, args.count > 1 ? (args[1].asNumber ?? 120.0) : 120.0))
            self?.pendingBeep = (hz, ms)
            return .nil
        }
        radio.map["timer_reset"] = .native { [weak self] args in
            guard let self else { return .nil }
            let name = args.count > 0 ? args[0].asString : "default"
            let ms = args.count > 1 ? (args[1].asNumber ?? 1000.0) : 1000.0
            self.timersMs[name] = self.nowMs + max(0.0, ms)
            return .nil
        }
        radio.map["timer_expired"] = .native { [weak self] args in
            guard let self else { return .bool(true) }
            let name = args.count > 0 ? args[0].asString : "default"
            guard let deadline = self.timersMs[name] else { return .bool(true) }
            return .bool(self.nowMs >= deadline)
        }
        radio.map["set_status"] = .native { [weak self] args in
            if let s = args.first?.asString {
                self?.currentStatus = String(s.prefix(24))
            }
            return .nil
        }
        globals["radio"] = .table(radio)
    }

    // MARK: - Lexer

    private static let keywords: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for",
        "function", "if", "local", "nil", "not", "or", "return", "then", "true", "while"
    ]

    private func tokenize(_ src: String) throws -> [Token] {
        let chars = Array(src)
        let n = chars.count
        var i = 0
        var out: [Token] = []

        while i < n {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            // Lua line comment --
            if c == "-" && i + 1 < n && chars[i + 1] == "-" {
                i += 2
                while i < n && chars[i] != "\n" { i += 1 }
                continue
            }
            // String literals
            if c == "\"" || c == "'" {
                let quote = c
                i += 1
                var s = ""
                while i < n && chars[i] != quote {
                    if chars[i] == "\\" && i + 1 < n {
                        i += 1
                        switch chars[i] {
                        case "n": s.append("\n")
                        case "t": s.append("\t")
                        case "\\": s.append("\\")
                        case "\"": s.append("\"")
                        case "'": s.append("'")
                        default: s.append(chars[i])
                        }
                    } else {
                        s.append(chars[i])
                    }
                    i += 1
                }
                guard i < n else { throw LuaError.syntax("unterminated string") }
                i += 1
                out.append(.string(s))
                continue
            }
            // Numbers
            if c.isNumber || (c == "." && i + 1 < n && chars[i + 1].isNumber) {
                let start = i
                while i < n && (chars[i].isNumber || chars[i] == "." || chars[i] == "e" || chars[i] == "E"
                    || ((chars[i] == "+" || chars[i] == "-") && i > start && (chars[i - 1] == "e" || chars[i - 1] == "E"))) {
                    i += 1
                }
                let text = String(chars[start..<i])
                guard let val = Double(text) else { throw LuaError.syntax("invalid number \(text)") }
                out.append(.number(val))
                continue
            }
            // Identifiers / keywords
            if c.isLetter || c == "_" {
                let start = i
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
                let word = String(chars[start..<i])
                out.append(Self.keywords.contains(word) ? .keyword(word) : .ident(word))
                continue
            }
            // Two-char operators
            if i + 1 < n {
                let two = String(chars[i...i + 1])
                if ["==", "~=", "<=", ">=", ".."].contains(two) {
                    out.append(.op(two))
                    i += 2
                    continue
                }
            }
            switch c {
            case "(": out.append(.lparen)
            case ")": out.append(.rparen)
            case "{": out.append(.lbrace)
            case "}": out.append(.rbrace)
            case "[": out.append(.lbracket)
            case "]": out.append(.rbracket)
            case ",": out.append(.comma)
            case ".": out.append(.dot)
            case "=": out.append(.eq)
            case "+", "-", "*", "/", "%", "^", "<", ">", "#": out.append(.op(String(c)))
            case ";": break
            default: throw LuaError.syntax("unexpected character '\(c)'")
            }
            i += 1
        }
        out.append(.eof)
        return out
    }

    // MARK: - Parser

    private struct Parser {
        let tokens: [Token]
        var pos = 0

        var peek: Token { pos < tokens.count ? tokens[pos] : .eof }
        mutating func next() -> Token {
            let t = peek
            if pos < tokens.count { pos += 1 }
            return t
        }
        mutating func matchKeyword(_ kw: String) -> Bool {
            if peek == .keyword(kw) { pos += 1; return true }
            return false
        }
        mutating func expectKeyword(_ kw: String) throws {
            guard matchKeyword(kw) else { throw LuaError.syntax("expected '\(kw)'") }
        }
        mutating func expect(_ tok: Token) throws {
            guard peek == tok else { throw LuaError.syntax("expected \(tok)") }
            pos += 1
        }

        mutating func parseBlock(stopKeywords: Set<String>) throws -> [Stmt] {
            var stmts: [Stmt] = []
            while peek != .eof {
                if case .keyword(let kw) = peek, stopKeywords.contains(kw) { break }
                stmts.append(try parseStmt())
            }
            return stmts
        }

        mutating func parseStmt() throws -> Stmt {
            if matchKeyword("local") {
                if matchKeyword("function") {
                    guard case .ident(let name) = next() else { throw LuaError.syntax("expected function name") }
                    let (params, body) = try parseFuncBody()
                    return .funcDecl(name, params, body, true)
                }
                var names: [String] = []
                repeat {
                    guard case .ident(let name) = next() else { throw LuaError.syntax("expected identifier") }
                    names.append(name)
                } while peek == .comma && { pos += 1; return true }()
                var exprs: [Expr] = []
                if peek == .eq {
                    pos += 1
                    repeat { exprs.append(try parseExpr()) } while peek == .comma && { pos += 1; return true }()
                }
                return .localAssign(names, exprs)
            }
            if matchKeyword("function") {
                guard case .ident(let name) = next() else { throw LuaError.syntax("expected function name") }
                let (params, body) = try parseFuncBody()
                return .funcDecl(name, params, body, false)
            }
            if matchKeyword("if") {
                var branches: [(Expr, [Stmt])] = []
                let cond = try parseExpr()
                try expectKeyword("then")
                let thenBody = try parseBlock(stopKeywords: ["elseif", "else", "end"])
                branches.append((cond, thenBody))
                while matchKeyword("elseif") {
                    let c = try parseExpr()
                    try expectKeyword("then")
                    let b = try parseBlock(stopKeywords: ["elseif", "else", "end"])
                    branches.append((c, b))
                }
                var elseBody: [Stmt]? = nil
                if matchKeyword("else") {
                    elseBody = try parseBlock(stopKeywords: ["end"])
                }
                try expectKeyword("end")
                return .ifStmt(branches, elseBody)
            }
            if matchKeyword("while") {
                let cond = try parseExpr()
                try expectKeyword("do")
                let body = try parseBlock(stopKeywords: ["end"])
                try expectKeyword("end")
                return .whileStmt(cond, body)
            }
            if matchKeyword("for") {
                guard case .ident(let varName) = next() else { throw LuaError.syntax("expected loop variable") }
                try expect(.eq)
                let startExpr = try parseExpr()
                try expect(.comma)
                let endExpr = try parseExpr()
                var stepExpr: Expr? = nil
                if peek == .comma {
                    pos += 1
                    stepExpr = try parseExpr()
                }
                try expectKeyword("do")
                let body = try parseBlock(stopKeywords: ["end"])
                try expectKeyword("end")
                return .forNum(varName, startExpr, endExpr, stepExpr, body)
            }
            if matchKeyword("return") {
                if peek == .eof || peek == .keyword("end") || peek == .keyword("else") || peek == .keyword("elseif") {
                    return .returnStmt(nil)
                }
                return .returnStmt(try parseExpr())
            }
            if matchKeyword("break") {
                return .breakStmt
            }
            let lhs = try parseExpr()
            if peek == .eq {
                pos += 1
                let rhs = try parseExpr()
                return .assign(lhs, rhs)
            }
            return .exprStmt(lhs)
        }

        mutating func parseFuncBody() throws -> ([String], [Stmt]) {
            try expect(.lparen)
            var params: [String] = []
            if peek != .rparen {
                repeat {
                    guard case .ident(let p) = next() else { throw LuaError.syntax("expected param name") }
                    params.append(p)
                } while peek == .comma && { pos += 1; return true }()
            }
            try expect(.rparen)
            let body = try parseBlock(stopKeywords: ["end"])
            try expectKeyword("end")
            return (params, body)
        }

        mutating func parseExpr() throws -> Expr { try parseOr() }

        mutating func parseOr() throws -> Expr {
            var left = try parseAnd()
            while matchKeyword("or") { left = .binary("or", left, try parseAnd()) }
            return left
        }

        mutating func parseAnd() throws -> Expr {
            var left = try parseCompare()
            while matchKeyword("and") { left = .binary("and", left, try parseCompare()) }
            return left
        }

        mutating func parseCompare() throws -> Expr {
            var left = try parseConcat()
            while case .op(let o) = peek, ["==", "~=", "<", "<=", ">", ">="].contains(o) {
                pos += 1
                left = .binary(o, left, try parseConcat())
            }
            return left
        }

        mutating func parseConcat() throws -> Expr {
            var left = try parseAdd()
            while peek == .op("..") {
                pos += 1
                left = .binary("..", left, try parseAdd())
            }
            return left
        }

        mutating func parseAdd() throws -> Expr {
            var left = try parseMul()
            while case .op(let o) = peek, (o == "+" || o == "-") {
                pos += 1
                left = .binary(o, left, try parseMul())
            }
            return left
        }

        mutating func parseMul() throws -> Expr {
            var left = try parseUnary()
            while case .op(let o) = peek, (o == "*" || o == "/" || o == "%" || o == "^") {
                pos += 1
                left = .binary(o, left, try parseUnary())
            }
            return left
        }

        mutating func parseUnary() throws -> Expr {
            if matchKeyword("not") { return .unary("not", try parseUnary()) }
            if peek == .op("-") { pos += 1; return .unary("-", try parseUnary()) }
            if peek == .op("#") { pos += 1; return .unary("#", try parseUnary()) }
            return try parsePostfix()
        }

        mutating func parsePostfix() throws -> Expr {
            var expr = try parsePrimary()
            while true {
                if peek == .dot {
                    pos += 1
                    guard case .ident(let f) = next() else { throw LuaError.syntax("expected field name") }
                    expr = .field(expr, f)
                } else if peek == .lbracket {
                    pos += 1
                    let idx = try parseExpr()
                    try expect(.rbracket)
                    expr = .index(expr, idx)
                } else if peek == .lparen {
                    pos += 1
                    var args: [Expr] = []
                    if peek != .rparen {
                        repeat { args.append(try parseExpr()) } while peek == .comma && { pos += 1; return true }()
                    }
                    try expect(.rparen)
                    expr = .call(expr, args)
                } else {
                    break
                }
            }
            return expr
        }

        mutating func parsePrimary() throws -> Expr {
            switch next() {
            case .keyword("nil"): return .nil
            case .keyword("true"): return .bool(true)
            case .keyword("false"): return .bool(false)
            case .number(let n): return .number(n)
            case .string(let s): return .string(s)
            case .ident(let name): return .ident(name)
            case .lparen:
                let e = try parseExpr()
                try expect(.rparen)
                return e
            case .lbrace:
                var entries: [(String?, Expr)] = []
                while peek != .rbrace {
                    if case .ident(let k) = peek, pos + 1 < tokens.count && tokens[pos + 1] == .eq {
                        pos += 2
                        entries.append((k, try parseExpr()))
                    } else {
                        entries.append((nil, try parseExpr()))
                    }
                    if peek == .comma { pos += 1 }
                }
                try expect(.rbrace)
                return .table(entries)
            default:
                throw LuaError.syntax("unexpected token in expression")
            }
        }
    }

    // MARK: - Evaluator

    private func tickOp() throws {
        opsUsed += 1
        if opsUsed > maxOpsPerStep {
            throw LuaError.budgetExceeded
        }
    }

    private func lookup(_ name: String, env: [[String: LuaValue]]) -> LuaValue {
        for scope in env.reversed() {
            if let v = scope[name] { return v }
        }
        return globals[name] ?? .nil
    }

    private func assignVar(_ name: String, value: LuaValue, env: inout [[String: LuaValue]]) {
        for i in stride(from: env.count - 1, through: 0, by: -1) {
            if env[i][name] != nil {
                env[i][name] = value
                return
            }
        }
        globals[name] = value
    }

    private func execBlock(_ stmts: [Stmt], env: inout [[String: LuaValue]]) throws {
        env.append([:])
        defer { _ = env.popLast() }
        try execStatements(stmts, env: &env)
    }

    private func execStatements(_ stmts: [Stmt], env: inout [[String: LuaValue]]) throws {
        for stmt in stmts {
            try tickOp()
            switch stmt {
            case .localAssign(let names, let exprs):
                for (i, name) in names.enumerated() {
                    let v = i < exprs.count ? try eval(exprs[i], env: &env) : .nil
                    env[env.count - 1][name] = v
                }
            case .assign(let lhs, let rhs):
                let val = try eval(rhs, env: &env)
                switch lhs {
                case .ident(let name):
                    assignVar(name, value: val, env: &env)
                case .field(let target, let field):
                    if case .table(let tbl) = try eval(target, env: &env) {
                        tbl.map[field] = val
                    }
                case .index(let target, let idx):
                    if case .table(let tbl) = try eval(target, env: &env) {
                        let k = try eval(idx, env: &env).asString
                        tbl.map[k] = val
                    }
                default:
                    throw LuaError.runtime("invalid assignment target")
                }
            case .exprStmt(let e):
                _ = try eval(e, env: &env)
            case .ifStmt(let branches, let elseBody):
                var matched = false
                for (cond, body) in branches {
                    if try eval(cond, env: &env).isTruthy {
                        try execBlock(body, env: &env)
                        matched = true
                        break
                    }
                }
                if !matched, let eb = elseBody {
                    try execBlock(eb, env: &env)
                }
            case .whileStmt(let cond, let body):
                while try eval(cond, env: &env).isTruthy {
                    try tickOp()
                    do {
                        try execBlock(body, env: &env)
                    } catch ReturnSignal.breakLoop {
                        break
                    }
                }
            case .forNum(let name, let sExpr, let eExpr, let stepExpr, let body):
                let start = try eval(sExpr, env: &env).asNumber ?? 0
                let end = try eval(eExpr, env: &env).asNumber ?? 0
                let step = try stepExpr.map { try eval($0, env: &env).asNumber ?? 1 } ?? 1
                guard step != 0 else { break }
                var cur = start
                while (step > 0 && cur <= end) || (step < 0 && cur >= end) {
                    try tickOp()
                    env.append([name: .number(cur)])
                    var broken = false
                    do {
                        try execBlock(body, env: &env)
                    } catch ReturnSignal.breakLoop {
                        broken = true
                    } catch {
                        _ = env.popLast()
                        throw error
                    }
                    _ = env.popLast()
                    if broken { break }
                    cur += step
                }
            case .funcDecl(let name, let params, let body, let isLocal):
                let fn = LuaValue.function(params, body)
                if isLocal {
                    env[env.count - 1][name] = fn
                } else {
                    globals[name] = fn
                }
            case .returnStmt(let expr):
                let v = try expr.map { try eval($0, env: &env) } ?? .nil
                throw ReturnSignal.returned(v)
            case .breakStmt:
                throw ReturnSignal.breakLoop
            }
        }
    }

    private func eval(_ expr: Expr, env: inout [[String: LuaValue]]) throws -> LuaValue {
        try tickOp()
        switch expr {
        case .nil: return .nil
        case .bool(let b): return .bool(b)
        case .number(let n): return .number(n)
        case .string(let s): return .string(s)
        case .ident(let name): return lookup(name, env: env)
        case .table(let entries):
            let t = LuaTable()
            var arrIdx = 1
            for (k, vExpr) in entries {
                let v = try eval(vExpr, env: &env)
                if let key = k {
                    t.map[key] = v
                } else {
                    t.map[String(arrIdx)] = v
                    arrIdx += 1
                }
            }
            return .table(t)
        case .field(let target, let field):
            if case .table(let tbl) = try eval(target, env: &env) {
                return tbl.map[field] ?? .nil
            }
            return .nil
        case .index(let target, let idx):
            if case .table(let tbl) = try eval(target, env: &env) {
                let k = try eval(idx, env: &env).asString
                return tbl.map[k] ?? .nil
            }
            return .nil
        case .unary(let op, let sub):
            let v = try eval(sub, env: &env)
            switch op {
            case "not": return .bool(!v.isTruthy)
            case "-": return .number(-(v.asNumber ?? 0))
            case "#":
                switch v {
                case .string(let s): return .number(Double(s.count))
                case .table(let t): return .number(Double(t.map.count))
                default: return .number(0)
                }
            default: return .nil
            }
        case .binary(let op, let lhs, let rhs):
            if op == "and" {
                let l = try eval(lhs, env: &env)
                return l.isTruthy ? try eval(rhs, env: &env) : l
            }
            if op == "or" {
                let l = try eval(lhs, env: &env)
                return l.isTruthy ? l : try eval(rhs, env: &env)
            }
            let l = try eval(lhs, env: &env)
            let r = try eval(rhs, env: &env)
            switch op {
            case "+": return .number((l.asNumber ?? 0) + (r.asNumber ?? 0))
            case "-": return .number((l.asNumber ?? 0) - (r.asNumber ?? 0))
            case "*": return .number((l.asNumber ?? 0) * (r.asNumber ?? 0))
            case "/":
                let d = r.asNumber ?? 0
                return .number(d == 0 ? 0 : (l.asNumber ?? 0) / d)
            case "%":
                let d = r.asNumber ?? 0
                return .number(d == 0 ? 0 : (l.asNumber ?? 0).truncatingRemainder(dividingBy: d))
            case "^": return .number(pow(l.asNumber ?? 0, r.asNumber ?? 0))
            case "..": return .string(l.asString + r.asString)
            case "==": return .bool(equals(l, r))
            case "~=": return .bool(!equals(l, r))
            case "<": return .bool((l.asNumber ?? 0) < (r.asNumber ?? 0))
            case "<=": return .bool((l.asNumber ?? 0) <= (r.asNumber ?? 0))
            case ">": return .bool((l.asNumber ?? 0) > (r.asNumber ?? 0))
            case ">=": return .bool((l.asNumber ?? 0) >= (r.asNumber ?? 0))
            default: return .nil
            }
        case .call(let fnExpr, let argExprs):
            let callee = try eval(fnExpr, env: &env)
            var argVals: [LuaValue] = []
            argVals.reserveCapacity(argExprs.count)
            for a in argExprs { argVals.append(try eval(a, env: &env)) }
            switch callee {
            case .native(let nativeFn):
                return try nativeFn(argVals)
            case .function(let paramNames, let body):
                var callScope: [String: LuaValue] = [:]
                for (i, p) in paramNames.enumerated() {
                    callScope[p] = i < argVals.count ? argVals[i] : .nil
                }
                var nestedEnv: [[String: LuaValue]] = [callScope]
                do {
                    try execBlock(body, env: &nestedEnv)
                    return .nil
                } catch ReturnSignal.returned(let ret) {
                    return ret
                }
            default:
                throw LuaError.runtime("attempt to call a non-function value")
            }
        }
    }

    private func equals(_ a: LuaValue, _ b: LuaValue) -> Bool {
        switch (a, b) {
        case (.nil, .nil): return true
        case (.bool(let x), .bool(let y)): return x == y
        case (.number(let x), .number(let y)): return x == y
        case (.string(let x), .string(let y)): return x == y
        default: return false
        }
    }
}
