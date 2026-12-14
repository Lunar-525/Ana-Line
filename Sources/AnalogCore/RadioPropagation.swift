import Foundation

/// Spatial topology for the shared radio propagation environment.
public enum RadioPropagationDimension: String, CaseIterable, Codable, Sendable {
    case oneD = "1D"
    case twoD = "2D"
}

/// Propagation, terrain and atmospheric model for the 30–3000 MHz shared radio
/// scene. All frequency-dependent terms evaluate continuously over carrier
/// frequency so there are no artificial band-edge jumps.
public struct RadioPropagationSettings: Codable, Equatable, Sendable {
    public var dimension: RadioPropagationDimension = .oneD
    /// Earth curvature effective radius multiplier (4/3 standard atmosphere).
    public var refractionK: Float = 4 / 3
    /// Optional terrain ridge / obstacle obstructing links.
    public var ridgeEnabled = false
    public var ridgeHeightM: Float = 85
    /// Obstacle position in km (1D uses X; 2D uses both X and Y).
    public var ridgePositionXKm: Double = 0
    public var ridgePositionYKm: Double = 0
    /// Obstacle influence radius in 2D mode (km).
    public var ridgeRadiusKm: Double = 1.5
    /// Specular ground reflection coefficient (0 = off, up to 0.85).
    public var groundReflection: Float = 0
    /// RMS terrain roughness (m) for Rayleigh specular attenuation at UHF/SHF.
    public var surfaceRoughnessM: Float = 0.08
    /// Weather, rain/fog attenuation, lightning and low-VHF sporadic-E.
    public var weather = TVWeatherSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dimension = try c.decodeIfPresent(RadioPropagationDimension.self, forKey: .dimension) ?? .oneD
        refractionK = try c.decodeIfPresent(Float.self, forKey: .refractionK) ?? (4 / 3)
        ridgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .ridgeEnabled) ?? false
        ridgeHeightM = try c.decodeIfPresent(Float.self, forKey: .ridgeHeightM) ?? 85
        ridgePositionXKm = try c.decodeIfPresent(Double.self, forKey: .ridgePositionXKm) ?? 0
        ridgePositionYKm = try c.decodeIfPresent(Double.self, forKey: .ridgePositionYKm) ?? 0
        ridgeRadiusKm = try c.decodeIfPresent(Double.self, forKey: .ridgeRadiusKm) ?? 1.5
        groundReflection = try c.decodeIfPresent(Float.self, forKey: .groundReflection) ?? 0
        surfaceRoughnessM = try c.decodeIfPresent(Float.self, forKey: .surfaceRoughnessM) ?? 0.08
        weather = try c.decodeIfPresent(TVWeatherSettings.self, forKey: .weather) ?? TVWeatherSettings()
    }

    public func validate() throws {
        let fChecks: [(Float, ClosedRange<Float>)] = [
            (refractionK, 0.65...4),
            (ridgeHeightM, 0...600),
            (groundReflection, 0...0.85),
            (surfaceRoughnessM, 0...2),
            (weather.rainMMHour, 0...120),
            (weather.snowMMHour, 0...20),
            (weather.fogGramsM3, 0...0.5),
            (weather.humidityPercent, 0...100),
            (weather.temperatureC, -30...50),
            (weather.sunlight, 0...1),
            (weather.clutter, 0...1),
            (weather.lightning, 0...1),
            (weather.lightningRatePerMinute, 0...120),
            (weather.ionization, 0...1)
        ]
        guard fChecks.allSatisfy({ $0.0.isFinite && $0.1.contains($0.0) }),
              ridgePositionXKm.isFinite, (-10...10).contains(ridgePositionXKm),
              ridgePositionYKm.isFinite, (-10...10).contains(ridgePositionYKm),
              ridgeRadiusKm.isFinite, (0.2...8).contains(ridgeRadiusKm) else {
            throw FMError.invalidSettings
        }
    }
}

