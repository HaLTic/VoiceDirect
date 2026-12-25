# Shared by the three user-invoked command files.
set -euo pipefail
umask 077
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:$HOME/.cargo/bin:/usr/local/bin"
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && "$EUID" != 0 ]] ||
  die "Use a native Apple Silicon macOS login session, without sudo or Rosetta."
label=local.voicedirect.agent
domain="gui/$EUID"
base="$HOME/Library/Application Support/VoiceDirect"
plist="$HOME/Library/LaunchAgents/$label.plist"
redirector="/Applications/Mitmproxy Redirector.app"
agent="$base/voice-direct"
service="$domain/$label"
is_loaded() { launchctl print "$service" >/dev/null 2>&1; }
stop_agent() {
  if is_loaded; then
    launchctl bootout "$service" || die "Could not stop the agent. No files removed."
    for ((n=0; n<50; n++)); do
      if ! is_loaded; then return 0; fi
      sleep 0.1
    done
    die "Agent still stopping. Try again in a moment."
  fi
}
