// SPDX-License-Identifier: AGPL-3.0-only
import AsyncAlterCVBS
let frames = 720 * 480
let std: UInt32 = 1
guard let engine = aa_cvbs_engine_new(3) else { fatalError("engine") }
defer { aa_cvbs_engine_free(engine) }
let count = aa_cvbs_sample_count(std, 1)
precondition(count == 477750)
let rgb: [Float] = Array(repeating: 0.35, count: frames * 3)
var cvbs: [Float] = Array(repeating: 0, count: count)
var output: [Float] = Array(repeating: 0, count: rgb.count)
let bad = rgb.withUnsafeBufferPointer { src in
    cvbs.withUnsafeMutableBufferPointer { dst in
        aa_cvbs_encode(engine, std, 1, src.baseAddress, src.count, dst.baseAddress, dst.count - 1)
    }
}
precondition(bad == -2)
let enc = rgb.withUnsafeBufferPointer { src in
    cvbs.withUnsafeMutableBufferPointer { dst in
        aa_cvbs_encode(engine, std, 1, src.baseAddress, src.count, dst.baseAddress, dst.count)
    }
}
precondition(enc == 0)
let dec = cvbs.withUnsafeBufferPointer { src in
    output.withUnsafeMutableBufferPointer { dst in
        aa_cvbs_decode(engine, std, 1, src.baseAddress, src.count, dst.baseAddress, dst.count)
    }
}
precondition(dec == 0)
precondition(abs(output[5000] - 0.35) < 0.025)
print("Swift → Rust C ABI: NTSC encode/decode and undersized buffer OK")
