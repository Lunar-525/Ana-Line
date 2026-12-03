// SPDX-License-Identifier: AGPL-3.0-only
// Scalar oracle adapters, compiled only on platforms without Accelerate.
import Foundation
#if !canImport(Accelerate)
typealias vDSP_Length = Int
typealias vDSP_Stride = Int
func vDSP_conv(_ x: UnsafePointer<Float>, _ xs: Int,
               _ k: UnsafePointer<Float>, _ ks: Int,
               _ y: UnsafeMutablePointer<Float>, _ ys: Int, _ count: Int, _ taps: Int) {
    for i in 0..<count {
        var a: Float=0
        for j in 0..<taps { a += x[(i+j)*xs]*k[j*ks] }
        y[i*ys]=a
    }
}
func vDSP_desamp(_ x: UnsafePointer<Float>, _ step: Int,
                 _ k: UnsafePointer<Float>, _ y: UnsafeMutablePointer<Float>, _ count: Int, _ taps: Int) {
    for i in 0..<count {
        var a: Float=0
        for j in 0..<taps { a += x[i*step+j]*k[j] }
        y[i]=a
    }
}
func vDSP_vsmul(_ x: UnsafePointer<Float>, _ xs: Int, _ a: UnsafePointer<Float>,
                _ y: UnsafeMutablePointer<Float>, _ ys: Int, _ n: Int) {
    for i in 0..<n { y[i*ys]=x[i*xs]*a.pointee }
}
func vDSP_vsmsa(_ x: UnsafePointer<Float>, _ xs: Int, _ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>,
                _ y: UnsafeMutablePointer<Float>, _ ys: Int, _ n: Int) {
    for i in 0..<n { y[i*ys]=x[i*xs]*a.pointee+b.pointee }
}
func vDSP_minv(_ x: UnsafePointer<Float>, _ xs: Int, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
    y.pointee = (0..<n).map {x[$0*xs]}.min() ?? 0
}
func vDSP_svesq(_ x: UnsafePointer<Float>, _ xs: Int, _ y: UnsafeMutablePointer<Float>, _ n: Int) {
    var sum:Float=0
    for i in 0..<n { let v=x[i*xs];sum+=v*v }
    y.pointee=sum
}
func vvlogf(_ y: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ n: UnsafePointer<Int32>) {
    for i in 0..<Int(n.pointee) {y[i]=log(x[i])}
}
func vvsqrtf(_ y: UnsafeMutablePointer<Float>, _ x: UnsafePointer<Float>, _ n: UnsafePointer<Int32>) {
    for i in 0..<Int(n.pointee) {y[i]=sqrt(x[i])}
}
func vvsincosf(_ s: UnsafeMutablePointer<Float>, _ c: UnsafeMutablePointer<Float>,
               _ x: UnsafePointer<Float>, _ n: UnsafePointer<Int32>) {
    for i in 0..<Int(n.pointee) {let v=x[i];s[i]=sin(v);c[i]=cos(v)}
}
func vDSP_vsub(_ a: UnsafePointer<Float>, _ sa: Int, _ b: UnsafePointer<Float>, _ sb: Int,
               _ out: UnsafeMutablePointer<Float>, _ so: Int, _ n: Int) {
    for i in 0..<n {out[i*so]=b[i*sb]-a[i*sa]}
}
func vDSP_vadd(_ a: UnsafePointer<Float>, _ sa: Int, _ b: UnsafePointer<Float>, _ sb: Int,
               _ out: UnsafeMutablePointer<Float>, _ so: Int, _ n: Int) {
    for i in 0..<n {out[i*so]=a[i*sa]+b[i*sb]}
}
func vvatan2f(_ out: UnsafeMutablePointer<Float>, _ y: UnsafePointer<Float>,
              _ x: UnsafePointer<Float>, _ n: UnsafePointer<Int32>) {
    for i in 0..<Int(n.pointee) {out[i]=atan2(y[i],x[i])}
}
func vDSP_sve(_ x: UnsafePointer<Float>, _ stride: Int, _ out: UnsafeMutablePointer<Float>, _ n: Int) {
    var sum:Float=0
    for i in 0..<n {sum+=x[i*stride]}
    out.pointee=sum
}
#endif

// Display-only spectrum tap; its output is not used by the receiver DSP.
public struct TVSpectrum: Sendable {}
struct TVSpectrumAnalyzer: Sendable {
    init(log2Size:Int = 10) {}
    func analyze(i:[Float],q:[Float],rate:Double,centerHz:Double = 0,windows:Int)->TVSpectrum? {nil}
}
