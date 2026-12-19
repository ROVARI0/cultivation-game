#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export XDG_DATA_HOME="$tmp/data"
mkdir -p "$tmp/game" "$XDG_DATA_HOME"
cp -R "$root"/{assets,src,main.lua,conf.lua} "$tmp/game/"
sed -i 's/cultivation-project3-world-v5/cultivation-project1-regression/g' "$tmp/game"/{main,conf}.lua
sed -i '1i os.time = function() return 123456 end' "$tmp/game/main.lua"
printf '\n' >> "$tmp/game/main.lua"
cat "$root/tests/regression.lua" >> "$tmp/game/main.lua"
"${LOVE_BIN:-love}" "$tmp/game"
if [[ -n "${1:-}" ]]; then
    mkdir -p "$1"
    cp "$tmp/data/love/cultivation-project1-regression/"*.png "$1/"
fi
