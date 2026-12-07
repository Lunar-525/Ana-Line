#pragma once

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <iomanip>
#include <map>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <variant>
#include <vector>

namespace analine::mp {

struct JsonValue {
    using Array = std::vector<JsonValue>;
    using Object = std::map<std::string, JsonValue, std::less<>>;
    using Storage = std::variant<std::nullptr_t, bool, int64_t, double, std::string, Array, Object>;

    Storage data = nullptr;

    JsonValue() = default;
    JsonValue(std::nullptr_t) : data(nullptr) {}
    JsonValue(bool v) : data(v) {}
    JsonValue(int v) : data(static_cast<int64_t>(v)) {}
    JsonValue(int64_t v) : data(v) {}
    JsonValue(uint64_t v) : data(static_cast<int64_t>(v)) {}
    JsonValue(double v) : data(v) {}
    JsonValue(const char* v) : data(std::string(v)) {}
    JsonValue(std::string v) : data(std::move(v)) {}
    JsonValue(std::string_view v) : data(std::string(v)) {}
    JsonValue(Array v) : data(std::move(v)) {}
    JsonValue(Object v) : data(std::move(v)) {}

    static JsonValue object() { return JsonValue(Object{}); }
    static JsonValue array() { return JsonValue(Array{}); }

    bool isNull() const { return std::holds_alternative<std::nullptr_t>(data); }
    bool isBool() const { return std::holds_alternative<bool>(data); }
    bool isInt() const { return std::holds_alternative<int64_t>(data); }
    bool isDouble() const { return std::holds_alternative<double>(data); }
    bool isNumber() const { return isInt() || isDouble(); }
    bool isString() const { return std::holds_alternative<std::string>(data); }
    bool isArray() const { return std::holds_alternative<Array>(data); }
    bool isObject() const { return std::holds_alternative<Object>(data); }

    bool asBool(bool fallback = false) const {
        return isBool() ? std::get<bool>(data) : fallback;
    }

    int64_t asInt(int64_t fallback = 0) const {
        if (isInt()) return std::get<int64_t>(data);
        if (isDouble()) return static_cast<int64_t>(std::get<double>(data));
        return fallback;
    }

    double asDouble(double fallback = 0.0) const {
        if (isDouble()) return std::get<double>(data);
        if (isInt()) return static_cast<double>(std::get<int64_t>(data));
        return fallback;
    }

    const std::string& asString() const {
        static const std::string empty;
        return isString() ? std::get<std::string>(data) : empty;
    }

    const Array& asArray() const {
        static const Array empty;
        return isArray() ? std::get<Array>(data) : empty;
    }

    Array& asArrayMut() {
        if (!isArray()) data = Array{};
        return std::get<Array>(data);
    }

    const Object& asObject() const {
        static const Object empty;
        return isObject() ? std::get<Object>(data) : empty;
    }

    Object& asObjectMut() {
        if (!isObject()) data = Object{};
        return std::get<Object>(data);
    }

    const JsonValue* find(std::string_view key) const {
        if (!isObject()) return nullptr;
        const auto& obj = std::get<Object>(data);
        auto it = obj.find(key);
        return it == obj.end() ? nullptr : &it->second;
    }

    JsonValue* findMut(std::string_view key) {
        if (!isObject()) return nullptr;
        auto& obj = std::get<Object>(data);
        auto it = obj.find(key);
        return it == obj.end() ? nullptr : &it->second;
    }

    JsonValue& operator[](const std::string& key) {
        return asObjectMut()[key];
    }

    void push_back(JsonValue v) {
        asArrayMut().push_back(std::move(v));
    }

    /// Recursively merges `patch` object fields into `this` object (RFC 7396 style, preserving nulls if non-null).
    void mergeObject(const JsonValue& patch) {
        if (!patch.isObject()) return;
        auto& dst = asObjectMut();
        for (const auto& [k, v] : patch.asObject()) {
            if (v.isObject() && dst.count(k) && dst[k].isObject()) {
                dst[k].mergeObject(v);
            } else {
                dst[k] = v;
            }
        }
    }