/// Physical RF calibration constants, unit conversions (W <-> dBm), and thermal/external
/// noise calculations shared across the Radio Scene DSP engine, wideband synthesizer,
/// TV-in-Radio link budget, and calibrated dBm instruments.
public enum RadioRFCalibration {
    /// Boltzmann constant k (J/K).
    public static let boltzmannConstant: Double = 1.380649e-23
    /// IEEE standard reference noise temperature T₀ (K).
    public static let referenceTemperatureK: Double = 290.0
    /// Thermal noise power spectral density at 290 K: 10*log10(k * T₀ * 1000) ≈ -173.977 dBm/Hz.
    public static let thermalNoiseFloorDBmPerHz: Double = 10.0 * log10(boltzmannConstant * referenceTemperatureK * 1000.0)
    /// Digital full-scale reference at the receiver ADC input: 0 dBFS = 0 dBm (1 mW).
    public static let adcFullScaleDBm: Double = 0.0

    /// Radio TX output power: 1 mW (0 dBm) to 10 kW (+70 dBm), default 10 W (+40 dBm).
    public static let txPowerRangeDBm: ClosedRange<Float> = 0...70
    public static let defaultTXPowerDBm: Float = 40.0

    /// Broadcast TV TX output power: 1 W (+30 dBm) to 100 kW (+80 dBm), default 1 kW (+60 dBm).
    public static let tvTXPowerRangeDBm: ClosedRange<Float> = 30...80
    public static let defaultTVTXPowerDBm: Float = 60.0

    /// Interferer / jammer output power: 1 mW (0 dBm) to 10 kW (+70 dBm), default 1 W (+30 dBm).
    public static let interfererPowerRangeDBm: ClosedRange<Float> = 0...70
    public static let defaultInterfererPowerDBm: Float = 30.0

    /// Receiver RF/IF gain (-20...+80 dB, default +30 dB LNA/IF gain).
    public static let rxGainRangeDB: ClosedRange<Float> = -20...80
    public static let defaultRXGainDB: Float = 30.0

    /// Receiver noise figure (0...30 dB, default 6 dB).
    public static let rxNoiseFigureRangeDB: ClosedRange<Float> = 0...30
    public static let defaultRXNoiseFigureDB: Float = 6.0

    /// External ambient noise PSD at 100 MHz reference (-200...-90 dBm/Hz).
    /// Default -164 dBm/Hz (~10 dB above kT₀, quiet rural VHF per ITU-R P.372).
    public static let ambientNoiseRangeDBmPerHz: ClosedRange<Float> = -200...(-90)
    public static let defaultAmbientNoiseDBmPerHz: Float = -164.0

    /// Calibrated dBm display bounds for Radio spectrum / waterfall instruments.
    public static let spectrumFloorDBm: Float = -140.0
    public static let spectrumCeilingDBm: Float = -20.0

    @inline(__always)
    public static func dBmToWatts(_ dBm: Double) -> Double {
        pow(10.0, (dBm - 30.0) / 10.0)
    }

    @inline(__always)
    public static func wattsToDBm(_ watts: Double) -> Double {
        10.0 * log10(max(1e-12, watts) * 1000.0)
    }

    /// Auto-scaled watt formatting for controls and tooltips (e.g. "1.0 mW", "10.0 W", "1.5 kW").
    public static func formatWatts(dBm: Float) -> String {
        formatWatts(dBmToWatts(Double(dBm)))
    }

    public static func formatWatts(_ watts: Double) -> String {
        if watts >= 1_000.0 {
            let kw = watts / 1_000.0
            return kw >= 100 ? String(format: "%.0f kW", kw)
                : (kw >= 10 ? String(format: "%.1f kW", kw) : String(format: "%.2f kW", kw))
        } else if watts >= 1.0 {
            return watts >= 100 ? String(format: "%.0f W", watts)
                : (watts >= 10 ? String(format: "%.1f W", watts) : String(format: "%.2f W", watts))
        } else if watts >= 1e-3 {
            let mw = watts * 1_000.0
            return mw >= 100 ? String(format: "%.0f mW", mw)
                : (mw >= 10 ? String(format: "%.1f mW", mw) : String(format: "%.2f mW", mw))
        } else {
            let uw = watts * 1_000_000.0
            return String(format: "%.0f µW", max(1, uw))
        }
    }

