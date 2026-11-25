import AppKit
import ImageIO
import UniformTypeIdentifiers

enum TVStillExportError: LocalizedError {
    case rendering
    case encoding

    var errorDescription: String? {
        switch self {
        case .rendering: L("The preview frame could not be rendered.")
        case .encoding: L("The PNG could not be encoded.")
        }
    }
}

enum TVStillExport {
    @MainActor
    static func render(_ image: NSImage, crt: TVCRTDisplay.Renderer?) throws -> CGImage {
        // The preview image's point size is the broadcast raster in square pixels.
        let width = Int(image.size.width) * 4
        let height = Int(image.size.height) * 4
        if let crt { return try crt.renderStill(image, width: width, height: height) }

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw TVStillExportError.rendering }
        bitmap.interpolationQuality = .high
        bitmap.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = bitmap.makeImage() else { throw TVStillExportError.rendering }
        return result
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw TVStillExportError.encoding }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw TVStillExportError.encoding }
        try (data as Data).write(to: url, options: .atomic)
    }
}

extension PreviewModel {
    var canExportTVStill: Bool { tool == .tv && !busy && tvDuration > 0 && tvHasPreviewFrame }

    func exportTVStill() {
        guard canExportTVStill, let preview = tvPreviewState.processed else { return }
        let frame: CGImage
        do {
            frame = try TVStillExport.render(preview, crt: tvPreviewState.crtRenderer)
        } catch {
            showTVStillExportError(error)
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "AnaLine-Still.png"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try TVStillExport.writePNG(frame, to: output)
                }.value
                tvPreviewState.status = String(format: L("Still frame exported · %@"), output.lastPathComponent)
            } catch {
                showTVStillExportError(error)
            }
        }
    }

    private func showTVStillExportError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = L("Export failed:")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