    std::string dump() const {
        std::string out;
        out.reserve(256);
        dumpTo(out);
        return out;
    }

private:
    static void escapeString(std::string_view s, std::string& out) {
        out.push_back('"');
        for (unsigned char c : s) {
            switch (c) {
                case '"': out += "\\\""; break;
                case '\\': out += "\\\\"; break;
                case '\b': out += "\\b"; break;
                case '\f': out += "\\f"; break;
                case '\n': out += "\\n"; break;
                case '\r': out += "\\r"; break;
                case '\t': out += "\\t"; break;
                default:
                    if (c < 0x20) {
                        char buf[8];
                        std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                        out += buf;
                    } else {
                        out.push_back(static_cast<char>(c));
                    }
                    break;
            }
        }
        out.push_back('"');
    }

    void dumpTo(std::string& out) const {
        if (isNull()) {
            out += "null";
        } else if (isBool()) {
            out += std::get<bool>(data) ? "true" : "false";
        } else if (isInt()) {
            out += std::to_string(std::get<int64_t>(data));
        } else if (isDouble()) {
            double v = std::get<double>(data);
            if (!std::isfinite(v)) {
                out += "0";
            } else {
                char buf[64];
                std::snprintf(buf, sizeof(buf), "%.17g", v);
                out += buf;
            }
        } else if (isString()) {
            escapeString(std::get<std::string>(data), out);
        } else if (isArray()) {
            out.push_back('[');
            const auto& arr = std::get<Array>(data);
            for (size_t i = 0; i < arr.size(); ++i) {
                if (i > 0) out.push_back(',');
                arr[i].dumpTo(out);
            }
            out.push_back(']');
        } else if (isObject()) {
            out.push_back('{');
            const auto& obj = std::get<Object>(data);
            bool first = true;
            for (const auto& [k, v] : obj) {
                if (!first) out.push_back(',');
                first = false;
                escapeString(k, out);
                out.push_back(':');
                v.dumpTo(out);
            }
            out.push_back('}');
        }
    }
};

class JsonParser {
public:
    static std::optional<JsonValue> parse(std::string_view input) {
        JsonParser p(input);
        p.skipWs();
        auto val = p.parseValue(0);
        if (!val) return std::nullopt;
        p.skipWs();
        if (p.pos_ != p.s_.size()) return std::nullopt;
        return val;
    }

private:
    static constexpr int kMaxDepth = 64;
    std::string_view s_;
    size_t pos_ = 0;

    explicit JsonParser(std::string_view s) : s_(s) {}

    void skipWs() {
        while (pos_ < s_.size()) {
            char c = s_[pos_];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') ++pos_;
            else break;
        }
    }

    bool consume(char c) {
        if (pos_ < s_.size() && s_[pos_] == c) {
            ++pos_;
            return true;
        }
        return false;
    }

    std::optional<JsonValue> parseValue(int depth) {
        if (depth > kMaxDepth || pos_ >= s_.size()) return std::nullopt;
        char c = s_[pos_];
        if (c == '{') return parseObject(depth + 1);
        if (c == '[') return parseArray(depth + 1);
        if (c == '"') {
            auto str = parseString();
            if (!str) return std::nullopt;
            return JsonValue(std::move(*str));
        }
        if (c == 't' && s_.substr(pos_, 4) == "true") { pos_ += 4; return JsonValue(true); }
        if (c == 'f' && s_.substr(pos_, 5) == "false") { pos_ += 5; return JsonValue(false); }
        if (c == 'n' && s_.substr(pos_, 4) == "null") { pos_ += 4; return JsonValue(nullptr); }
        if (c == '-' || (c >= '0' && c <= '9')) return parseNumber();
        return std::nullopt;
    }

    std::optional<JsonValue> parseObject(int depth) {
        if (!consume('{')) return std::nullopt;
        JsonValue::Object obj;
        skipWs();
        if (consume('}')) return JsonValue(std::move(obj));
        while (true) {
            skipWs();
            auto key = parseString();
            if (!key) return std::nullopt;
            skipWs();
            if (!consume(':')) return std::nullopt;
            skipWs();
            auto val = parseValue(depth);
            if (!val) return std::nullopt;
            obj[std::move(*key)] = std::move(*val);
            skipWs();
            if (consume('}')) return JsonValue(std::move(obj));
            if (!consume(',')) return std::nullopt;
        }
    }

