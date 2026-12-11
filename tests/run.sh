#!/bin/sh
set -eu

project_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT
cp -R "$project_root/src" "$project_root/assets" "$project_root/conf.lua" "$test_root/"
cp "$project_root/tests/regression.lua" "$test_root/main.lua"
mkdir "$test_root/saves"
XDG_DATA_HOME="$test_root/saves" "${LOVE_BIN:-love}" "$test_root"