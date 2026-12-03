#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
if [[ $# != 2 ]]; then
  echo "Usage: $0 /path/to/Ana-Line /path/to/output"; exit 2
fi
repo=$(cd "$1" && pwd)
mkdir -p "$2"; out=$(cd "$2" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$repo/Sources/AnalogCore/TVStandard.swift" "$tmp"
cp "$here/swift-fixture.swift" "$tmp/main.swift"
python3 - "$repo" "$tmp" <<'PY'
from pathlib import Path
from sys import argv
repo, tmp=map(Path,argv[1:])
src=repo/'Sources/AnalogCore'
engine=(src/'TVEngine.swift').read_text()
shim="""#if canImport(Accelerate)
import Accelerate
#else
typealias vDSP_Length = Int
func vDSP_conv(_ x: UnsafePointer<Float>, _ xs: Int,
               _ k: UnsafePointer<Float>, _ ks: Int,
               _ y: UnsafeMutablePointer<Float>, _ ys: Int,
               _ n: Int, _ taps: Int) {
    for i in 0..<n {
        var sum: Float = 0
        for j in 0..<taps { sum += x[(i+j)*xs] * k[j*ks] }
        y[i*ys] = sum
    }
}
#endif"""
assert engine.count('import Accelerate')==1
(tmp/'TVEngine.swift').write_text(engine.replace('import Accelerate',shim))
isolated=[
 ('TVDamageModels.swift','public struct TVEncoderDamageSettings:', 'public struct TVVSBFilterSettings:'),
 ('Terrestrial.swift','public struct TVSyncTiming:', 'public struct TerrestrialReceiver:'),
]
(tmp/'SharedTypes.swift').write_text('import Foundation\n' + '\n'.join(
  a + (src/name).read_text().split(a,1)[1].split(b,1)[0] for name,a,b in isolated
))
PY
"${SWIFTC:-swiftc}" -O -swift-version 6 -module-cache-path "$tmp/module-cache" "$tmp/"*.swift -o "$tmp/golden"
"$tmp/golden" "$out"