    std::optional<JsonValue> parseArray(int depth) {
        if (!consume('[')) return std::nullopt;
        JsonValue::Array arr;
        skipWs();
        if (consume(']')) return JsonValue(std::move(arr));
        while (true) {
            skipWs();
            auto val = parseValue(depth);
            if (!val) return std::nullopt;
            arr.push_back(std::move(*val));
            skipWs();
            if (consume(']')) return JsonValue(std::move(arr));
            if (!consume(',')) return std::nullopt;
        }
    }

    static bool parseHex4(std::string_view sv, uint32_t& out) {
        if (sv.size() < 4) return false;
        out = 0;
        for (int i = 0; i < 4; ++i) {
            char c = sv[i];
            out <<= 4;
            if (c >= '0' && c <= '9') out |= static_cast<uint32_t>(c - '0');
            else if (c >= 'a' && c <= 'f') out |= static_cast<uint32_t>(c - 'a' + 10);
            else if (c >= 'A' && c <= 'F') out |= static_cast<uint32_t>(c - 'A' + 10);
            else return false;
        }
        return true;
    }

    static void appendUtf8(uint32_t cp, std::string& out) {
        if (cp <= 0x7Fu) {
            out.push_back(static_cast<char>(cp));
        } else if (cp <= 0x7FFu) {
            out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        } else if (cp <= 0xFFFFu) {
            out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        } else {
            out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
            out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
        }
    }

    std::optional<std::string> parseString() {
        if (!consume('"')) return std::nullopt;
        std::string out;
        while (pos_ < s_.size()) {
            char c = s_[pos_++];
            if (c == '"') return out;
            if (static_cast<unsigned char>(c) < 0x20) return std::nullopt;
            if (c != '\\') {
                out.push_back(c);
                continue;
            }
            if (pos_ >= s_.size()) return std::nullopt;
            char esc = s_[pos_++];
            switch (esc) {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'b': out.push_back('\b'); break;
                case 'f': out.push_back('\f'); break;
                case 'n': out.push_back('\n'); break;
                case 'r': out.push_back('\r'); break;
                case 't': out.push_back('\t'); break;
                case 'u': {
                    if (pos_ + 4 > s_.size()) return std::nullopt;
                    uint32_t cp = 0;
                    if (!parseHex4(s_.substr(pos_, 4), cp)) return std::nullopt;
                    pos_ += 4;
                    if (cp >= 0xD800 && cp <= 0xDBFF && pos_ + 6 <= s_.size() &&
                        s_[pos_] == '\\' && s_[pos_ + 1] == 'u') {
                        uint32_t low = 0;
                        if (parseHex4(s_.substr(pos_ + 2, 4), low) && low >= 0xDC00 && low <= 0xDFFF) {
                            pos_ += 6;
                            cp = 0x10000u + (((cp - 0xD800u) << 10) | (low - 0xDC00u));
                        }
                    }
                    appendUtf8(cp, out);
                    break;
                }
                default:
                    return std::nullopt;
            }
        }
        return std::nullopt;
    }

    std::optional<JsonValue> parseNumber() {
        size_t start = pos_;
        bool isFloat = false;
        if (s_[pos_] == '-') ++pos_;
        if (pos_ >= s_.size()) return std::nullopt;
        if (s_[pos_] == '0') {
            ++pos_;
        } else if (s_[pos_] >= '1' && s_[pos_] <= '9') {
            while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
        } else {
            return std::nullopt;
        }
        if (pos_ < s_.size() && s_[pos_] == '.') {
            isFloat = true;
            ++pos_;
            if (pos_ >= s_.size() || s_[pos_] < '0' || s_[pos_] > '9') return std::nullopt;
            while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
        }
        if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
            isFloat = true;
            ++pos_;
            if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) ++pos_;
            if (pos_ >= s_.size() || s_[pos_] < '0' || s_[pos_] > '9') return std::nullopt;
            while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') ++pos_;
        }
        std::string token(s_.substr(start, pos_ - start));
        char* endPtr = nullptr;
        if (!isFloat) {
            errno = 0;
            long long iv = std::strtoll(token.c_str(), &endPtr, 10);
            if (errno == 0 && endPtr == token.c_str() + token.size()) {
                return JsonValue(static_cast<int64_t>(iv));
            }
        }
        errno = 0;
        double dv = std::strtod(token.c_str(), &endPtr);
        if (errno != 0 || endPtr != token.c_str() + token.size() || !std::isfinite(dv)) {
            return std::nullopt;
        }
        return JsonValue(dv);
    }
};

} // namespace analine::mp
