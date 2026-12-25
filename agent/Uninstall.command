#!/bin/bash
cd "$(dirname "$0")" || exit 1
source ./common.sh || exit 1
if [[ ! -f "$base/.voice-direct" || -L "$base" || -L "$plist" ]]; then
  echo "No recognized Voice Direct installation. No files changed."
  exit 0
fi
stop_agent
rm -f "$plist" "$agent" "$base/agent.next" "$base/status" "$base/status.tmp" "$base/.voice-direct"
rmdir "$base" 2>/dev/null || true
echo "Voice Direct removed. Quit and reopen Discord to reconnect."
echo "Mitmproxy Redirector is shared. If unused elsewhere, disable the extension and move its app to Trash in Finder."
