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

json_extract_jxa() {
  local path="$1"

  # Reads JSON from stdin and prints the value at dot-path (e.g. AuthenticationResult.IdToken)
  # Uses macOS built-in osascript (JavaScript for Automation) to avoid extra installs.
  osascript -l JavaScript - "$path" <<'JXA'
ObjC.import('Foundation');

function readStdin() {
  var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
  return ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding));
}

var path = ($.argv[0] || '').split('.').filter(function (s) { return s.length > 0; });
var text = readStdin();
var obj = JSON.parse(text);
var cur = obj;

for (var i = 0; i < path.length; i++) {
  if (cur === null || cur === undefined) break;
  cur = cur[path[i]];
}

if (cur === null || cur === undefined) {
  $.exit(2);
}

console.log(cur);
JXA
}

get_cognito_id_token() {
  local client_id="$1"
  local username="$2"
  local password="$3"

  local cognito_url="https://cognito-idp.ap-northeast-1.amazonaws.com"

  local tmp_body
  tmp_body="$(mktemp)"

  # NOTE: AuthFlow=USER_PASSWORD_AUTH must be enabled on the App Client.
  local payload
  payload="$(printf '{"AuthFlow":"USER_PASSWORD_AUTH","ClientId":"%s","AuthParameters":{"USERNAME":"%s","PASSWORD":"%s"}}' \
    "$client_id" "$username" "$password")"

  local curl_exit=0
  local http_code
  http_code="$(curl -sS -o "$tmp_body" \
    -H 'Content-Type: application/x-amz-json-1.1' \
    -H 'X-Amz-Target: AWSCognitoIdentityProviderService.InitiateAuth' \
    -X POST \
    -d "$payload" \
    -w "%{http_code}" \
    "$cognito_url" \
    || curl_exit=$?; print -r -- "${http_code:-}" )"

  if [[ "$curl_exit" -ne 0 ]]; then
    rm -f "$tmp_body"
    return 10
  fi

  if ! ([[ "$http_code" =~ '^[0-9]+$' ]] && [[ "$http_code" -ge 200 && "$http_code" -lt 300 ]]); then
    rm -f "$tmp_body"
    return 11
  fi

  local id_token=""
  if ! id_token="$(cat "$tmp_body" | json_extract_jxa 'AuthenticationResult.IdToken' 2>/dev/null)"; then
    rm -f "$tmp_body"
    return 12
  fi

  rm -f "$tmp_body"
  print -r -- "$id_token"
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

prompt_nonempty X_API_KEY "X-API-KEY: "

print -r -- "Cognito から ID Token を取得するための情報を入力してください"
prompt_nonempty COGNITO_CLIENT_ID "ClientId: "
prompt_nonempty COGNITO_USERNAME "USERNAME: "
prompt_nonempty COGNITO_PASSWORD "PASSWORD: "

log INFO "開始: interval=${INTERVAL_SECONDS}s url=$API_URL"

# ---- main loop ----

while true; do
  ts="$(date '+%Y%m%d_%H%M%S')"
  body_file="$OUT_DIR/${ts}.json"
  headers_file="$OUT_DIR/${ts}.headers"

  tmp_body="$(mktemp)"
  tmp_headers="$(mktemp)"

  # ID Token is fetched every cycle (as requested).
  id_token=""
  if ! id_token="$(get_cognito_id_token "$COGNITO_CLIENT_ID" "$COGNITO_USERNAME" "$COGNITO_PASSWORD")"; then
    log ERROR "ID Token 取得に失敗しました。次回まで ${INTERVAL_SECONDS}s 待機します。"
    rm -f "$tmp_body" "$tmp_headers"
    sleep "$INTERVAL_SECONDS"
    continue
  fi

  http_code=""
  curl_exit=0

  # -sS: silent but show errors, -D: dump headers
  # Authorization header format follows user example: raw token (no 'Bearer ' prefix).
  http_code="$(curl -sS -D "$tmp_headers" -o "$tmp_body" \
    -H "X-API-KEY: $X_API_KEY" \
    -H "Authorization: $id_token" \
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