    /// Compact watt label for narrow mixer channel faders (e.g. "1mW", "10W", "1.2kW").
    public static func formatWattsCompact(dBm: Float) -> String {
        let watts = dBmToWatts(Double(dBm))
        if watts >= 1_000.0 {
            let kw = watts / 1_000.0
            return kw >= 10 ? String(format: "%.0fkW", kw) : String(format: "%.1fkW", kw)
        } else if watts >= 1.0 {
            return watts >= 10 ? String(format: "%.0fW", watts) : String(format: "%.1fW", watts)
        } else {
            let mw = watts * 1_000.0
            return mw >= 10 ? String(format: "%.0fmW", mw) : String(format: "%.1fmW", mw)
        }
    }

    public static func formatDBm(_ dBm: Float, digits: Int = 1) -> String {
        String(format: "%+.\(digits)f dBm", dBm)
    }

    /// Receiver-referred thermal noise power (dBm) integrated over `bandwidthHz`:
    /// `10*log10(k * T * B * 1000) + NF`.
    public static func thermalNoisePowerDBm(
        bandwidthHz: Double,
        temperatureC: Double? = nil,
        noiseFigureDB: Double = 0.0
    ) -> Double {
        let tempK = temperatureC.map { max(100.0, $0 + 273.15) } ?? referenceTemperatureK
        let psd = 10.0 * log10(boltzmannConstant * tempK * 1000.0)
        return psd + 10.0 * log10(max(1.0, bandwidthHz)) + noiseFigureDB
    }

    /// External environmental noise power (dBm) integrated over `bandwidthHz` at `frequencyHz`,
    /// combining the scene's 100 MHz reference PSD with the continuous ITU-R P.372 slope.
    public static func externalNoisePowerDBm(
        ambientPSDDBmPerHz: Double,
        frequencyHz: Double,
        bandwidthHz: Double
    ) -> Double {
        let extFactor = Double(RadioPropagationModel.externalNoiseFactor(frequencyHz: frequencyHz))
        let freqSlopeDB = 20.0 * log10(max(1e-4, extFactor))
        return ambientPSDDBmPerHz + freqSlopeDB + 10.0 * log10(max(1.0, bandwidthHz))
    }

    /// Total antenna-referred noise power (dBm) combining external ambient noise and RX thermal noise.
    public static func totalNoisePowerDBm(
        ambientPSDDBmPerHz: Double,
        frequencyHz: Double,
        bandwidthHz: Double,
        temperatureC: Double? = nil,
        noiseFigureDB: Double = 0.0
    ) -> Double {
        let extDBm = externalNoisePowerDBm(ambientPSDDBmPerHz: ambientPSDDBmPerHz, frequencyHz: frequencyHz, bandwidthHz: bandwidthHz)
        let thDBm = thermalNoisePowerDBm(bandwidthHz: bandwidthHz, temperatureC: temperatureC, noiseFigureDB: noiseFigureDB)
        let lin = pow(10.0, extDBm / 10.0) + pow(10.0, thDBm / 10.0)
        return 10.0 * log10(max(1e-24, lin))
    }

    /// Convert physical power in dBm (plus optional RX gain in dB) into digital IQ RMS amplitude
    /// where `0 dBFS = adcFullScaleDBm`.
    @inline(__always)
    public static func amplitudeForDBm(_ powerDBm: Double, rxGainDB: Double = 0.0) -> Float {
        Float(pow(10.0, (powerDBm + rxGainDB - adcFullScaleDBm) / 20.0))
    }
}

