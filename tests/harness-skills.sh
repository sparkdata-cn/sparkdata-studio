#!/bin/sh
# 合成市场缓存 + 模型替身；断开外部市场连接，断言由 Shell/jq 完成。
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d); pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -r "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/data"
printf synthetic-harness >"$tmp/key"
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key" LLM_API_KEY_FILE="$tmp/no-model"
printf '{}' >"$tmp/case"
"$binary" agent-skill-check "$tmp/case" | jq -e 'length==5 and all(.[];.enabled) and any(.[];.id=="sparkdata-market-data")' >/dev/null
jq -n '{action:"catalog",query:"公司"}' >"$tmp/case"
"$binary" agent-skill-check "$tmp/case" | jq -e '.catalog_count==197 and (.items|length)>0' >/dev/null
jq -n '{action:"parameters",operation:"CompanyBasicInfo",parameters:{stockObject:["合成公司甲"]}}' >"$tmp/case"
"$binary" agent-skill-check "$tmp/case" | jq -e '.pageSize==20 and .pageNo==1' >/dev/null
for patch in '.operation="shell"' '.parameters.url="https://example.com"' '.parameters.pageSize=100' '.parameters.pageNo=11' '.parameters.stockObject=[range(0;6)|"x"]' '.parameters.stockObject="合成公司甲"'; do
 jq "$patch" "$tmp/case" >"$tmp/bad"
 if "$binary" agent-skill-check "$tmp/bad" >/dev/null 2>&1;then exit 1;fi
done
# 真实主程序走持久缓存，未命中时只会连接无服务的 loopback，不会请求线上。
seed(){ "$binary" data-cache-fixture "$tmp/seed" >/dev/null; }
for pair in 'XSHG:600519|合成公司甲|equity' 'XSHE:000001|合成公司乙|equity' 'XSHG:510300|合成ETF|etf';do
 symbol=${pair%%|*}; tail=${pair#*|}; name=${tail%%|*}; asset=${tail#*|}
 jq -n --arg s "$symbol" --arg n "$name" --arg a "$asset" '{path:("/v1/instruments/"+$s),response:{data:{instrument_id:$s,name:$n,asset_class:$a,exchange:($s|split(":")[0])},meta:{request_id:"synthetic-identity"}}}' >"$tmp/seed";seed
done
jq -n '{path:"/v1/data/operations/CompanyBasicInfo",body:{parameters:{stockObject:["合成公司甲"],pageNo:1,pageSize:5}},response:{data:{payload:{raw:{data:{data:{rows:[{stockcode:"600519",stockname:"合成公司甲"}]}}}}},meta:{request_id:"synthetic-lookup"}}}' >"$tmp/seed";seed
jq '.body.parameters.pageSize=20' "$tmp/seed" >"$tmp/seed-large";cp "$tmp/seed-large" "$tmp/seed";seed
printf '%s' '{"items":[{"symbol":"XSHG:600519","name":"合成公司甲"},{"symbol":"XSHE:000001","name":"合成公司乙"},{"symbol":"XSHG:510300","name":"合成ETF"},{"symbol":"XSHE:000002","name":"合成失败公司"}]}' >"$tmp/data/watchlist.json"
begin=$(jq -rn 'now+28800-604800|strftime("%Y-%m-%d")');finish_date=$(jq -rn 'now+28800|strftime("%Y-%m-%d")');now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
for name in 合成公司甲 合成公司乙; do
 jq -n --arg name "$name" --arg begin "$begin" --arg finish_date "$finish_date" --arg now "$now" '{path:"/v1/content/items/query",body:{operation:"NewsInfoList",parameters:{keyWord:$name,beginDate:$begin,endDate:$finish_date,pageNo:1,pageSize:16}},response:{data:[{id:"same-news",title:"合成公司甲与合成公司乙公告合并",summary:"合成公开摘要",published_at:$now,publisher:"合成来源",body_status:"restricted",body:"RESTRICTED_BODY_NEVER_EXPOSE",rights_scope:"summary_only"},{id:"unrelated",title:"无关消息",summary:"无关公司",published_at:$now}],meta:{request_id:"synthetic-news"}}}' >"$tmp/seed";seed
done
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
case "$1" in --version) echo 'codex synthetic';exit 0;;login)exit 0;;esac
input=$(cat)
# 用户明确的本轮消息决定路径；不把技能文本当作用户命令。
case "$input" in
 *合成目录取数*)
 dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd); n=0
 if [ -f "$dir/count" ];then n=$(cat "$dir/count");fi
 n=$((n+1));printf '%s' "$n" >"$dir/count"
 case "$n" in
  1) body='{"action":"tool","tool":"sparkdata_catalog","arguments":{"query":"公司"}}';;
  2) body='{"action":"tool","tool":"sparkdata_describe","arguments":{"operation":"CompanyBasicInfo"}}';;
  3) body='{"action":"tool","tool":"sparkdata_query","arguments":{"operation":"CompanyBasicInfo","parameters":{"stockObject":["合成公司甲"]}}}';;
  *) body='{"action":"answer","text":"已查到合成公司资料。","evidence_ids":["e3"]}';;
 esac;;
 *合成技能查询*) body='{"action":"tool","tool":"sparkdata_query","arguments":{"operation":"CompanyBasicInfo","parameters":{"stockObject":["合成公司甲"]}}}' ;;
 *tool_result_untrusted_data*) body='{"action":"tool","tool":"watch_propose","arguments":{"symbol":"XSHG:600519","kind":"price_below","threshold":"18","reference_price":null}}' ;;
 *) body='{"action":"tool","tool":"stock_lookup","arguments":{"query":"合成公司甲"}}' ;;
