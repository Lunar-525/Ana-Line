import Foundation

/// A two-pixel guard band for the FIR decoder. The clamped edge taps otherwise
/// create a large colour transient on the first/last columns. Repeating the
/// interior pixel keeps CPU and GPU output aligned without changing active
/// picture interior.
enum TVCableEdgeGuard {
    static func apply(_ pixels: [SIMD3<Float>], width: Int, height: Int) -> [SIMD3<Float>] {
        guard width > 4, height > 0, pixels.count == width * height else { return pixels }
        var output = pixels
        for row in 0..<height {
            let base = row * width
            let left = pixels[base + 2]
            let right = pixels[base + width - 3]
            output[base] = left
            output[base + 1] = left
            output[base + width - 2] = right
            output[base + width - 1] = right
        }
        return output
    }
}
