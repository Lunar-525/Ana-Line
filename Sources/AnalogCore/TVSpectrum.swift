import Foundation
#if os(Windows)
import CRadioHam
#else
import Accelerate
#endif

/// Unscaled forward FFT over separate, equally sized I and Q buffers.
/// The immutable plan may be used concurrently with distinct buffers.
final class SplitComplexFFT {
    private let size: Int
    #if os(Windows)
    private let plan: OpaquePointer
    #else
    private let plan: FFTSetup
    private let log2Size: vDSP_Length
    #endif

    init(log2Size: Int) {
        size = 1 << log2Size
        #if os(Windows)
        plan = radio_dsp_fft_create(UInt32(log2Size))!
        #else
        self.log2Size = vDSP_Length(log2Size)
        plan = vDSP_create_fftsetup(self.log2Size, FFTRadix(kFFTRadix2))!
        #endif
    }

    deinit {
        #if os(Windows)
        radio_dsp_fft_destroy(plan)
        #else
        vDSP_destroy_fftsetup(plan)
        #endif
    }

    func forward(i: inout [Float], q: inout [Float]) {
        precondition(i.count == size && q.count == size)
        i.withUnsafeMutableBufferPointer { real in
            q.withUnsafeMutableBufferPointer { imaginary in
                #if os(Windows)
                radio_dsp_fft_forward(plan, real.baseAddress!, imaginary.baseAddress!)
                #else
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                vDSP_fft_zip(plan, &split, 1, log2Size, FFTDirection(kFFTDirection_Forward))
                #endif
            }
        }
    }
}

/// FFT-shifted, window-energy-normalized power per bin. Frequencies are relative
/// to the nominal transmitted vision carrier; this is an actual received RF
/// IQ tap, before receiver tuning, IF filtering, and AGC.
public struct TVSpectrum: Sendable {
    public let sampleRate: Double
    public let centerHz: Double
    public let powerDB: [Float]
    public var binHz: Double { sampleRate / Double(powerDB.count) }
    public var resolutionHz: Double { binHz * 1.5 } // Hann equivalent noise bandwidth

    public init(sampleRate: Double, centerHz: Double, powerDB: [Float]) {
        self.sampleRate = sampleRate
        self.centerHz = centerHz
        self.powerDB = powerDB
    }
}

/// The FFT plan and window are immutable; each call owns all working buffers.
final class TVSpectrumAnalyzer: @unchecked Sendable {
    private let fft: SplitComplexFFT
    private let window: [Float]
    private let normalization: Float
    init(log2Size: Int = 11) {
        fft = SplitComplexFFT(log2Size: log2Size)
        let size = 1 << log2Size
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size))) }
        normalization = 1 / (Float(size) * window.reduce(0) { $0 + $1 * $1 })
    }
    /// `windows` limits how many short windows are averaged. Power is normalized
    /// by the window count, so this changes the variance of the estimate (and
    /// therefore the refresh cost), never its mean.
    func analyze(i: [Float], q: [Float], rate: Double, centerHz: Double = 0,
                 windows requestedWindows: Int = 8) -> TVSpectrum? {
        let size = window.count
        guard i.count == q.count, i.count >= size, rate.isFinite, rate > 0 else { return nil }
        var re = [Float](repeating: 0, count: size), im = re
        var powers = re
        // Average short windows distributed across the frame. Do not decimate IQ:
        // that would alias the VSB sidebands into the displayed band.
        let windows = min(max(1,requestedWindows), i.count / size)
        i.withUnsafeBufferPointer { ip in
            q.withUnsafeBufferPointer { qp in
                for segment in 0..<windows {
                    let offset = windows == 1 ? 0 : segment * (i.count - size) / (windows - 1)
                    for n in 0..<size {
                        re[n] = ip[offset+n] * window[n]; im[n] = qp[offset+n] * window[n]
                    }
                    fft.forward(i: &re, q: &im)
                    for n in 0..<size { powers[n] += (re[n]*re[n] + im[n]*im[n]) * normalization / Float(windows) }
                }
            }
        }
        let shifted = (0..<size).map { 10 * log10(max(1e-12, powers[($0+size/2)%size])) }
        return TVSpectrum(sampleRate: rate, centerHz: centerHz, powerDB: shifted)
    }
}
