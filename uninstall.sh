#!/bin/bash
# install.sh が入れた定期起動（macOSのLaunchAgent）を外す。
# トークンとログは消さない。

set -eu

LABEL="com.fernweh.trigger"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Linux: remove the trigger.sh line with 'crontab -e'."
  exit 0
fi

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST"

echo "Removed: $PLIST"
echo "Left in place: the token (~/.config/fernweh-trigger/token) and the logs (~/Library/Logs/fernweh-trigger*.log)"
