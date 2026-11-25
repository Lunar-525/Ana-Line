import AVFoundation
import CoreVideo
import VideoToolbox
import AnalogCore

/// The GPU fills the buffer before it is handed back to the export actor.
/// AVAssetWriter owns its use after append. The pool recycles released surfaces.
public final class TVHDRPixelBuffer: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer

    fileprivate init(_ pixelBuffer: CVPixelBuffer) { self.pixelBuffer = pixelBuffer }
}

/// Used serially by TVRenderer's export actor. The writer compresses the
/// IOSurface-backed input in process, with hardware acceleration required.
final class TVHDRMovieWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frameDuration: CMTime
    private var frameIndex: Int64 = 0

    init(url: URL, width: Int, height: Int, standard: TVStandard) throws {
        frameDuration = standard == .pal ? CMTime(value: 1, timescale: 25) : CMTime(value: 1001, timescale: 30_000)
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieTimeScale = frameDuration.timescale
        // SMPTE ST 2086 data uses big-endian G, B, R, white point and luminance.
        var mastering = Data()
        for component: UInt16 in [8500, 39850, 6550, 2300, 35400, 14600, 15635, 16450] {
            withUnsafeBytes(of: component.bigEndian) { mastering.append(contentsOf: $0) }
        }
        for luminance: UInt32 in [10_000_000, 1] {
            withUnsafeBytes(of: luminance.bigEndian) { mastering.append(contentsOf: $0) }
        }

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoPixelAspectRatioKey: [
                AVVideoPixelAspectRatioHorizontalSpacingKey: 1,
                AVVideoPixelAspectRatioVerticalSpacingKey: 1,
            ],
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoAverageBitRateKey: max(12_000_000, Double(width) * Double(height) * standard.frameRate * 0.4),
                AVVideoExpectedSourceFrameRateKey: standard.frameRate,
                AVVideoAllowFrameReorderingKey: false,
                kVTCompressionPropertyKey_MasteringDisplayColorVolume as String: mastering,
            ],
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw TVVideoError.invalidFrame }
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.mediaTimeScale = frameDuration.timescale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw TVVideoError.invalidFrame }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TVVideoError.invalidFrame }
        writer.startSession(atSourceTime: .zero)
    }

    func acquireBuffer() throws -> TVHDRPixelBuffer? {
        guard writer.status == .writing, let pool = adaptor.pixelBufferPool else {
            throw writer.error ?? TVVideoError.invalidFrame
        }
        guard input.isReadyForMoreMediaData else { return nil }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool,
            [kCVPixelBufferPoolAllocationThresholdKey as String: 6] as CFDictionary, &buffer)
        if status == kCVReturnWouldExceedAllocationThreshold { return nil }
        guard status == kCVReturnSuccess, let buffer else { throw TVVideoError.invalidFrame }
        CVBufferSetAttachments(buffer, [
            kCVImageBufferColorPrimariesKey as String: kCVImageBufferColorPrimaries_ITU_R_2020,
            kCVImageBufferTransferFunctionKey as String: kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
            kCVImageBufferYCbCrMatrixKey as String: kCVImageBufferYCbCrMatrix_ITU_R_2020,
            kCVImageBufferChromaLocationTopFieldKey as String: kCVImageBufferChromaLocation_Center,
            kCVImageBufferChromaLocationBottomFieldKey as String: kCVImageBufferChromaLocation_Center,
        ] as CFDictionary, .shouldPropagate)
        return TVHDRPixelBuffer(buffer)
    }

    func appendIfReady(_ buffer: TVHDRPixelBuffer) throws -> Bool {
        guard writer.status == .writing else { throw writer.error ?? TVVideoError.invalidFrame }
        guard input.isReadyForMoreMediaData else { return false }
        guard adaptor.append(buffer.pixelBuffer, withPresentationTime: time(for: frameIndex)) else {
            throw writer.error ?? TVVideoError.invalidFrame
        }
        frameIndex += 1
        return true
    }

    func beginFinishing() {
        input.markAsFinished()
        writer.endSession(atSourceTime: time(for: frameIndex))
        writer.finishWriting {}
    }

    func isFinished() throws -> Bool {
        switch writer.status {
        case .writing: false
        case .completed: true
        default: throw writer.error ?? TVVideoError.invalidFrame
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    private func time(for index: Int64) -> CMTime {
        CMTime(value: index * frameDuration.value, timescale: frameDuration.timescale)
    }
}
