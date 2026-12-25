#!/bin/bash
cd "$(dirname "$0")" || exit 1
# Record the caller's compiler before common.sh selects paths for macOS utilities.
user_rustc="$(type -P "${RUSTC:-rustc}" || true)"
user_cargo="$(type -P cargo || true)"
user_rustup="$(type -P rustup || true)"
source ./common.sh || exit 1
echo "Voice Direct 0.1.2 • experimental Apple Silicon build"
echo "Installs a per-user login agent and uses Mitmproxy Redirector for Discord flows."
echo "Quit any earlier Python helper or active mitmproxy capture first."
xcrun --find clang >/dev/null 2>&1 || die "Run xcode-select --install, finish installation, then run this again."
case "${1:-}" in
  ""|--check|--test) ;;
  *) die "Use no arguments to install, --check to verify ARM64, or --test to build and test." ;;
esac
tmp="$(mktemp -d "${TMPDIR:-/tmp}/voicedirect.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
target=aarch64-apple-darwin
cat > "$tmp/probe.rs" <<'RUST'
fn main() {
    assert!(cfg!(all(target_os = "macos", target_arch = "aarch64")));
}
RUST
# Probe the output we need. The compiler itself may run under Rosetta.
verify_arm64() {
  # Apple's lipo treats every argument after -verify_arch as an architecture.
  lipo "$1" -verify_arch arm64 || die "Could not verify ARM64 output for $1. See the lipo error above."
}
choose_pair() {
  local compiler="$1" builder="$2" host
  [[ -n "$compiler" && -n "$builder" && -x "$compiler" && -x "$builder" ]] || return 1
  printf 'Checking %s and %s\n' "$compiler" "$builder"
  host="$("$compiler" --print host-tuple 2>/dev/null || true)"
  printf 'Compiler host = %s, required output = %s\n' "${host:-unknown}" "$target"
  "$builder" --version || return 1
  rm -f "$tmp/probe"
  "$compiler" --edition 2021 --target "$target" "$tmp/probe.rs" -o "$tmp/probe" || return 1
  verify_arm64 "$tmp/probe"
  "$tmp/probe" || die "The ARM64 test compiled, but macOS could not run it."
  export RUSTC="$compiler"
  cargo_bin="$builder"
  export PATH="${compiler%/*}:${builder%/*}:$PATH"
  echo "ARM64 build and execution check passed."
}
select_tools() {
  if choose_pair "$user_rustc" "$user_cargo"; then return 0; fi
  local dir
  for dir in "$HOME/.cargo/bin" /opt/homebrew/bin /opt/homebrew/opt/rust/bin /usr/local/bin; do
    if [[ "$dir/rustc" == "$user_rustc" && "$dir/cargo" == "$user_cargo" ]]; then continue; fi
    if choose_pair "$dir/rustc" "$dir/cargo"; then return 0; fi
  done
  local manager="${user_rustup:-$(type -P rustup || true)}" native
  if [[ -n "$manager" ]]; then
    native="$("$manager" which --toolchain "stable-$target" rustc 2>/dev/null || true)"
    if [[ -n "$native" ]] && choose_pair "$native" "${native%/*}/cargo"; then return 0; fi
    echo "If the ARM64 standard library is missing, install a separate native toolchain with:" >&2
    echo "rustup toolchain install stable-aarch64-apple-darwin --profile minimal" >&2
  else
    if [[ -z "$user_rustc" || -z "$user_cargo" ]]; then
      echo "Ensure rustc and cargo are both on your PATH." >&2
    fi
  fi
  return 1
}
select_tools || die "Could not build and run an ARM64 program. Check the compiler output above. Nothing installed."
if [[ "${1:-}" == --check ]]; then exit 0; fi
[[ ! -L "$base" && ! -L "$plist" && ! -L "$redirector" ]] || die "Unexpected symlink at an install location."
if [[ -e "$base" || -e "$plist" ]] || is_loaded; then
  [[ -f "$base/.voice-direct" ]] || die "The installation path is in use by another file. Nothing changed."
