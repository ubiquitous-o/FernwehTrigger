#!/bin/bash
# fernweh-trigger: GitHubのschedule(cron)が動いていないときだけ、外から動画取得を起動する。
#
# GitHub Actionsのscheduleは2026-08-27から実行がほとんど作られなくなった
# （https://github.com/orgs/community/discussions/207346）。workflow_dispatch（手動実行）は
# 確実に動くので、常時ついている機械からこのスクリプトを定期的に走らせて代わりに叩く。
#
# cronは止めずに残してある。対象ワークフローの直近の実行（scheduleでも手動でも）が
# STALE_MIN分以内にあれば何もしない。cronが復活すれば、このスクリプトは自然に
# 「見るだけ」になる。
#
# 使い方:
#   trigger.sh            1回チェックして、古ければ起動する（launchd/cronから呼ぶ）
#   trigger.sh --status   各リポジトリの直近24時間の実行回数を表示する（起動はしない）
#   trigger.sh --dry-run  チェックだけして、起動するはずの場面を表示する（起動はしない）
#
# macOS標準のbash 3.2とcurlだけで動く（jq・gh・pythonは使わない）。

set -u
set -f # 設定値（$REPOSなど）をファイル名のパターンとして展開させない

# --- 設定（環境変数で上書きできる） ---
# 対象リポジトリ（空白区切り）
REPOS="${FERNWEH_REPOS:-ubiquitous-o/FernwehFrame ubiquitous-o/Fernweh}"
WORKFLOW="${FERNWEH_WORKFLOW:-fetch-videos.yml}"
REF="${FERNWEH_REF:-main}"
# 直近の実行からこの分数を過ぎていたら起動する。cronの間隔（120分）より長くして、
# cronが生きているときは先に動く余地を残す（120 + 遅れの許容30）
STALE_MIN="${FERNWEH_STALE_MIN:-150}"
# GitHubのトークン（fine-grained PAT、対象リポジトリの Actions: Read and write）。
# ファイルの1行目を読む。環境変数 GITHUB_TOKEN があればそちらを使う
TOKEN_FILE="${FERNWEH_TOKEN_FILE:-$HOME/.config/fernweh-trigger/token}"
LOG_FILE="${FERNWEH_LOG_FILE:-$HOME/Library/Logs/fernweh-trigger.log}"
# ログはこの行数を超えたら後ろ半分だけ残す
LOG_MAX_LINES=4000

API="https://api.github.com"

MODE="run"
case "${1:-}" in
  "") ;;
  --status) MODE="status" ;;
  --dry-run) MODE="dry-run" ;;
  *) echo "usage: $0 [--status|--dry-run]" >&2; exit 2 ;;
esac

log() {
  local line
  line="$(date '+%Y-%m-%d %H:%M:%S') $*"
  echo "$line"
  if [ "$MODE" != "status" ]; then
    mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null
    echo "$line" >> "$LOG_FILE" 2>/dev/null
  fi
}

trim_log() {
  [ -f "$LOG_FILE" ] || return 0
  local n
  n="$(wc -l < "$LOG_FILE" | tr -d ' ')"
  if [ "$n" -gt "$LOG_MAX_LINES" ]; then
    tail -n $((LOG_MAX_LINES / 2)) "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
  fi
}

# N分前のUTC時刻（ISO 8601）。BSD date（macOS）とGNU date（Linux）の両対応
minutes_ago() {
  if date -u -v-1M +%s >/dev/null 2>&1; then
    date -u -v-"$1"M +%Y-%m-%dT%H:%M:%SZ
  else
    date -u -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%SZ
  fi
}

# --- 設定の検査 ---
# 設定値はURLとJSONにそのまま埋め込む。使える文字を絞って、書き間違いや細工された値が
# 別の要求（別のパス、余計なクエリ、JSONの別の項目）にならないようにする
bad_config() {
  log "ERROR bad $1: '$2'"
  exit 2
}
case "$REF" in
  ""|*[!A-Za-z0-9._/-]*|*..*) bad_config FERNWEH_REF "$REF" ;;
esac
case "$WORKFLOW" in
  ""|*[!A-Za-z0-9._-]*|*..*) bad_config FERNWEH_WORKFLOW "$WORKFLOW" ;;
esac
case "$STALE_MIN" in
  ""|*[!0-9]*) bad_config FERNWEH_STALE_MIN "$STALE_MIN" ;;
