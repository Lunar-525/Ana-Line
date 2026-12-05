import Foundation

public enum RadioAntennaType: String, CaseIterable, Codable, Sendable {
    case isotropic = "Isotropic"
    case monopole = "Quarter-wave whip"
    case groundPlane = "Ground plane"
    case dipole = "Half-wave dipole"
    case foldedDipole = "Folded dipole"
    case sleeveDipole = "Sleeve dipole"
    case jPole = "J-pole"
    case collinear = "Collinear"
    case biconical = "Biconical"
    case discone = "Discone"
    case loop = "Small loop"
    case turnstile = "Turnstile"
    case vee = "Inverted V"
    case yagi = "Yagi-Uda"
    case crossedYagi = "Crossed Yagi"
    case logPeriodic = "Log-periodic"
    case moxon = "Moxon"
    case quad = "Cubical quad"
    case biquad = "Biquad with reflector"
    case cornerReflector = "Corner reflector"
    case patch = "Patch"
    case panel = "Panel"
    case sector = "Sector"
    case helical = "Axial-mode helix"
    case horn = "Horn"
    case vivaldi = "Vivaldi"
    case dish = "Parabolic dish"
    case grid = "Parabolic grid"
    case phasedArray = "Phased array"
    case custom = "Custom antenna"
}

public enum RadioAntennaPattern: String, CaseIterable, Codable, Sendable {
    case uniform = "Uniform"
    case axial = "Omnidirectional with elevation pattern"
    case bidirectional = "Bidirectional"
    case directional = "Directional"
}

public enum RadioAntennaPolarization: String, CaseIterable, Codable, Sendable {
    case ideal = "No polarization loss"
    case linear = "Linear"
    case rightCircular = "Right-hand circular"
    case leftCircular = "Left-hand circular"
}

public struct RadioAntennaBand: Codable, Equatable, Sendable {
    public var lowerMHz: Double
    public var upperMHz: Double
    public var gainDBi: Double

    public init(_ lowerMHz: Double, _ upperMHz: Double, gainDBi: Double) {
        self.lowerMHz = lowerMHz
        self.upperMHz = upperMHz
        self.gainDBi = gainDBi
    }
}

public struct RadioAntennaSettings: Codable, Equatable, Sendable {
    public static let maxBands = 8
    public static let gainRange = -30.0...50.0
    public static let azimuthRange = 0.0...360.0
    public static let elevationRange = -90.0...90.0
    public static let beamwidthRange = 1.0...180.0
    public static let lossRange = 0.0...80.0
    public static let polarizationAngleRange = 0.0...180.0
    public static let bandFrequencyRange = (RadioSceneSettings.minFrequencyHz / 1e6)...(RadioSceneSettings.maxFrequencyHz / 1e6)

    public var type: RadioAntennaType
    public var preset: RadioAntennaPreset?
    public var pattern: RadioAntennaPattern = .uniform
    public var polarization: RadioAntennaPolarization = .ideal
    /// 0° is +X and 90° is +Y. Elevation is positive above the horizon.
    public var azimuthDegrees = 0.0
    public var elevationDegrees = 0.0
    /// Linear polarization reference: 0° vertical, 90° horizontal.
    public var polarizationAngleDegrees = 0.0
    public var peakGainDBi = 0.0
    /// Full half-power beamwidth for each cut.
    public var horizontalBeamwidthDegrees = 60.0
    public var verticalBeamwidthDegrees = 78.0
    public var offAxisLimitDB = 30.0
    public var feedLossDB = 0.0
    public var outOfBandRejectionDB = 50.0
    /// An empty list applies peakGainDBi across the scene frequency range.
    public var bands: [RadioAntennaBand] = []

