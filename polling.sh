#!/bin/zsh

set -eu
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DIR="$SCRIPT_DIR/data"
LOG_DIR="$SCRIPT_DIR/logs"
LOG_FILE="$LOG_DIR/polling.log"

mkdir -p "$OUT_DIR" "$LOG_DIR"

log() {
  local level="$1"
  shift
  local msg="$*"
  # ISO-8601
  print -r -- "$(date '+%Y-%m-%dT%H:%M:%S%z') [$level] $msg" | tee -a "$LOG_FILE" >&2
}

prompt_nonempty() {
  local __var_name="$1"
  local prompt="$2"

  local value=""
  while true; do
    # zsh: read into a named parameter with prompt
    read -r "value?$prompt" || return 1
    if [[ -n "$value" ]]; then
      typeset -g "${__var_name}=$value"
      return 0
    fi
    print -r -- "入力が空です。もう一度入力してください。" >&2
  done
}

parse_interval_seconds() {
  local input="$1"

  if [[ "$input" =~ '^[0-9]+$' ]]; then
    print -r -- "$input"
    return 0
  fi

  if [[ "$input" =~ '^([0-9]+)([smh])$' ]]; then
    local n="${match[1]}"
    local unit="${match[2]}"
    case "$unit" in
      s) print -r -- "$n";;
      m) print -r -- "$((n * 60))";;
      h) print -r -- "$((n * 3600))";;
      *) return 1;;
    esac
    return 0
  fi

  return 1
}

# ---- interactive inputs ----

print -r -- "定期APIコールを開始します（終了は Ctrl+C）"
print -r -- "※ API Key / ID Token はディスクに保存しません（メモリ上のみ）"

prompt_nonempty INTERVAL_INPUT "実行間隔を入力してください（例: 30, 10s, 5m, 1h）: "

INTERVAL_SECONDS=""
if ! INTERVAL_SECONDS="$(parse_interval_seconds "$INTERVAL_INPUT")"; then
  log ERROR "実行間隔の形式が不正です: '$INTERVAL_INPUT'（例: 30, 10s, 5m, 1h）"
  exit 2
fi
if [[ "$INTERVAL_SECONDS" -lt 1 ]]; then
  log ERROR "実行間隔は1秒以上にしてください: $INTERVAL_SECONDS"
  exit 2
fi

prompt_nonempty API_URL "API URL を入力してください: "

print -r -- "API Key と ID Token を入力してください（画面に表示されます）"
print -r -- "※ 画面に表示されたくない場合は、実行前に 'stty -echo' を使う運用にしてください。"

prompt_nonempty API_KEY "API Key: "
prompt_nonempty ID_TOKEN "ID Token: "

# Headers: adjust here if your API expects different header names.
API_KEY_HEADER_NAME="x-api-key"
AUTH_HEADER_VALUE="Bearer $ID_TOKEN"

log INFO "開始: interval=${INTERVAL_SECONDS}s url=$API_URL"

# ---- main loop ----

while true; do
  ts="$(date '+%Y%m%d_%H%M%S')"
  body_file="$OUT_DIR/${ts}.json"
  headers_file="$OUT_DIR/${ts}.headers"

  tmp_body="$(mktemp)"
  tmp_headers="$(mktemp)"

  http_code=""
  curl_exit=0

  # -sS: silent but show errors, -D: dump headers
  http_code="$(curl -sS -D "$tmp_headers" -o "$tmp_body" \
    -H "$API_KEY_HEADER_NAME: $API_KEY" \
    -H "Authorization: $AUTH_HEADER_VALUE" \
    -H "Accept: application/json" \
    -w "%{http_code}" \
    "$API_URL" \
    || curl_exit=$?; print -r -- "${http_code:-}" )"

  if [[ "$curl_exit" -ne 0 ]]; then
    log ERROR "curl が失敗しました (exit=$curl_exit). 次回まで ${INTERVAL_SECONDS}s 待機します。"
    rm -f "$tmp_body" "$tmp_headers"
    sleep "$INTERVAL_SECONDS"
    continue
  fi

  mv "$tmp_body" "$body_file"
  mv "$tmp_headers" "$headers_file"

  if [[ "$http_code" =~ '^[0-9]+$' ]] && [[ "$http_code" -ge 200 && "$http_code" -lt 300 ]]; then
    log INFO "取得成功: status=$http_code -> $body_file"
  else
    log WARN "取得は完了しましたがステータスが非2xx: status=$http_code -> $body_file"
  fi

  sleep "$INTERVAL_SECONDS"
done
