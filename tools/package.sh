#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
engine=${1:-godot}
stage=${2:-.build/package}
revision=$(git rev-parse HEAD)
if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
    echo "Build release assets from a clean checkout." >&2
    exit 1
fi
case "$(uname -s):$(uname -m)" in
    Darwin:arm64) platform=macos-arm64; preset=macOS ;;
    Linux:x86_64) platform=linux-x86_64; preset=Linux ;;
    *) echo "Unsupported release builder" >&2; exit 1 ;;
esac
mkdir -p "$stage"
stage=$(cd "$stage" && pwd)
tmp=$(mktemp -d "$stage/build.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/desktop" "$tmp/server"
make bootstrap
"$engine" --headless --path client --editor --import
"$engine" --headless --path client --export-pack "$preset" "$tmp/desktop/relayfront.pck"
cp .build/relayfront-server "$tmp/server/"
cp -R client/content "$tmp/server/"
cp README.md LICENSE THIRD_PARTY.md "$tmp/server/"
printf '%s\n' "$revision" > "$tmp/server/SOURCE_SHA"
cp -R "$tmp/server/"* "$tmp/desktop/"
if [[ "$platform" == macos-arm64 ]]; then
    app=$(cd "$(dirname "$engine")/../.." && pwd)
    ditto "$app" "$tmp/desktop/Godot.app"
else
    cp "$engine" "$tmp/desktop/godot"
    chmod +x "$tmp/desktop/godot"
fi
cp "$RELAYFRONT_GODOT_LICENSE" "$tmp/desktop/GODOT_LICENSE.txt"
cp "$RELAYFRONT_GODOT_COPYRIGHT" "$tmp/desktop/GODOT_COPYRIGHT.txt"
cat > "$tmp/desktop/play" <<'LAUNCHER'
#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export RELAYFRONT_SERVER="$here/relayfront-server"
export RELAYFRONT_CONTENT="$here/content"
engine="$here/godot"
if [[ -d "$here/Godot.app" ]]; then
    engine="$here/Godot.app/Contents/MacOS/Godot"
fi
exec "$engine" --main-pack "$here/relayfront.pck" "$@"
LAUNCHER
chmod +x "$tmp/desktop/play"
tar -C "$tmp/desktop" -czf "$stage/relayfront-desktop-$platform.tar.gz" .
tar -C "$tmp/server" -czf "$stage/relayfront-server-$platform.tar.gz" .
mkdir -p "$tmp/fresh-desktop" "$tmp/fresh-server"
tar -C "$tmp/fresh-desktop" -xzf "$stage/relayfront-desktop-$platform.tar.gz"
tar -C "$tmp/fresh-server" -xzf "$stage/relayfront-server-$platform.tar.gz"
(
    cd "$tmp/fresh-server"
    ./relayfront-server --content content --validate
    ./relayfront-server --content content --self-test
)
(
    cd "$tmp/fresh-desktop"
    ./play --headless --max-fps 60 --quit-after 1500 -- --smoke
) | tee "$stage/desktop-smoke-$platform.txt"
grep -F 'DESKTOP_SMOKE drill_win 1 ' "$stage/desktop-smoke-$platform.txt"
