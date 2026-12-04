#!/bin/bash
# trigger.sh を定期的に走らせる設定を入れる。
# macOS: ログイン中のユーザーのLaunchAgent（launchd）として登録する。
# Linux: crontabに足す1行を表示するだけ（自動では書き込まない）。
#
# このフォルダ（git cloneした場所）の trigger.sh をそのまま呼ぶ。
# 更新は git pull だけでよい。フォルダを動かしたら、もう一度 install.sh を走らせる。
# macOSでは ~/Documents や ~/Desktop の下に置かない（launchdからの読み取りが止められる）。

set -eu

DIR="$(cd "$(dirname "$0")" && pwd)"
LABEL="com.fernweh.trigger"
# 何秒ごとにチェックするか。起動するかどうかは trigger.sh が毎回判定する
INTERVAL="${FERNWEH_INTERVAL_SEC:-900}"
TOKEN_FILE="${FERNWEH_TOKEN_FILE:-$HOME/.config/fernweh-trigger/token}"

chmod +x "$DIR/trigger.sh"

# トークンの置き場所だけ先に用意する（中身は自分で入れる）
mkdir -p "$(dirname "$TOKEN_FILE")"
chmod 700 "$(dirname "$TOKEN_FILE")"
# 空のファイルを先に600で作っておく。あとから中身を入れても、他人に読める瞬間ができない
if [ ! -e "$TOKEN_FILE" ]; then
  ( umask 077; : > "$TOKEN_FILE" )
fi
if [ ! -s "$TOKEN_FILE" ]; then
  echo "NOTE: no token yet. Put a fine-grained PAT (Actions: Read and write) in:"
  echo "        $TOKEN_FILE"
  echo "      then: chmod 600 \"$TOKEN_FILE\""
  echo "      Until then every check logs an error and does nothing."
else
  chmod 600 "$TOKEN_FILE"
fi

if [ "$(uname -s)" != "Darwin" ]; then
  MIN=$((INTERVAL / 60))
  [ "$MIN" -ge 1 ] || MIN=1
  echo "Linux: add this line with 'crontab -e':"
  echo "  */$MIN * * * * FERNWEH_LOG_FILE=\$HOME/.local/state/fernweh-trigger.log /bin/bash \"$DIR/trigger.sh\" >/dev/null 2>&1"
  exit 0
fi

PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$DIR/trigger.sh</string>
  </array>
  <key>StartInterval</key>
  <integer>$INTERVAL</integer>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>/dev/null</string>
  <key>StandardErrorPath</key>
  <string>$HOME/Library/Logs/fernweh-trigger.err.log</string>
</dict>
</plist>
EOF

DOMAIN="gui/$(id -u)"
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "Installed: $PLIST"
echo "Checks every $INTERVAL seconds, starting now."
echo "Log:    $HOME/Library/Logs/fernweh-trigger.log"
echo "Status: $DIR/trigger.sh --status"