    public init(type: RadioAntennaType = .isotropic) {
        self.type = type
        if type != .isotropic { polarization = .linear }
        switch type {
        case .isotropic: break
        case .monopole: setPattern(.axial, gain: 2, vertical: 90)
        case .groundPlane: setPattern(.axial, gain: 3, vertical: 75)
        case .dipole, .foldedDipole: setPattern(.axial, gain: 2.15, vertical: 78)
        case .sleeveDipole: setPattern(.axial, gain: 2, vertical: 80)
        case .jPole: setPattern(.axial, gain: 2.5, vertical: 70)
        case .collinear: setPattern(.axial, gain: 6, vertical: 35)
        case .biconical: setPattern(.axial, gain: 1.5, vertical: 90)
        case .discone: setPattern(.axial, gain: 0, vertical: 100)
        case .loop:
            setPattern(.bidirectional, gain: 0, horizontal: 90, vertical: 90)
        case .turnstile:
            setPattern(.axial, gain: 0, vertical: 150)
            polarization = .rightCircular
        case .vee: setPattern(.bidirectional, gain: 1, horizontal: 100, vertical: 90)
        case .yagi: setPattern(.directional, gain: 11, horizontal: 48, vertical: 55, limit: 22)
        case .crossedYagi:
            setPattern(.directional, gain: 11, horizontal: 50, vertical: 50, limit: 22)
            polarization = .rightCircular
        case .logPeriodic: setPattern(.directional, gain: 8, horizontal: 65, vertical: 70, limit: 18)
        case .moxon: setPattern(.directional, gain: 6, horizontal: 75, vertical: 80, limit: 25)
        case .quad: setPattern(.directional, gain: 10, horizontal: 55, vertical: 55, limit: 20)
        case .biquad: setPattern(.directional, gain: 10, horizontal: 65, vertical: 55, limit: 20)
        case .cornerReflector: setPattern(.directional, gain: 12, horizontal: 55, vertical: 65, limit: 25)
        case .patch: setPattern(.directional, gain: 6, horizontal: 80, vertical: 80, limit: 18)
        case .panel: setPattern(.directional, gain: 13, horizontal: 45, vertical: 25, limit: 24)
        case .sector: setPattern(.directional, gain: 15, horizontal: 85, vertical: 12, limit: 28)
        case .helical:
            setPattern(.directional, gain: 12, horizontal: 48, vertical: 48, limit: 25)
            polarization = .rightCircular
        case .horn: setPattern(.directional, gain: 16, horizontal: 32, vertical: 28, limit: 30)
        case .vivaldi: setPattern(.directional, gain: 9, horizontal: 60, vertical: 72, limit: 22)
        case .dish: setPattern(.directional, gain: 22, horizontal: 13, vertical: 13, limit: 35)
        case .grid: setPattern(.directional, gain: 20, horizontal: 20, vertical: 15, limit: 28)
        case .phasedArray: setPattern(.directional, gain: 18, horizontal: 20, vertical: 20, limit: 28)
        case .custom: setPattern(.directional, gain: 0, horizontal: 60, vertical: 60)
        }
    }

    private mutating func setPattern(_ pattern: RadioAntennaPattern, gain: Double,
                                     horizontal: Double = 60, vertical: Double, limit: Double = 30) {
        self.pattern = pattern
        peakGainDBi = gain
        horizontalBeamwidthDegrees = horizontal
        verticalBeamwidthDegrees = vertical
        offAxisLimitDB = limit
    }

    public func validate() throws {
        guard Self.gainRange.contains(peakGainDBi),
              Self.azimuthRange.contains(azimuthDegrees),
              Self.elevationRange.contains(elevationDegrees),
              Self.polarizationAngleRange.contains(polarizationAngleDegrees),
              Self.beamwidthRange.contains(horizontalBeamwidthDegrees),
              Self.beamwidthRange.contains(verticalBeamwidthDegrees),
              Self.lossRange.contains(offAxisLimitDB), Self.lossRange.contains(feedLossDB),
              Self.lossRange.contains(outOfBandRejectionDB), bands.count <= Self.maxBands,
              bands.allSatisfy({
                  Self.bandFrequencyRange.contains($0.lowerMHz) && Self.bandFrequencyRange.contains($0.upperMHz)
                      && $0.lowerMHz <= $0.upperMHz && Self.gainRange.contains($0.gainDBi)
              }) else {
            throw FMError.invalidSettings
        }
    }

    public func gainDBi(frequencyHz: Double, azimuthDegrees: Double, elevationDegrees: Double) -> Double {
        let frequencyMHz = frequencyHz / 1e6
        let peak = bands.reduce(bands.isEmpty ? peakGainDBi : -Double.infinity) { best, band in
            let distance = max(0, band.lowerMHz - frequencyMHz, frequencyMHz - band.upperMHz)
            let transition = max(0.25, 0.10 * (band.upperMHz - band.lowerMHz))
            let rejection = min(outOfBandRejectionDB, 20 * log10(1 + distance / transition))
            return max(best, band.gainDBi - rejection)
        }
        return peak - feedLossDB + patternGainDB(azimuthDegrees: azimuthDegrees, elevationDegrees: elevationDegrees)
    }

