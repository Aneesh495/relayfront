#!/usr/bin/env bash
set -euo pipefail
version=4.8-stable
out=${1:?Usage: get-godot.sh workspace-directory}
case "$(uname -s):$(uname -m)" in
    Darwin:arm64) asset="Godot_v${version}_macos.arm64.zip" ;;
    Linux:x86_64) asset="Godot_v${version}_linux.x86_64.zip" ;;
    *) echo "Unsupported Godot builder" >&2; exit 1 ;;
esac
mkdir -p "$out"
out=$(cd "$out" && pwd)
base="https://github.com/godotengine/godot-builds/releases/download/$version"
curl -fLsS --retry 3 --max-time 180 --max-filesize 200000000 "$base/$asset" -o "$out/$asset"
curl -fLsS --retry 3 --max-time 45 "$base/SHA512-SUMS.txt" -o "$out/SHA512-SUMS.txt"
(
    cd "$out"
    awk -v asset="$asset" '$2 == asset || $2 == "*" asset' SHA512-SUMS.txt > check.sha512
    test -s check.sha512
    shasum -a 512 -c check.sha512 >&2
    unzip -qo "$asset"
)
for name in LICENSE COPYRIGHT; do
    curl -fLsS --retry 3 --max-time 45 "https://raw.githubusercontent.com/godotengine/godot/$version/$name.txt" -o "$out/$name.txt"
done
case "$asset" in
    *macos*) printf '%s\n' "$out/Godot.app/Contents/MacOS/Godot" ;;
    *) printf '%s\n' "$out/${asset%.zip}" ;;
esac
