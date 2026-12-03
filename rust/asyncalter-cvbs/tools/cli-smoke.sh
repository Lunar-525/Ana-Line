#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Run from the crate root after cargo build --release.
set -euo pipefail
bin=${BIN:-target/release/asyncalter}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ffmpeg -nostdin -v error -f lavfi -i 'testsrc=size=720x576:rate=25' \
  -frames:v 3 -c:v rawvideo -pix_fmt rgb24 -f rawvideo "$tmp/ffmpeg.rgb"
python3 - "$tmp" <<'PY'
from pathlib import Path
from array import array
import sys
p = Path(sys.argv[1])
values = array('f', (x / 255 for x in (p / 'ffmpeg.rgb').read_bytes()))
if sys.byteorder == 'big':
    values.byteswap()
(p / 'input.f32le').write_bytes(values.tobytes())
PY
"$bin" encode pal 4 "$tmp/input.f32le" "$tmp/cvbs.f32le" 29
"$bin" decode pal 4 "$tmp/cvbs.f32le" "$tmp/separate.f32le" 29
"$bin" roundtrip pal 4 "$tmp/input.f32le" "$tmp/combined.f32le" 29
cmp "$tmp/separate.f32le" "$tmp/combined.f32le"
head -c 23 "$tmp/input.f32le" > "$tmp/truncated"
if "$bin" encode pal 4 "$tmp/truncated" "$tmp/combined.f32le"; then
    echo 'Malformed input accepted' >&2
    exit 1
fi
cmp "$tmp/separate.f32le" "$tmp/combined.f32le"
"$bin" unified pal 4 "$tmp/input.f32le" "$tmp/unified.f32le" 29
test "$(wc -c < "$tmp/input.f32le")" = "$(wc -c < "$tmp/unified.f32le")"
if cmp -s "$tmp/unified.f32le" "$tmp/separate.f32le"; then
    echo 'Unified output unexpectedly equals the baseband-only path' >&2
    exit 1
fi
echo 'CLI smoke test passed (baseband and unified RF)'