    /// Relative response of an angular cut, using the same pattern as the RF link.
    public func patternGainDB(azimuthDegrees: Double, elevationDegrees: Double) -> Double {
        guard pattern != .uniform else { return 0 }
        if pattern == .axial {
            let offset = (elevationDegrees - self.elevationDegrees) / verticalBeamwidthDegrees
            return -min(offAxisLimitDB, 12 * offset * offset)
        }
        let azimuth = (azimuthDegrees - self.azimuthDegrees).remainder(dividingBy: 360) * .pi / 180
        let elevation = elevationDegrees * .pi / 180
        let tilt = self.elevationDegrees * .pi / 180
        let horizontal = cos(elevation)
        let x = horizontal * cos(azimuth)
        let y = horizontal * sin(azimuth)
        let z = sin(elevation)
        // Rotate the ray into the antenna's local frame before evaluating the cuts.
        let forward = x * cos(tilt) + z * sin(tilt)
        let up = z * cos(tilt) - x * sin(tilt)
        let localElevation = atan2(up, hypot(forward, y)) * 180 / .pi
        let v = localElevation / verticalBeamwidthDegrees
        let localAzimuth = abs(atan2(y, forward)) * 180 / .pi
        let azimuthOffset = pattern == .bidirectional ? min(localAzimuth, 180 - localAzimuth) : localAzimuth
        let h = azimuthOffset * hypot(forward, y) / horizontalBeamwidthDegrees
        return -min(offAxisLimitDB, 12 * (h * h + v * v))
    }

    func polarizationGainDB(to receiver: Self, circularReflection: Bool) -> Double {
        switch (polarization, receiver.polarization) {
        case (.ideal, _), (_, .ideal):
            return 0
        case (.linear, .linear):
            let delta = (polarizationAngleDegrees - receiver.polarizationAngleDegrees) * .pi / 180
            return 20 * log10(max(0.001, abs(cos(delta))))
        case (.linear, _), (_, .linear):
            return -3.0103
        default:
            let sameHand = polarization == receiver.polarization
            return sameHand != circularReflection ? 0 : -60
        }
    }
}

public enum RadioAntennaPreset: String, CaseIterable, Codable, Sendable {
    case diamondX50A = "Diamond X50A"
    case airmaxYagi = "Ubiquiti AMY-9M16x2"
    case airmaxOmni = "Ubiquiti AMO-2G10"
    case airmaxSector = "Ubiquiti AM-2G15-120"
    case powerBeam = "Ubiquiti PowerBeam 2AC 400"
    case taoglasPatch = "Taoglas GP.1575.12.4.A.02"

    public var manufacturerURL: URL {
        let address: String
        switch self {
        case .diamondX50A:
            address = "https://diamondantenna.net/x50a.html"
        case .airmaxYagi:
            address = "https://techspecs.ui.com/uisp/wireless/amy-9m16x2"
        case .airmaxOmni:
            address = "https://techspecs.ui.com/uisp/wireless/amo-2g10"
        case .airmaxSector:
            address = "https://techspecs.ui.com/uisp/wireless/am-2g15-120"
        case .powerBeam:
            address = "https://techspecs.ui.com/uisp/wireless/pbe-2ac-400"
        case .taoglasPatch:
            address = "https://cdn.taoglas.com/datasheets/GP.1575.12.4.A.02.pdf#page=5"
        }
        return URL(string: address)!
    }

    public var settings: RadioAntennaSettings {
        var antenna: RadioAntennaSettings
        switch self {
        case .diamondX50A:
            antenna = .init(type: .collinear)
            antenna.bands = [.init(144, 148, gainDBi: 4.5), .init(435, 450, gainDBi: 7.2)]
        case .airmaxYagi:
            antenna = .init(type: .yagi)
            antenna.bands = [.init(902, 928, gainDBi: 16)]
            antenna.horizontalBeamwidthDegrees = 32
            antenna.verticalBeamwidthDegrees = 32
            antenna.offAxisLimitDB = 20
        case .airmaxOmni:
            antenna = .init(type: .collinear)
            antenna.bands = [.init(2350, 2550, gainDBi: 10)]
            antenna.verticalBeamwidthDegrees = 12
            antenna.elevationDegrees = -4
        case .airmaxSector:
            antenna = .init(type: .sector)
            antenna.bands = [.init(2300, 2700, gainDBi: 15)]
            // Convert the published 118° at -6 dB to this model's -3 dB width.
            antenna.horizontalBeamwidthDegrees = 118 / sqrt(2.0)
            antenna.verticalBeamwidthDegrees = 9
            antenna.elevationDegrees = -4
        case .powerBeam:
            antenna = .init(type: .dish)
            antenna.bands = [.init(2412, 2472, gainDBi: 18)]
            antenna.horizontalBeamwidthDegrees = 21
            antenna.verticalBeamwidthDegrees = 21
        case .taoglasPatch:
            antenna = .init(type: .patch)
            antenna.bands = [.init(1575.42, 1575.42, gainDBi: 3.21)]
            antenna.polarization = .rightCircular
            antenna.elevationDegrees = 90
        }
        antenna.peakGainDBi = antenna.bands[0].gainDBi
        antenna.preset = self
        return antenna
    }
}
