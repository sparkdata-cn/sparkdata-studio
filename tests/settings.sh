#!/bin/sh
# 合成密钥与CLI替身；不调用外部模型、不读取真实登录凭据。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
pid=
cleanup(){ if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/home"
cat >"$tmp/bin/codex" <<'CLI'
#!/bin/sh
case "$1" in
 --version) if [ -e "$HOME/slow-version" ]; then sleep 12; fi; printf '%s\n' 'codex-cli synthetic'; exit 0;;
 login) exit 0;;
 exec) ;;
 *) exit 99;;
esac
printf '%s\n' "$@" >"$HOME/cli-args"
cat >"$HOME/cli-input"
case " $* " in
 *test-login*) printf '%s\n' 'Authentication required. PRIVATE_SENTINEL' >&2; exit 0;;
 *test-error*) printf '%s\n' 'PRIVATE_ERROR_SENTINEL' >&2; exit 1;;
 *test-overflow*) head -c 1048580 /dev/zero | tr '\000' x; exit 0;;
esac
printf '%s\n' '{"type":"thread.started","thread_id":"synthetic"}' '{"type":"item.completed","item":{"type":"agent_message","text":"{\"ok\":true}"}}' '{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}'
CLI
chmod 700 "$tmp/bin/codex"
start(){ HOME="$tmp/home" CODEX_HOME="$tmp/home/.codex" PATH="$tmp/bin:$PATH" APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18803 >"$tmp/server.log" 2>&1 & pid=$!; attempt=0; until curl --noproxy '*' --silent http://127.0.0.1:18803/api/v1/status >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep .1; done; }
start
base=http://127.0.0.1:18803
request(){ curl --noproxy '*' --silent --show-error --max-time 15 -o "$tmp/out" -w '%{http_code}' "$@"; }
put(){ request -X PUT -H 'Content-Type: application/json' --data "$1" "$base/api/v1/settings"; }
test "$(request "$base/api/v1/settings")" = 200
jq -e '.model_provider=="api" and .model_key_configured==false and .market_key_configured==false and .theme=="dark" and .refresh_seconds==30 and (has("model_key")|not)' "$tmp/out" >/dev/null
test "$(put '{"model_key":"TEST_MODEL_SECRET","market_key":"TEST_MARKET_SECRET","theme":"light","refresh_seconds":60}')" = 200
jq -e '.model_key_configured and .market_key_configured and .theme=="light" and .refresh_seconds==60' "$tmp/out" >/dev/null
if grep -q 'TEST_.*_SECRET' "$tmp/out"; then exit 1; fi
# 验证存储权限、重启恢复和空白输入保留，而不是保存空密钥。
test "$(stat -f '%Lp' "$tmp/data/config/settings.json" 2>/dev/null || stat -c '%a' "$tmp/data/config/settings.json")" = 600
test "$(put '{"model_key":"  ","market_key":"","theme":"system"}')" = 200
jq -e '.model_key=="TEST_MODEL_SECRET" and .market_key=="TEST_MARKET_SECRET"' "$tmp/data/config/settings.json" >/dev/null
printf '%s' ' ' >"$tmp/no-model"
printf '%s' ' ' >"$tmp/no-market"
kill "$pid"; wait "$pid" 2>/dev/null || true; pid=; start
test "$(request "$base/api/v1/settings")" = 200
jq -e '.model_key_configured and .market_key_configured and .theme=="system" and .refresh_seconds==60' "$tmp/out" >/dev/null
for body in '{"model_provider":"shell"}' '{"theme":"blue"}' '{"refresh_seconds":1}' '{"refresh_seconds":-1}' '{"model_base":"https://exa\nmple.com/v1","clear_model_key":true}' '{"model_name":""}' '{"model_name":"--command"}' '{"model_key":"contains spaces"}' '{"model_base":"http://example.com/v1","clear_model_key":true}' '{"model_base":"https://user:password@example.com/v1","clear_model_key":true}' '{"model_base":"https://example.com/v1?key=secret","clear_model_key":true}' '{"model_base":"https://example.com/v1#secret","clear_model_key":true}' '{"model_base":"https://spark-data.cn/v1","clear_model_key":true}' '{"model_base":"https://test.spark-data.cn/v1","clear_model_key":true}' '{"clear_model_key":true,"model_key":"test"}' '{"clear_market_key":true,"market_key":"test"}' '{"unknown":"PRIVATE_SENTINEL"}' '{"model_key":123}' 'null'; do
 test "$(put "$body")" = 400
 if grep -q 'PRIVATE_SENTINEL\|password\|TEST_MODEL_SECRET' "$tmp/out"; then exit 1; fi
done
jq -e '.model_key=="TEST_MODEL_SECRET" and .model_base=="https://api.deepseek.com/v1"' "$tmp/data/config/settings.json" >/dev/null
test "$(put '{"model_base":"https://example.com/v1"}')" = 400
jq -e '.error.code=="key_required_for_new_endpoint"' "$tmp/out" >/dev/null
test "$(put '{"model_base":"http://127.0.0.1:18804/v1/","model_key":"NEW_SYNTHETIC_KEY"}')" = 200
jq -e '.model_base=="http://127.0.0.1:18804/v1"' "$tmp/out" >/dev/null
test "$(request -X PUT -H 'Origin: https://example.com' -H 'Content-Type: application/json' --data '{"theme":"dark"}' "$base/api/v1/settings")" = 403
test "$(request -H 'Sec-Fetch-Site: cross-site' "$base/api/v1/settings")" = 403
test "$(put '{"clear_model_key":true,"clear_market_key":true,"refresh_seconds":0}')" = 200
test "$(request -H 'Content-Type: application/json' --data '{"target":"model"}' "$base/api/v1/settings/test")" = 503
jq -e '.error.code=="model_key_missing"' "$tmp/out" >/dev/null
test "$(request -H 'Content-Type: application/json' --data '{"target":"unknown"}' "$base/api/v1/settings/test")" = 400
test "$(request "$base/api/v1/settings/detect")" = 200
jq -e 'any(.items[];.id=="codex" and .status=="logged_in" and .version=="codex-cli synthetic")' "$tmp/out" >/dev/null
: >"$tmp/home/slow-version"
test "$(request "$base/api/v1/settings/detect")" = 200
jq -e 'any(.items[];.id=="codex" and .status=="unavailable")' "$tmp/out" >/dev/null
rm "$tmp/home/slow-version"
# CLI只接收固定测试资料，参数禁止工具和外部能力，不使用命令字符串拼接。
test "$(put '{"model_provider":"codex"}')" = 200
test "$(request -H 'Content-Type: application/json' --data '{"target":"model"}' "$base/api/v1/settings/test")" = 200
jq -e '.ok==true' "$tmp/out" >/dev/null
for flag in --ignore-user-config --ephemeral --skip-git-repo-check read-only --json shell_tool apps plugins remote_plugin multi_agent hooks skill_search code_mode memories 'mcp_servers={}' 'approval_policy="never"'; do grep -Fxq -- "$flag" "$tmp/home/cli-args"; done
if grep -q 'TEST_MODEL_SECRET\|TEST_MARKET_SECRET' "$tmp/home/cli-input"; then exit 1; fi
test "$(put '{"codex_model":"test-login"}')" = 200
test "$(request -H 'Content-Type: application/json' --data '{"target":"model"}' "$base/api/v1/settings/test")" = 503
jq -e '.error.code=="cli_login_required"' "$tmp/out" >/dev/null
if grep -q PRIVATE_SENTINEL "$tmp/out"; then exit 1; fi
test "$(put '{"codex_model":"test-error"}')" = 200
test "$(request -H 'Content-Type: application/json' --data '{"target":"model"}' "$base/api/v1/settings/test")" = 503
if grep -q PRIVATE_ERROR_SENTINEL "$tmp/out"; then exit 1; fi
test "$(put '{"codex_model":"test-overflow"}')" = 200
test "$(request -H 'Content-Type: application/json' --data '{"target":"model"}' "$base/api/v1/settings/test")" = 503
jq -e '.error.code=="cli_output_failed"' "$tmp/out" >/dev/null
# 对两个CLI的实际输出封套做确定性校验。
printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"{\"ok\":true}"}}' '{"type":"turn.completed","usage":{}}' >"$tmp/codex.jsonl"
"$binary" model-cli-parse codex "$tmp/codex.jsonl" | jq -e '.choices[0].message.content|fromjson|.ok==true' >/dev/null
printf '%s' '{"type":"result","subtype":"success","is_error":false,"result":"{\"ok\":true}","usage":{},"session_id":"synthetic"}' >"$tmp/buddy.json"
"$binary" model-cli-parse workbuddy "$tmp/buddy.json" | jq -e '.choices[0].finish_reason=="stop" and .id=="synthetic"' >/dev/null
for body in '{"type":"turn.failed"}' '{"type":"error"}' '{"type":"turn.completed"}' '{invalid' ''; do
 printf '%s' "$body" >"$tmp/bad"
 if "$binary" model-cli-parse codex "$tmp/bad" >"$tmp/out" 2>&1; then exit 1; fi
done
for body in '{"is_error":true,"result":"{\"ok\":true}"}' '{"subtype":"error_max_turns","result":"{\"ok\":true}"}' '{"type":"result","is_error":false,"subtype":"success","result":"not-json"}' '{"type":"result","is_error":false,"subtype":"success","result":"[]"}' '{"result":"{\"ok\":true}"}' 'null'; do
 printf '%s' "$body" >"$tmp/bad"
 if "$binary" model-cli-parse workbuddy "$tmp/bad" >"$tmp/out" 2>&1; then exit 1; fi
done
printf '%s\n' 'PASS: settings persistence, secrets, URL boundaries, hot reload, CSRF, CLI isolation flags, bounded output and provider response validation.'