fi
echo "Building and running local tests. The first build downloads Rust dependencies."
export CARGO_TARGET_DIR="$PWD/target"
"$cargo_bin" test --release --target "$target"
"$cargo_bin" build --release --locked --target "$target"
bin="$CARGO_TARGET_DIR/aarch64-apple-darwin/release/voice-direct"
verify_arm64 "$bin"
codesign --verify --strict "$bin"
if [[ "${1:-}" == --test ]]; then echo "Build and tests completed. Nothing installed."; exit 0; fi
[[ $# == 0 ]] || die "Use no arguments to install or --test to check the build."

# PyPI distributes the signed extension in a ZIP-format wheel. No Python is executed.
url='https://files.pythonhosted.org/packages/7f/57/fecefcff11ea01f31b4cfcae3a2b7862d8a6cbf9a93b8f91bc6bbea535bc/mitmproxy_macos-0.12.16-py3-none-any.whl'
sha='aeec3a4e5d0d1bc5c98b296dc2cccd69703188e5946250d4f67f1e6b149823e0'
echo "Fetching and verifying Mitmproxy Redirector 0.12.16."
curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 2 "$url" -o "$tmp/extension.zip"
[[ "$(shasum -a 256 "$tmp/extension.zip" | awk '{print $1}')" == "$sha" ]] || die 'Extension checksum mismatch.'
mkdir "$tmp/pkg"
ditto -x -k "$tmp/extension.zip" "$tmp/pkg"
# Some releases nest the signed app in an archive to preserve bundle structure.
while IFS= read -r -d '' file; do
  case "$file" in
    *.zip|*.whl|*.app.zip) ditto -x -k "$file" "$tmp/pkg" ;;
    *.tar|*.gz|*.tgz|*.tar.xz|*.tar.bz2) tar -xf "$file" -C "$tmp/pkg" ;;
  esac
done < <(find "$tmp/pkg" -type f ! -path '*.app/*' -print0)
bundle="$(find "$tmp/pkg" -type d -name 'Mitmproxy Redirector.app' -print -quit)"
if [[ -z "$bundle" ]]; then
  exe="$(find "$tmp/pkg" -type f -path '*/Contents/MacOS/Mitmproxy Redirector' -print -quit)"
  if [[ -n "$exe" ]]; then
    bundle="$tmp/Mitmproxy Redirector.app"
    ditto "${exe%/Contents/MacOS/*}" "$bundle"
  fi
fi
[[ -n "$bundle" ]] || die "Signed Mitmproxy Redirector.app not found in package."
verify_bundle() {
  [[ -x "$1/Contents/MacOS/Mitmproxy Redirector" ]] || die "Missing redirector executable."
  codesign --verify --deep --strict "$1"
  spctl --assess --type execute "$1" || die "Gatekeeper did not accept the redirector."
}
verify_bundle "$bundle"
if [[ ! -e "$redirector" ]]; then
  echo "Installing the verified app in /Applications. Finder may ask for approval."
  /usr/bin/osascript - "$bundle" <<'APPLESCRIPT'
on run args
  set sourceApp to POSIX file (item 1 of args) as alias
  tell application "Finder" to duplicate sourceApp to (POSIX file "/Applications" as alias) without replacing
end run
APPLESCRIPT
fi
verify_bundle "$redirector"
# Check the app and extension contents against the verified package, never replace a shared app.
diff -qr -x .DS_Store "$bundle" "$redirector" >/dev/null ||
  die "An existing redirector differs from the pinned version. It has been left untouched."

mkdir -p "$base" "$HOME/Library/LaunchAgents"
chmod 700 "$base"
touch "$base/.voice-direct"
install -m 700 "$bin" "$base/agent.next"
config="$tmp/agent.plist"
plutil -create xml1 "$config"
plutil -insert Label -string "$label" "$config"
# Build the final array directly. Replacing an array item can insert before it.
plutil -insert ProgramArguments -array "$config"
plutil -insert ProgramArguments.0 -string "$agent" "$config"
plutil -insert ProgramArguments.1 -string "--agent" "$config"
[[ "$(plutil -extract ProgramArguments raw -o - "$config")" == 2 &&
   "$(plutil -extract ProgramArguments.0 raw -o - "$config")" == "$agent" &&
   "$(plutil -extract ProgramArguments.1 raw -o - "$config")" == "--agent" ]] ||
  die "Unexpected agent arguments. Login settings left unchanged."
plutil -insert WorkingDirectory -string "$base" "$config"
plutil -insert RunAtLoad -bool YES "$config"
plutil -insert KeepAlive -json '{"SuccessfulExit":false}' "$config"
plutil -insert ThrottleInterval -integer 20 "$config"
plutil -insert LimitLoadToSessionType -string Aqua "$config"
plutil -lint "$config"
stop_agent
mv -f "$base/agent.next" "$agent"
install -m 600 "$config" "$plist"
rm -f "$base/status"
launchctl bootstrap "$domain" "$plist" || die "Login agent failed to load. Check System Settings or run Uninstall.command."
for ((i=0; i<40; i++)); do
  [[ -s "$base/status" ]] && break
  sleep 0.25
done
is_loaded && [[ -s "$base/status" ]] || die "No startup confirmation. Run Status.command or Uninstall.command."
echo "Login agent started. Open Discord and approve Mitmproxy Redirector when prompted."
echo "No certificate installation is needed. You can now close Terminal."
bash ./Status.command
