#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -r "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin"
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
case "$1" in --version) printf 'codex synthetic\n';exit 0;; login) exit 0;; esac
cat >"$dir/input"
printf 'call\n' >>"$dir/calls"
if grep -q '合成重启' "$dir/input";then sleep 8;fi
if grep -q '合成误报' "$dir/input";then
 body='{"action":"answer","text":"已为您开启盯盘提醒，会发送通知。","evidence_ids":[]}'
elif grep -q '记住：' "$dir/input";then
 body='{"action":"tool","tool":"memory_store","arguments":{}}'
elif grep -q '合成非法工具' "$dir/input";then
 body='{"action":"tool","tool":"shell","arguments":{"command":"echo SHOULD_NOT_EXECUTE"}}'
elif grep -q '合成重复循环' "$dir/input";then
 body='{"action":"tool","tool":"system_time","arguments":{}}'
elif grep -q '合成读取时间' "$dir/input" && ! grep -q 'tool_result_untrusted_data' "$dir/input";then
 body='{"action":"tool","tool":"system_time","arguments":{}}'
else
 body='{"action":"answer","text":"合成回复：已核对当前时间。","evidence_ids":[]}'
fi
jq -nc --arg text "$body" '{type:"item.completed",item:{type:"agent_message",text:$text}},{type:"turn.completed",usage:{input_tokens:10,output_tokens:10}}'
MOCK
chmod 700 "$tmp/bin/codex"
export PATH="$tmp/bin:$PATH" APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
base=http://127.0.0.1:18829
start(){ "$binary" serve --bind 127.0.0.1:18829 >"$tmp/server.log" 2>&1 & pid=$!;n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent" >"$tmp/state" 2>/dev/null;do n=$((n+1));test "$n" -lt 100;sleep .1;done; }
post(){ curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/message" "$base/api/v1/agent/messages" >"$tmp/out"; }
wait_for(){ n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent" >"$tmp/state" && jq -e --arg id "$1" ".items[]|select(.id==\$id)|$2" "$tmp/state" >/dev/null;do n=$((n+1));if [ "$n" -gt 300 ];then cat "$tmp/state";exit 1;fi;sleep .1;done; }
start
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
id=11111111111111111111111111111111
jq -n --arg id "$id" '{id:$id,text:"合成读取时间"}' >"$tmp/message";post;post
wait_for "$id" '.status=="complete" and any(.trace[];.kind=="tool" and .tool=="system_time" and .status=="complete")'
test "$(wc -l <"$tmp/bin/calls"|tr -d ' ')" = 2
curl --noproxy '*' -fsS "$base/api/v1/agent?details=true" | jq -e 'any(.items[0].trace[];.tool=="system_time" and .result.time!=null)' >/dev/null
jq -e 'all(.items[0].trace[];if .kind=="tool" then (has("result")|not) else true end)' "$tmp/state" >/dev/null
jq '.text="不同内容"' "$tmp/message" >"$tmp/conflict"
test "$(curl --noproxy '*' -s -o "$tmp/out" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/conflict" "$base/api/v1/agent/messages")" = 409
# 凭据内容不进入模型、历史或记忆。
id=22222222222222222222222222222222
jq -n --arg id "$id" '{id:$id,text:"记住 sk-SYNTHETIC-KEY"}' >"$tmp/message";post
wait_for "$id" '.status=="complete" and .text=="[已拦截凭据内容]"'
test "$(wc -l <"$tmp/bin/calls"|tr -d ' ')" = 2
# 未开放工具明确失败，重复工具会停止，不进入终端。
id=33333333333333333333333333333333
jq -n --arg id "$id" '{id:$id,text:"合成非法工具"}' >"$tmp/message";post;wait_for "$id" '.status=="failed" and any(.trace[];.tool=="shell" and .status=="failed")'
id=44444444444444444444444444444444
jq -n --arg id "$id" '{id:$id,text:"合成重复循环"}' >"$tmp/message";post;wait_for "$id" '.status=="failed"'
# 真实本机记忆工具；此处的模型是替身，不联网。
id=55555555555555555555555555555555
jq -n --arg id "$id" '{id:$id,text:"记住：我偏好中线投资。"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("已记住"))'
jq -e '.memories[0].text=="我偏好中线投资。" and .memory.loaded' "$tmp/state" >/dev/null
# 删除记忆后不能从旧聊天继续向模型注入；同时验证页面删除接口。
memory_id=$(jq -r '.memories[0].id' "$tmp/state")
curl --noproxy '*' -fsS -X DELETE "$base/api/v1/agent/memories/$memory_id" | jq -e '.removed' >/dev/null
id=abababababababababababababababab
jq -n --arg id "$id" '{id:$id,text:"合成读取时间"}' >"$tmp/message";post;wait_for "$id" '.status=="complete"'
if grep -q '我偏好中线投资' "$tmp/bin/input";then exit 1;fi
# 确认是确定性事务，合成草稿不经过真实行情。
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO agent_pending VALUES('A1B2C3D4','local','synthetic','{\"id\":\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"symbol\":\"XSHG:600519\",\"name\":\"合成股票\",\"kind\":\"price_below\",\"threshold\":\"18\",\"reference_price\":null,\"enabled\":true,\"notify_webhook\":true}','pending','2099-01-01T00:00:00Z');"
for id in 66666666666666666666666666666666 77777777777777777777777777777777;do jq -n --arg id "$id" '{id:$id,text:"确认 A1B2C3D4"}' >"$tmp/message";post;wait_for "$id" '.status=="complete"';done
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules;')" = 1
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select scope from agent_rule_owners;')" = local
# 重启不自动重复可能已计费的模型调用。
id=88888888888888888888888888888888
jq -n --arg id "$id" '{id:$id,text:"合成重启"}' >"$tmp/message";post;wait_for "$id" '.status=="running"';sleep .5
kill -KILL "$pid";wait "$pid" 2>/dev/null||true;pid=;start
wait_for "$id" '.status=="interrupted"'
before=$(wc -l <"$tmp/bin/calls"|tr -d ' ');sleep 1
test "$before" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
printf '%s\n' 'PASS: durable queued agent turns, actual tool loop, duplicate messages, secret blocking, unknown/repeated tools, local memory, atomic confirmation and restart recovery.'
# 不接受错误决策类型、多余权限字段或截断输出。
for payload in '{"action":"answer","text":"合成答复","evidence_ids":[]}' '{"action":"tool","tool":"system_time","arguments":{}}';do
 jq -n --argjson p "$payload" '{choices:[{finish_reason:"stop",message:{content:($p|tojson)}}]}' >"$tmp/decision"
 "$binary" agent-decision "$tmp/decision" >/dev/null
done
for payload in '{"action":"execute","command":"echo bad"}' '{"action":"answer","text":"合成答复","grant_all":true}' '{"action":"tool","tool":"system_time","arguments":[]}';do
 jq -n --argjson p "$payload" '{choices:[{finish_reason:"stop",message:{content:($p|tojson)}}]}' >"$tmp/decision"
 if "$binary" agent-decision "$tmp/decision" >/dev/null 2>&1;then exit 1;fi
done
printf '%s\n' 'PASS: strict model decision schema.'

# 单独确认、无空格确认码都不调用模型；重复/过期/多草稿与用户隔离。
before_confirm=$(wc -l <"$tmp/bin/calls"|tr -d ' ')
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO agent_pending SELECT 'B1C2D3E4','local','plain',json_set(body,'$.id','bcbcbcbcbcbcbcbcbcbcbcbcbcbcbcbc'),'pending','2099-01-01T00:00:00Z' FROM agent_pending WHERE code='A1B2C3D4';"
for n in 101 102;do
 id=$(printf '%032x' "$n");jq -n --arg id "$id" '{id:$id,text:"确认"}' >"$tmp/message";post;wait_for "$id" '.status=="complete"'
done
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules')" = 2
sqlite3 "$tmp/data/runtime.sqlite3" "DELETE FROM watch_rules WHERE id='bcbcbcbcbcbcbcbcbcbcbcbcbcbcbcbc';"
id=$(printf '%032x' 103);jq -n --arg id "$id" '{id:$id,text:"确认"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("已删除"))'
for code in C1D2E3F4 D1E2F3A4;do
 sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO agent_pending SELECT '$code','local','$code',json_set(body,'$.id',lower('$code')||'aaaaaaaaaaaaaaaaaaaaaaaa'),'pending','2099-01-01T00:00:00Z' FROM agent_pending WHERE code='A1B2C3D4';"
done
id=$(printf '%032x' 104);jq -n --arg id "$id" '{id:$id,text:"确认"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("多条"))'
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules')" = 1
id=$(printf '%032x' 105);jq -n --arg id "$id" '{id:$id,text:"确认C1D2E3F4"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("已开启"))'
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE agent_pending SET status='superseded' WHERE scope='local' AND status='pending';INSERT INTO agent_pending SELECT 'E1F2A3B4','local','expired',body,'pending','2000-01-01T00:00:00Z' FROM agent_pending WHERE code='A1B2C3D4';INSERT INTO agent_pending SELECT 'F1A2B3C4','foreign','foreign',body,'pending','2099-01-01T00:00:00Z' FROM agent_pending WHERE code='A1B2C3D4';"
id=$(printf '%032x' 106);jq -n --arg id "$id" '{id:$id,text:"确认"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("过期"))'
test "$before_confirm" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
test "$(sqlite3 "$tmp/data/runtime.sqlite3" "select status from agent_pending where code='F1A2B3C4'")" = pending
id=$(printf '%032x' 107);jq -n --arg id "$id" '{id:$id,text:"合成误报"}' >"$tmp/message";post;wait_for "$id" '.status=="complete" and (.reply|contains("尚未开启")) and (.reply|contains("已为您开启")|not)'
printf '%s\n' 'PASS: plain confirmation executes once without a model; expired/ambiguous/foreign drafts and fabricated success are blocked.'

# 旧版本错误地交给模型的确认答复不能继续污染后续状态判断。
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO agent_inbox(id,scope,channel,text,status,reply,trace,created,updated) VALUES('legacy-confirmation','local','local','确认','complete','LEGACY_FALSE_SUCCESS_SENTINEL','[{\"kind\":\"model\"}]',strftime('%Y-%m-%dT%H:%M:%fZ','now'),strftime('%Y-%m-%dT%H:%M:%fZ','now'));"
id=$(printf '%032x' 108);jq -n --arg id "$id" '{id:$id,text:"合成确认记录核对"}' >"$tmp/message";post;wait_for "$id" '.status=="complete"'
if grep -q LEGACY_FALSE_SUCCESS_SENTINEL "$tmp/bin/input";then exit 1;fi
printf '%s\n' 'PASS: legacy model-only confirmation claims are excluded from future conversation evidence.'