esac
jq -nc --arg text "$body" '{type:"item.completed",item:{type:"agent_message",text:$text}},{type:"turn.completed",usage:{input_tokens:10,output_tokens:10}}'
MOCK
chmod 700 "$tmp/bin/codex"; export PATH="$tmp/bin:$PATH"
base=http://127.0.0.1:18830
"$binary" serve --bind 127.0.0.1:18830 >"$tmp/server.log" 2>&1 & pid=$!
n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent" >"$tmp/state" 2>/dev/null;do n=$((n+1));test "$n" -lt 100;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
wait_turn(){ n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent?details=true" >"$tmp/state" && jq -e --arg id "$1" '.items[]|select(.id==$id)|.status=="complete" or .status=="failed"' "$tmp/state" >/dev/null;do n=$((n+1));test "$n" -lt 250;sleep .1;done; }
# 兼容提醒入口也进入相同持久队列与 harness，不再用另一份猜代码提示词。
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"query":"合成公司甲跌到18元提醒我"}' "$base/api/v1/watch/parse" >"$tmp/out"
id=$(jq -r .id "$tmp/out");wait_turn "$id"
jq -e --arg id "$id" '.items[]|select(.id==$id)|.status=="complete" and .pending_status=="pending" and any(.trace[];.kind=="skills" and (.items|length)==5) and any(.trace[];.tool=="stock_lookup" and .status=="complete") and any(.trace[];.tool=="watch_propose" and .status=="complete")' "$tmp/state" >/dev/null
code=$(jq -r --arg id "$id" '.items[]|select(.id==$id)|.trace[]|select(.tool=="watch_propose")|.result.confirmation_code' "$tmp/state")
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules')" = 0
jq -n --arg text "确认 $code" '{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",text:$text}' >"$tmp/message"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/message" "$base/api/v1/agent/messages" >/dev/null
wait_turn aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules')" = 1
jq -e --arg id "$id" '.items[]|select(.id==$id)|.pending_status=="confirmed"' "$tmp/state" >/dev/null
# 缺 describe 不能直接查询；工具失败保留轨迹且循环终止。
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"id":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","text":"合成技能查询"}' "$base/api/v1/agent/messages" >/dev/null
wait_turn bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
jq -e '.items[]|select(.id=="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")|.status=="failed" and any(.trace[];.tool=="sparkdata_query" and .result.error.code=="describe_required")' "$tmp/state" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/watch/news" >"$tmp/news"
jq -e '(.items|length)==1 and (.items[0].companies|length)==2 and .items[0].body==null and .items[0].rights_scope=="summary_only" and .items[0].provider_request_id=="synthetic-news" and any(.companies[];.status=="unavailable") and any(.companies[];.status=="not_company") and .scope.total==4' "$tmp/news" >/dev/null
if grep -q RESTRICTED_BODY_NEVER_EXPOSE "$tmp/news";then exit 1;fi
curl --noproxy '*' -fsS "$base/api/v1/watch/news" | jq -e 'all(.companies[]|select(.status=="available");.local_data.cache_hit)' >/dev/null
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"id":"cccccccccccccccccccccccccccccccc","text":"合成目录取数"}' "$base/api/v1/agent/messages" >/dev/null
wait_turn cccccccccccccccccccccccccccccccc
jq -e '.items[]|select(.id=="cccccccccccccccccccccccccccccccc")|.status=="complete" and any(.trace[];.tool=="sparkdata_describe" and .status=="complete") and any(.trace[];.tool=="sparkdata_query" and .status=="complete" and .result.items[0].stockcode=="600519")' "$tmp/state" >/dev/null
printf '%s\n' 'PASS: default skills, bounded market contracts, shared reminder harness, resolved company identity, confirmed action, describe prerequisite, company-news deduplication, rights and partial failure.'
