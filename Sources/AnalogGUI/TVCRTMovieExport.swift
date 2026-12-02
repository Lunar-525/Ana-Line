import AppKit
import CoreGraphics
import AnalogCore
import AnalogImaging

@MainActor
final class TVMovieExportOptions: NSObject {
    let crt = NSButton(checkboxWithTitle: L("Apply CRT Filter"), target: nil, action: nil)
    let hdr = NSButton(checkboxWithTitle: L("Export HDR (10-bit HEVC)"), target: nil, action: nil)
    let view = NSStackView()

    override init() {
        super.init()
        crt.isEnabled = TVCRTDisplay.isAvailable
        crt.target = self
        crt.action = #selector(updateHDRAvailability)
        hdr.state = UserDefaults.standard.object(forKey: "tvCRTHDR") as? Bool == false ? .off : .on
        updateHDRAvailability()
        view.orientation = .vertical
        view.alignment = .leading
        view.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        view.addArrangedSubview(crt)
        view.addArrangedSubview(hdr)
        view.frame.size = view.fittingSize
    }

    @objc private func updateHDRAvailability() { hdr.isEnabled = crt.state == .on }
}

struct TVCRTMovieSettings {
    let hdr: Bool
    let standard: TVStandard
    let lines: Int
    let scanlines: Double
    let maskType: Int
    let maskStrength: Double
    let pixelPerfect: Bool
    let peak: Double
    let beam: TVCRTBeamSettings
    let glass: TVCRTGlassSettings

    @MainActor
    init(standard: TVStandard, hdr: Bool, defaults: UserDefaults = .standard) {
        func number(_ key: String, _ fallback: Double) -> Double {
            defaults.object(forKey: key) as? Double ?? fallback
        }
        func flag(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

        self.standard = standard
        self.hdr = hdr
        lines = TVCRTDisplay.Renderer.crtLineCount(number("tvCRTLines", 240), maximum: Double(standard.height))
        scanlines = flag("tvCRTAutomaticLines") ? 0 : TVCRTDisplay.Renderer.lineCount(
            number("tvCRTScanlines", 480), crtLines: Double(lines), maximum: Double(standard.height))
        maskType = defaults.object(forKey: "tvCRTMaskType") as? Int ?? TVCRTMaskType.apertureGrille.rawValue
        maskStrength = number("tvCRTMaskStrength", 0.8)
        pixelPerfect = flag("tvCRTPixelPerfectStripes")
        peak = TVCRTDisplay.Renderer.peak(hdr: hdr,
            brightness: flag("tvCRTAutoBrightness") ? 10 : number("tvCRTBrightness", 2), headroom: 10)
        beam = TVCRTBeamSettings(spot: number("tvCRTBeamSpot", 0.35),
            decayMS: number("tvCRTPhosphorDecayMS", 18), convergence: number("tvCRTConvergence", 0.25))
        glass = TVCRTGlassSettings(scatter: number("tvCRTGlassScatter", 0.12),
            halo: number("tvCRTGlassHalo", 0.18), radius: number("tvCRTGlassRadius", 12),
            reflection: 0, curvature: TVCRTDisplay.curvatureCoefficient(number("tvCRTCurvature", 0.5)))
    }

    var height: Int {
        // HDR 4:2:0 uses a 2×2 chroma grid, so give each RGB stripe at least two pixels.
        let pitch = hdr ? 6 : 3
        let triads = (4 * lines + 1) / 3
        let minimumForStripeWidth = (3 * pitch * triads + 3) / 4
        let usesIntegerStripes = pixelPerfect && TVCRTPixelPerfect.isStripe(maskType)
        let activeRows = usesIntegerStripes ? lines : max(lines, Int(scanlines))
        let minimum = max(standard.height, pitch * activeRows, minimumForStripeWidth)
        return (minimum + 5) / 6 * 6
    }
    var width: Int { height * 4 / 3 }

    @MainActor
    func makeDisplayExport() throws -> TVVideoDisplayExport {
        let renderer = TVCRTDisplay.Renderer()
        guard renderer.available else { throw TVStillExportError.rendering }
        renderer.update(image: nil, hdr: hdr, brightness: peak, automaticBrightness: false,
            scanlines: scanlines, crtLines: Double(lines), maskStrength: maskStrength,
            maxLines: Double(standard.height), maskType: maskType, curvature: glass.curvature,
            pixelPerfectStripes: pixelPerfect, beam: beam, glass: glass)
        try renderer.prepareMovie(width: width, height: height)
        let sharedFrame: TVVideoDisplayExport.HDRFrameRenderer?
        let sharedTexture: TVVideoDisplayExport.HDRTextureRenderer?
        if hdr {
            sharedFrame = { image, time, output in
                try await renderer.renderHDRMovieFrame(image, into: output, peak: peak, time: time)
            }
            sharedTexture = { texture, time, output in
                try await renderer.renderHDRMovieFrame(texture, into: output, peak: peak, time: time)
            }
        } else {
            sharedFrame = nil
            sharedTexture = nil
        }
        return TVVideoDisplayExport(width: width, height: height, format: hdr ? .hdrPQ : .sdr,
            renderHDRFrame: sharedFrame, renderHDRTexture: sharedTexture) { image, time in
            try await renderer.renderMovieFrame(image, peak: peak, hdr: hdr, time: time)
        }
    }
}
