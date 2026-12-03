#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Compile only the pinned Swift reference stages and fixture adapters.
set -euo pipefail
if [[ $# != 2 && $# != 3 ]]; then
  echo "Usage: $0 /path/to/Ana-Line /path/to/output [--unified]"; exit 2
fi
repo=$(cd "$1" && pwd)
mkdir -p "$2"; out=$(cd "$2" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ ${3:-} == --unified ]]; then
  cp "$here/swift-unified-fixture.swift" "$tmp/main.swift"
else
  cp "$here/swift-rf-fixture.swift" "$tmp/main.swift"
fi
cp "$here/swift-rf-shim.swift" "$tmp/Shim.swift"
python3 - "$repo" "$tmp" "${3:-}" <<'PY'
from pathlib import Path
from sys import argv
repo,tmp=map(Path,argv[1:3])
unified=argv[3]=="--unified"
src=repo/'Sources/AnalogCore'
def read(name):
    return (src/(name+'.swift')).read_text()
def through(body, start, end):
    return start+body.split(start,1)[1].split(end,1)[0]
def stage(name,body):
    (tmp/(name+'.swift')).write_text(body.replace('import Accelerate',
        '#if canImport(Accelerate)\nimport Accelerate\n#endif'))
for name in ('TVStandard','TVEngine','TVTransmitter','TVChannelSignal','TVChannelModulator',
             'TVComplexResampler','TVSoundExtractor','TVSoundModulator','TVSoundDemodulator',
             'TVTransmitChain','TVPropagation','TVLightning','TVSignpost','TVProcessContract','TVReceiverFrontEnd'):
    body=read(name)
    if name == 'TVSoundModulator':
        # Same arithmetic, explicit Double temporaries for Linux's type checker.
        old="""        var k = (-radius...radius).map { n in
            Float((n == 0 ? 2*fc : sin(2 * .pi * fc * Double(n))/(.pi * Double(n))) *
                  (0.54+0.46*cos(.pi * Double(n)/Double(radius))))
        }"""
        new="""        var k = (-radius...radius).map { n -> Float in
            let t = Double(n)
            let a: Double = n == 0 ? 2*fc : sin(2 * Double.pi * fc * t)/(Double.pi * t)
            let b: Double = 0.54+0.46*cos(Double.pi * t/Double(radius))
            return Float(a*b)
        }"""
        assert old in body
        body=body.replace(old,new)
    stage(name,body)
if unified:
    for name in ('TVReceiveChain','TVUnifiedChannelEngine'):
        stage(name,read(name))
    stage('Damage',read('TVDamageModels'))
else:
    stage('Damage','import Foundation\n'+read('TVDamageModels').split('struct TVAGCDynamics',1)[0])
profile=read('TVChainProfile')
stage('TVChainProfile',profile.split('    public static func forThermalState',1)[0] +
    '    public static let mobile'+profile.split('    public static let mobile',1)[1])
stage('SoundClock',read('TerrestrialSound').split('public struct TerrestrialSoundReception',1)[0])
t=read('Terrestrial')
if unified:
    # Explicit types avoid Linux Swift's expression type-check timeout.
    old='''        let intervals = zip(edges.dropFirst(),edges).map { Double($0-$1) }.filter {
            abs($0-s.samplesPerLine) < rate*0.8e-6
        }.sorted()'''
    new='''        let differences: [Double] = zip(edges.dropFirst(),edges).map { (a: Int, b: Int) -> Double in Double(a-b) }
        let intervals = differences.filter { abs($0-s.samplesPerLine) < rate*0.8e-6 }.sorted()'''
    assert old in t
    t=t.replace(old,new)
    a=t.index('            decoded = TVDecodeResult(frame: try TVFrame(standard: s, rgb: decoded.frame.rgb.map')
    b=t.index('\n        }',a)
    t=t[:a]+'''            let pixels: [SIMD3<Float>] = decoded.frame.rgb.map { value -> SIMD3<Float> in
                let r: Float = max(0,(value.x-0.075)/0.925)
                let g: Float = max(0,(value.y-0.075)/0.925)
                let b: Float = max(0,(value.z-0.075)/0.925)
                return SIMD3(r,g,b)
            }
            let frame = try TVFrame(standard: s, rgb: pixels)
            decoded = TVDecodeResult(frame: frame, recoveredLines: decoded.recoveredLines,
                colorLockedLines: decoded.colorLockedLines, meanBurstAmplitude: decoded.meanBurstAmplitude)'''+t[b:]
stage('TxSupport','import Foundation\nimport Dispatch\nimport Accelerate\n'
    +through(t,'public enum TerrestrialSystem','public enum TelevisionLock')
    +(through(t,'public enum TelevisionLock','public struct TerrestrialTimings') if unified else '')
    +through(t,'public struct TerrestrialTimings','public struct TerrestrialReception')
    +(through(t,'public struct TerrestrialReception','struct TelevisionFIR') if unified else '')
    +through(t,'struct TelevisionFIR','private struct TVCarrierDetect')
    +(through(t,'private struct TVCarrierDetect','public struct VSBModulator') if unified else '')
    +through(t,'public struct VSBModulator','public struct TerrestrialReceiver')
    +(through(t,'public struct TerrestrialReceiver','public struct TerrestrialEngine')
      .split('/// Own one instance per continuous playback session.',1)[0] if unified else ''))
PY
"${SWIFTC:-swiftc}" -O -swift-version 6 -module-cache-path "$tmp/module-cache" "$tmp/"*.swift -o "$tmp/golden"
"$tmp/golden" "$out"