esac
[ -n "$REPOS" ] || bad_config FERNWEH_REPOS "$REPOS"
for repo in $REPOS; do
  case "$repo" in
    *[!A-Za-z0-9._/-]*|*..*|*/*/*|/*|*/) bad_config FERNWEH_REPOS "$repo" ;;
    */*) ;; # owner/name の形だけ通す
    *) bad_config FERNWEH_REPOS "$repo" ;;
  esac
done

# --- トークン ---
TOKEN="${GITHUB_TOKEN:-}"
if [ -z "$TOKEN" ] && [ -r "$TOKEN_FILE" ]; then
  TOKEN="$(head -n 1 "$TOKEN_FILE" | tr -d '[:space:]')"
fi
# トークンはcurlの設定行に埋め込む。引用符や改行が混ざると別の設定として読まれるので、
# GitHubのトークンに使われる文字（英数字と _ ）以外があれば止める。中身は表示しない
case "$TOKEN" in
  *[!A-Za-z0-9_]*)
    log "ERROR token has unexpected characters (check $TOKEN_FILE or GITHUB_TOKEN)"
    exit 1
    ;;
esac
# 読むだけなら公開リポジトリはトークンなしでも通る。起動（POST）には必須
if [ -z "$TOKEN" ] && [ "$MODE" = "run" ]; then
  log "ERROR no token: put a fine-grained PAT in $TOKEN_FILE (chmod 600)"
  exit 1
fi

# api METHOD URL [JSON] → 本文は$BODY、HTTPコードは$CODE（通信失敗は000）
# トークンはcurlの引数に載せない（psで見える）ので、設定として標準入力から渡す
BODY=""
CODE=""
api() {
  local method="$1" url="$2" data="${3:-}"
  local tmp
  tmp="$(mktemp)"
  local args=(-sS --max-time 30 -X "$method" -o "$tmp" -w '%{http_code}'
    -H 'Accept: application/vnd.github+json'
    -H 'X-GitHub-Api-Version: 2022-11-28'
    -H 'User-Agent: fernweh-trigger')
  if [ -n "$data" ]; then
    args+=(-d "$data")
  fi
  if [ -n "$TOKEN" ]; then
    CODE="$(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN" | curl -K - "${args[@]}" "$url" 2>/dev/null)"
  else
    CODE="$(curl "${args[@]}" "$url" 2>/dev/null)"
  fi
  [ -n "$CODE" ] || CODE="000"
  BODY="$(cat "$tmp" 2>/dev/null)"
  rm -f "$tmp"
}

# count_runs REPO 分数 [追加クエリ] → 直近その分数のあいだに作られた実行の数を$COUNTに入れる。
# 失敗したら1を返す（$CODEにHTTPコード）
COUNT=""
count_runs() {
  local repo="$1" minutes="$2" extra="${3:-}"
  local since
  since="$(minutes_ago "$minutes")"
  # created=>時刻 の「>」は%3E
  api GET "$API/repos/$repo/actions/workflows/$WORKFLOW/runs?per_page=1&created=%3E$since$extra"
  [ "$CODE" = "200" ] || return 1
  COUNT="$(printf '%s' "$BODY" | sed -n 's/.*"total_count"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)"
  [ -n "$COUNT" ] || return 1
  return 0
}

explain_code() {
  case "$1" in
    000) echo "network error or timeout" ;;
    401) echo "token rejected (expired or wrong)" ;;
    403) echo "forbidden (token lacks Actions: Read and write, or rate limited)" ;;
    404) echo "not found (repo/workflow name, or token has no access to this repo)" ;;
    422) echo "unprocessable (workflow has no workflow_dispatch, or bad ref)" ;;
    *) echo "unexpected response" ;;
  esac
}

status_repo() {
  local repo="$1" all sched
  if ! count_runs "$repo" 1440; then
    echo "$repo: read failed: HTTP $CODE ($(explain_code "$CODE"))"
    return
  fi
  all="$COUNT"
  if ! count_runs "$repo" 1440 "&event=schedule"; then
    echo "$repo: read failed: HTTP $CODE ($(explain_code "$CODE"))"
    return
  fi
  sched="$COUNT"
  # 2時間ごとのcronが健康なら、24時間でおよそ12回
  echo "$repo: last 24h: $all runs, $sched by GitHub schedule (healthy cron = about 12)"
}

check_repo() {
  local repo="$1" sched
  if ! count_runs "$repo" "$STALE_MIN"; then
    # 読めないときは起動しない（状況が分からないまま叩かない）
    log "$repo: read failed: HTTP $CODE ($(explain_code "$CODE"))"
    return
  fi
  if [ "$COUNT" -gt 0 ]; then
    log "$repo: fresh (a run in the last ${STALE_MIN} min), skip"
    return
  fi
  # 起動する場面。cronが復活しているかの目安に、直近24時間のschedule実行の数も残す
  sched="?"
  if count_runs "$repo" 1440 "&event=schedule"; then
    sched="$COUNT"
  fi
  if [ "$MODE" = "dry-run" ]; then
    log "$repo: stale, would dispatch (schedule runs in last 24h: $sched) [dry-run]"
    return
  fi
  api POST "$API/repos/$repo/actions/workflows/$WORKFLOW/dispatches" "{\"ref\":\"$REF\"}"
  if [ "$CODE" = "204" ]; then
    log "$repo: stale, dispatched $WORKFLOW (schedule runs in last 24h: $sched)"
  else
    log "$repo: dispatch FAILED: HTTP $CODE ($(explain_code "$CODE"))"
  fi
}

for repo in $REPOS; do
  if [ "$MODE" = "status" ]; then
    status_repo "$repo"
  else
    check_repo "$repo"
  fi
done

if [ "$MODE" != "status" ]; then
  trim_log
fi