/// Evaluated link budget and multipath geometry for one TX -> RX pair.
public struct RadioPropagationReport: Sendable {
    public let distanceM: Double
    public let azimuthRadians: Double
    public let spaceLossDB: Double
    public let diffractionLossDB: Double
    public let weatherLossDB: Double
    /// Total isotropic path loss (FSPL + diffraction + weather), in dB (≥ 0).
    public let pathLossDB: Double
    /// True isotropic path gain (`-pathLossDB`), in dB (≤ 0).
    public let pathGainDB: Double
    /// Legacy net path gain relative to 100 MHz at 1 km free space (retained for diagnostics).
    public let relativeGainDB: Double
    public let refractionK: Double
    public let fresnelRadiusM: Double
    public let clearanceM: Double
    public let obstructed: Bool
    public let directDelaySeconds: Double
    public let groundDelaySeconds: Double
    public let groundAmplitude: Double
    public let clutterAmplitude: Double
    public let clutterDopplerHz: Double
    public let thermalNoiseScale: Float
}

public enum RadioPropagationModel {
    public static let speedOfLight = 299_792_458.0
    public static let earthRadiusM = 6_371_000.0
    /// Reference frequency (100 MHz) and distance (1 km) where 0 dB link gain
    /// corresponds to unit carrier amplitude before TX power and RX gain.
    public static let referenceFrequencyHz = 100_000_000.0
    public static let referenceDistanceM = 1_000.0

    /// Continuous ITU-R P.372 inspired external noise scale relative to 100 MHz.
    /// Low VHF (30–100 MHz) rises steeply due to galactic/man-made noise;
    /// UHF/S-band (>300 MHz) flattens as receiver thermal noise dominates.
    public static func externalNoiseFactor(frequencyHz: Double) -> Float {
        let f = max(30_000_000.0, frequencyHz)
        let galacticAndManMade = pow(100_000_000.0 / f, 2.3)
        // Smooth transition to a receiver-thermal floor above ~300 MHz.
        return Float(sqrt(0.15 + 0.85 * galacticAndManMade))
    }

    /// Continuous low-VHF sporadic-E ionospheric coupling factor (vanishes >150 MHz).
    public static func sporadicECoupling(frequencyHz: Double, weather: TVWeatherSettings) -> Double {
        guard weather.enabled, weather.ionization > 0 else { return 0 }
        let f = max(30_000_000.0, frequencyHz)
        return Double(weather.ionization) * min(1.0, pow(80_000_000.0 / f, 3.5)) * (0.6 + 0.4 * Double(weather.sunlight))
    }

    /// Continuous lightning impulse frequency roll-off (strong at 30 MHz, weak at 3 GHz).
    public static func lightningScale(frequencyHz: Double) -> Float {
        let f = max(30_000_000.0, frequencyHz)
        return Float(sqrt(min(1.0, 100_000_000.0 / f)))
    }

    /// Combined realized antenna gain for the selected ray at the TX carrier.
    /// The specular ray leaves both antennas below the horizon.
    public static func antennaGainDB(tx: RadioSceneTX, rx: RadioSceneRX,
                                     path: RadioPropagationReport, groundReflection: Bool = false) -> Double {
        antennaGainDB(
            txAntenna: tx.antennaConfiguration, txHeightM: tx.heightM,
            rxAntenna: rx.antennaConfiguration, rxHeightM: rx.heightM,
            frequencyHz: tx.carrierHz, path: path, groundReflection: groundReflection
        )
    }

    public static func antennaGainDB(
        txAntenna: RadioAntennaSettings?, txHeightM: Double,
        rxAntenna: RadioAntennaSettings?, rxHeightM: Double,
        frequencyHz: Double, path: RadioPropagationReport, groundReflection: Bool = false
    ) -> Double {
        guard txAntenna != nil || rxAntenna != nil else { return 0 }

        let bearing = path.azimuthRadians * 180 / .pi
        let txHeight = groundReflection ? -(txHeightM + rxHeightM) : rxHeightM - txHeightM
        let rxHeight = groundReflection ? txHeight : -txHeight
        let txGain = txAntenna?.gainDBi(frequencyHz: frequencyHz, azimuthDegrees: bearing,
                                       elevationDegrees: atan2(txHeight, path.distanceM) * 180 / .pi) ?? 0
        let rxGain = rxAntenna?.gainDBi(frequencyHz: frequencyHz, azimuthDegrees: bearing + 180,
                                       elevationDegrees: atan2(rxHeight, path.distanceM) * 180 / .pi) ?? 0
        let polarization: Double
        if let txAntenna, let rxAntenna {
            polarization = txAntenna.polarizationGainDB(to: rxAntenna, circularReflection: groundReflection)
        } else {
            polarization = 0
        }
        return txGain + rxGain + polarization
    }

