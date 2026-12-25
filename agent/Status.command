#!/bin/bash
cd "$(dirname "$0")" || exit 1
source ./common.sh || exit 1
if ! is_loaded; then
  echo "Voice Direct is not loaded in your login session."
  exit 0
fi
launchctl print "$service" | awk '/^[[:space:]]*(state|pid|last exit code) = / {print}'
if [[ -r "$base/status" ]]; then
  read -r stamp message < "$base/status"
  echo "Last update on $(date -r "$stamp")"
  echo "$message"
fi
