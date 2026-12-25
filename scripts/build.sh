#!/bin/bash
# Build and test the complete Apple Silicon release without changing login items.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && "$EUID" != 0 ]] || {
  echo 'Build as a regular user on Apple Silicon.' >&2
  exit 1
}
mkdir -p build dist
stage="$(mktemp -d "$root/build/package.XXXXXXXX")"
app="$stage/VoiceDirect.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin" "$resources"
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

target=aarch64-apple-darwin
(
  cd agent
  export CARGO_TARGET_DIR="$PWD/target"
  export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/local"$'\x1f'"--remap-path-prefix=$PWD=/src"
  cargo test --release --locked --target "$target"
  cargo build --release --locked --target "$target"
  install -m 755 "target/$target/release/voice-direct" "$bin/voice-direct"
)
printf 'let helperSHA = "%s"\n' "$(sha "$bin/voice-direct")" > "$stage/HelperDigest.swift"
python3 scripts/notices.py > "$resources/Notices.txt"

# Extract only the original signed Redirector app from the pinned PyPI package.
wheel="$root/build/redirector.whl"
url='https://files.pythonhosted.org/packages/7f/57/fecefcff11ea01f31b4cfcae3a2b7862d8a6cbf9a93b8f91bc6bbea535bc/mitmproxy_macos-0.12.16-py3-none-any.whl'
expected='aeec3a4e5d0d1bc5c98b296dc2cccd69703188e5946250d4f67f1e6b149823e0'
if [[ ! -f "$wheel" ]]; then
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 "$url" -o "$stage/download.whl"
  [[ "$(sha "$stage/download.whl")" == "$expected" ]] || { echo 'Download checksum mismatch' >&2; exit 1; }
  mv "$stage/download.whl" "$wheel"
fi
[[ "$(sha "$wheel")" == "$expected" ]] || { echo 'Cached wheel checksum mismatch' >&2; exit 1; }
unzip -p "$wheel" 'mitmproxy_macos/Mitmproxy Redirector.app.tar' > "$resources/Redirector.tar"
(
  cd "$stage"
  swift "$root/app/icon.swift"
  iconutil -c icns VoiceDirect.iconset -o "$resources/VoiceDirect.icns"
)
swiftc -O -parse-as-library -target arm64-apple-macos13.0 app/Core.swift app/Main.swift \
  "$stage/HelperDigest.swift" -o "$bin/VoiceDirect"
cp app/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
for file in "$bin/"*; do
  lipo "$file" -verify_arch arm64
  if LC_ALL=C grep -aFq "$HOME/" "$file"; then
    echo 'A local home directory is embedded in the build.' >&2
    exit 1
  fi
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
"$bin/VoiceDirect" --verify-only
asset=VoiceDirect-Apple-Silicon.zip
ditto -c -k --keepParent --norsrc "$app" "$stage/$asset"
ditto -x -k "$stage/$asset" "$stage/verify"
codesign --verify --deep --strict "$stage/verify/VoiceDirect.app"
diff -qr "$app" "$stage/verify/VoiceDirect.app"
mv "$stage/$asset" dist/
(cd dist && shasum -a 256 "$asset" > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
echo "App built at $app"
echo "Release ZIP and checksums are in $root/dist"