    public static func evaluate(txXKm: Double, txYKm: Double, txHeightM: Double,
                                rxXKm: Double, rxYKm: Double, rxHeightM: Double,
                                frequencyHz: Double,
                                settings s: RadioPropagationSettings) -> RadioPropagationReport {
        let f = max(1_000_000.0, frequencyHz)
        let wavelength = speedOfLight / f
        let dxKm = rxXKm - txXKm
        let dyKm = s.dimension == .twoD ? (rxYKm - txYKm) : 0
        let horizontalKm = max(0.05, hypot(dxKm, dyKm))
        let d = horizontalKm * 1000.0
        let azimuth = atan2(dyKm, dxKm)

        let w = s.weather, wet = w.enabled
        let gradientAdjustment = wet ? 24 * (Double(w.sunlight) - 0.5)
            - 0.12 * (Double(w.humidityPercent) - 50)
            + 0.15 * (Double(w.temperatureC) - 20) : 0
        let inverseK = 1 / Double(s.refractionK) + earthRadiusM * 1e-9 * gradientAdjustment
        let k = min(4.0, max(0.65, 1 / max(0.25, inverseK)))

        // Earth bulge diffraction point along the great-circle path.
        let earthPoint = min(d * 0.9, max(d * 0.1, d / 2 + k * earthRadiusM * (txHeightM - rxHeightM) / d))

        func fresnelV(at x: Double, obstacleHeight: Double) -> (v: Double, clearance: Double, fresnel: Double) {
            let a = max(1.0, min(d - 1.0, x))
            let b = d - a
            let bulge = a * b / (2 * k * earthRadiusM)
            let line = txHeightM + (rxHeightM - txHeightM) * a / d
            let clearance = line - (obstacleHeight + bulge)
            let fresnel = sqrt(wavelength * a * b / d)
            let v = -clearance * sqrt(2 * d / (wavelength * a * b))
            return (v, clearance, fresnel)
        }

        // Check whether the optional terrain ridge / 2D obstacle intersects this TX–RX link.
        var ridgeEffectiveHeight = 0.0
        var ridgeDistanceM = d * 0.5
        if s.ridgeEnabled && s.ridgeHeightM > 0 {
            if s.dimension == .oneD {
                let minX = min(txXKm, rxXKm), maxX = max(txXKm, rxXKm)
                if s.ridgePositionXKm > minX && s.ridgePositionXKm < maxX {
                    let frac = (s.ridgePositionXKm - txXKm) / (rxXKm - txXKm)
                    if frac > 0.05 && frac < 0.95 {
                        ridgeDistanceM = frac * d
                        ridgeEffectiveHeight = Double(s.ridgeHeightM)
                    }
                }
            } else {
                // 2D projection of obstacle center onto TX->RX segment.
                let segLenSq = dxKm * dxKm + dyKm * dyKm
                if segLenSq > 1e-6 {
                    let ox = s.ridgePositionXKm - txXKm
                    let oy = s.ridgePositionYKm - txYKm
                    let t = (ox * dxKm + oy * dyKm) / segLenSq
                    if t > 0.05 && t < 0.95 {
                        let px = txXKm + t * dxKm
                        let py = txYKm + t * dyKm
                        let perpKm = hypot(s.ridgePositionXKm - px, s.ridgePositionYKm - py)
                        if perpKm < s.ridgeRadiusKm {
                            // Smooth dome/ridge profile across obstacle radius.
                            let profile = cos((perpKm / s.ridgeRadiusKm) * (.pi / 2))
                            ridgeDistanceM = t * d
                            ridgeEffectiveHeight = Double(s.ridgeHeightM) * profile * profile
                        }
                    }
                }
            }
        }

        let earthEval = fresnelV(at: earthPoint, obstacleHeight: 0)
        let ridgeEval: (v: Double, clearance: Double, fresnel: Double) = ridgeEffectiveHeight > 0
            ? fresnelV(at: ridgeDistanceM, obstacleHeight: ridgeEffectiveHeight)
            : (v: -10.0, clearance: 1e6, fresnel: earthEval.fresnel)
        let useRidge = ridgeEffectiveHeight > 0 && ridgeEval.v >= earthEval.v
        let activeEval = useRidge ? ridgeEval : earthEval
        let diffractionLoss = activeEval.v > -0.78
            ? 6.9 + 20 * log10(sqrt(pow(activeEval.v - 0.1, 2) + 1) + activeEval.v - 0.1)
            : 0

        // Free-space path loss referenced to 100 MHz @ 1 km.
        let spaceLoss = 20 * log10(4 * .pi * d / wavelength)
        let referenceLoss = 20 * log10(4 * .pi * referenceDistanceM / (speedOfLight / referenceFrequencyHz))

        // Continuous precipitation attenuation across 30–3000 MHz (negligible at VHF,
        // noticeable at L/S band up to 3 GHz).
        let fGHz = f / 1e9
        let rain = Double(w.rainMMHour), snow = Double(w.snowMMHour), fog = Double(w.fogGramsM3)
        let bulkWeather = wet
            ? horizontalKm * pow(fGHz, 2.2) * (0.00035 * pow(rain, 1.05) + 0.00018 * snow + 0.004 * fog)
            : 0
        let surfaceWeather = wet
            ? (0.4 * (rain / 120) + 0.35 * (snow / 20) + 0.1 * max(0, (Double(w.humidityPercent) - 70) / 30)) * min(1.5, 0.3 + 0.4 * fGHz)
            : 0
        let weatherLoss = bulkWeather + surfaceWeather

        // Two-ray ground reflection with Rayleigh roughness attenuation at high frequencies.
        let directLength = hypot(d, txHeightM - rxHeightM)
        let groundLength = hypot(d, txHeightM + rxHeightM)
        let groundDelay = max(0, (groundLength - directLength) / speedOfLight)
        let grazingSin = (txHeightM + rxHeightM) / max(1.0, groundLength)
        let roughnessExponent = 2 * pow(2 * .pi * Double(s.surfaceRoughnessM) * grazingSin / wavelength, 2)
        let roughnessFactor = exp(-min(40.0, roughnessExponent))
        let groundAmp = Double(s.groundReflection) * (wet ? 1 + 0.35 * rain / 120 : 1) * roughnessFactor

        // Clutter / foliage scattering increases with frequency and weather clutter.
        let clutterAmp = wet
            ? Double(w.clutter) * min(0.18, (0.0012 * rain + 0.002 * snow + 0.04 * fog) * (0.4 + 0.6 * fGHz))
            : 0
        // Slight wind-blown foliage Doppler scales linearly with carrier frequency.
        let clutterDoppler = 0.05 * (f / referenceFrequencyHz)

        let pathLoss = spaceLoss + diffractionLoss + weatherLoss
        let relativeGain = referenceLoss - pathLoss
        return RadioPropagationReport(
            distanceM: d,
            azimuthRadians: azimuth,
            spaceLossDB: spaceLoss,
            diffractionLossDB: diffractionLoss,
            weatherLossDB: weatherLoss,
            pathLossDB: pathLoss,
            pathGainDB: -pathLoss,
            relativeGainDB: relativeGain,
            refractionK: k,
            fresnelRadiusM: activeEval.fresnel,
            clearanceM: activeEval.clearance,
            obstructed: activeEval.clearance < 0 || diffractionLoss > 6,
            directDelaySeconds: directLength / speedOfLight,
            groundDelaySeconds: groundDelay,
            groundAmplitude: groundAmp,
            clutterAmplitude: clutterAmp,
            clutterDopplerHz: clutterDoppler,
            thermalNoiseScale: wet ? Float(sqrt((Double(w.temperatureC) + 273.15) / 293.15)) : 1
        )
    }
}
