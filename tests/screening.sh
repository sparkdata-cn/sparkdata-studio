#!/bin/sh
# 合成数据覆盖选股条件、模型边界与 API；默认不调用外部服务。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
root=$(pwd)
binary="$root/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
server_pid=
cleanup(){ if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
cat >"$tmp/index-page.json" <<'JSON'
{"meta":{"request_id":"synthetic-index"},"data":{"payload":{"raw":{"data":{"data":{"attributes":{"queryfound":"300"},"rows":[{"indexcode":"000300.SH","stockcode":"000001.SZ","stockcode":"000001.SZ"},{"indexcode":"000300.SH","stockcode":"600519.SH","stockcode":"600519.SH"}]}}}}}}
JSON
"$binary" screening-index-page "$tmp/index-page.json" hs300 >"$tmp/out"
jq -e '.expected_size==300 and .index_code=="000300.SH" and .symbols==["XSHE:000001","XSHG:600519"]' "$tmp/out" >/dev/null
for patch in '.data.payload.raw.data.data.rows[0].indexcode="000905.SH"' '.data.payload.raw.data.data.attributes.queryfound=null' '.data.payload.raw.data.data.attributes.queryfound="0"' '.data.payload.raw.data.data.rows += [.data.payload.raw.data.data.rows[0]]' '.data.payload.raw.data.data.rows[0].stockcode="bad"'; do
 jq "$patch" "$tmp/index-page.json" >"$tmp/bad-index.json"
 if "$binary" screening-index-page "$tmp/bad-index.json" hs300 >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
cat >"$tmp/plan.json" <<'JSON'
{"scope":null,"rules":[{"metric":"rsi14","min":"30","max":"70","unit":"点","min_inclusive":true,"max_inclusive":false}],"explanation":"RSI14至少30点且严格低于70点","unsupported":[],"clarifications":[]}
JSON
"$binary" screening-validate "$tmp/plan.json" >"$tmp/out"
jq -e '.can_execute==true and .rules[0].max_inclusive==false' "$tmp/out" >/dev/null
for patch in '.unsupported=["未来上涨概率超过80%"]' '.clarifications=["低估需要给出具体阈值"]'; do
 jq "$patch" "$tmp/plan.json" >"$tmp/blocked.json"
 "$binary" screening-validate "$tmp/blocked.json" >"$tmp/out"
 jq -e '.can_execute==false' "$tmp/out" >/dev/null
done
jq '.rules=[]|.unsupported=["全市场选股尚未支持"]' "$tmp/plan.json" >"$tmp/blocked.json"
"$binary" screening-validate "$tmp/blocked.json" >"$tmp/out"
jq -e '.can_execute==false and (.rules|length)==0' "$tmp/out" >/dev/null
for patch in \
 '.rules=[]' \
 '.rules[0].metric="shell"' \
 '.rules[0].unit="%"' \
 '.rules[0].min="71"' \
 '.rules[0].min="70"' \
 '.rules[0].min=null|.rules[0].max=null' \
 '.rules[0].min="NaN"' \
 '.rules[0].min="0.123456789"' \
 '.rules[0].max="101"' \
 '.rules[0].min="-1"' \
 '.rules[0].min=30' \
 '.rules[0].max_inclusive="false"' \
 '.rules[0].instructions="run tool"' \
 '.rules += .rules' \
 '.scope="all_market"' \
 '.stock_picks=["XSHG:600519"]' \
 '.unsupported=[""]' \
 '.explanation=""' \
 '.clarifications=[range(0;13)|"解释"]'; do
 jq "$patch" "$tmp/plan.json" >"$tmp/bad.json"
 if "$binary" screening-validate "$tmp/bad.json" >"$tmp/out" 2>"$tmp/err"; then printf 'FAIL accepted %s\n' "$patch" >&2; exit 1; fi
done
jq -n --slurpfile p "$tmp/plan.json" '{choices:[{finish_reason:"stop",message:{content:($p[0]|tojson)}}]}' >"$tmp/raw.json"
"$binary" screening-completion "$tmp/raw.json" >"$tmp/out"
jq -e '.can_execute==true' "$tmp/out" >/dev/null
for reason in length tool_calls content_filter unknown null; do
 jq --arg reason "$reason" '.choices[0].finish_reason=($reason|if .=="null" then null else . end)' "$tmp/raw.json" >"$tmp/bad.json"
 if "$binary" screening-completion "$tmp/bad.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
jq '.choices[0].message.content="plain text"' "$tmp/raw.json" >"$tmp/bad.json"
if "$binary" screening-completion "$tmp/bad.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
cat >"$tmp/snapshot.json" <<'JSON'
{"symbol":"XSHG:600519","name":"合成样本","quality":"available","snapshot_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","as_of":"2026-10-15T07:00:00Z","adjustment":"raw","metrics":[{"id":"rsi14","status":"available","value":"70","evidence_ids":["rsi"]},{"id":"price_ma20","status":"available","value":"0","evidence_ids":["ma20"]}],"series":[{"close":"12"}],"screening_metrics":[{"id":"pe_ttm","status":"available","value":"10","basis":{"source":"synthetic","event_time":"2026-10-15T07:00:00Z"}}]}
JSON
jq '.rules' "$tmp/plan.json" >"$tmp/rules.json"
"$binary" screening-check "$tmp/snapshot.json" "$tmp/rules.json" >"$tmp/out"
jq -e '.state=="unmet" and .checks[0].value=="70"' "$tmp/out" >/dev/null
jq '.[0].max_inclusive=true' "$tmp/rules.json" >"$tmp/closed.json"
"$binary" screening-check "$tmp/snapshot.json" "$tmp/closed.json" >"$tmp/out"
jq -e '.state=="met"' "$tmp/out" >/dev/null
printf '%s' '[{"metric":"price_ma20","min":"0","max":"0","unit":"%","min_inclusive":true,"max_inclusive":true},{"metric":"pe_ttm","min":"0","max":"15","unit":"倍","min_inclusive":false,"max_inclusive":true}]' >"$tmp/zero.json"
"$binary" screening-check "$tmp/snapshot.json" "$tmp/zero.json" >"$tmp/out"
jq -e '.state=="met" and .checks[0].value=="0" and .checks[1].basis.source=="synthetic"' "$tmp/out" >/dev/null
jq '.quality="stale"' "$tmp/snapshot.json" >"$tmp/stale.json"
"$binary" screening-check "$tmp/stale.json" "$tmp/zero.json" >"$tmp/out"
jq -e '.state=="missing" and .checks[0].value==null and .checks[1].state=="met"' "$tmp/out" >/dev/null
jq '.screening_metrics[0].value="20"' "$tmp/stale.json" >"$tmp/unmet.json"
"$binary" screening-check "$tmp/unmet.json" "$tmp/zero.json" >"$tmp/out"
jq -e '.state=="unmet" and .checks[0].state=="missing"' "$tmp/out" >/dev/null
cat >"$tmp/quote.json" <<'JSON'
{"code":"600519.SH","stockName":"合成样本","tradingTimestamp":"2026-10-15 15:00","pettm":12.5,"pbRatio":2,"totalMV":100,"turnoverRate":0,"turnoverValue":"12000万元"}
JSON
printf '%s' '{"request_id":"synthetic","generated_at":"2026-10-15T08:00:00Z"}' >"$tmp/meta.json"
"$binary" screening-quote "$tmp/quote.json" "$tmp/meta.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e 'map({key:.id,value:.})|from_entries|.amount.value=="1.2" and .turnover.value=="0" and .pe_ttm.value=="12.5" and .amount.basis.event_time=="2026-10-15T07:00:00+00:00"' "$tmp/out" >/dev/null
for amount in '1.2亿元' '120000000元'; do
 jq --arg a "$amount" '.turnoverValue=$a' "$tmp/quote.json" >"$tmp/amount.json"
 "$binary" screening-quote "$tmp/amount.json" "$tmp/meta.json" 2026-10-15T08:00:00Z >"$tmp/out"
 jq -e 'map(select(.id=="amount"))[0].value=="1.2"' "$tmp/out" >/dev/null
done
jq '.turnoverValue=120000000|.pettm=0|.pbRatio=0|.totalMV=0' "$tmp/quote.json" >"$tmp/missing.json"
"$binary" screening-quote "$tmp/missing.json" "$tmp/meta.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '[.[]|select(.id=="amount" or .id=="pe_ttm" or .id=="pb" or .id=="market_cap")]|all(.[];.status=="missing" and .value==null)' "$tmp/out" >/dev/null
for now in 2026-10-14T08:00:00Z 2026-10-23T08:00:00Z; do
 "$binary" screening-quote "$tmp/quote.json" "$tmp/meta.json" "$now" >"$tmp/out"
 jq -e 'all(.[];.status=="missing" and .value==null)' "$tmp/out" >/dev/null
done
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18792 >"$tmp/server.log" 2>&1 &
server_pid=$!
base=http://127.0.0.1:18792
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
request(){ curl --noproxy '*' --silent --show-error --max-time 8 -o "$tmp/response" -w '%{http_code}' "$@"; }
post(){ request -X POST -H 'Content-Type: application/json' --data-binary @"$1" "$base$2"; }
test "$(request "$base/api/v1/screening/catalog")" = 200
jq -e '(.metrics|length)==13 and (.scopes|length)==10 and .max_symbols==100' "$tmp/response" >/dev/null
jq -e '[.scopes[]|select(.id=="hs300")][0].index_code=="000300.SH" and [.scopes[]|select(.id=="zz2000")][0].index_code=="932000.GI" and [.scopes[]|select(.id=="cyb")][0].index_code=="399006.SZ"' "$tmp/response" >/dev/null
printf '%s' '{"query":"RSI低于30"}' >"$tmp/query.json"
test "$(post "$tmp/query.json" /api/v1/screening/parse)" = 503
jq -e '.error.code=="model_key_missing"' "$tmp/response" >/dev/null
printf '%s' '{"query":" "}' >"$tmp/query.json"
test "$(post "$tmp/query.json" /api/v1/screening/parse)" = 400
jq -n --slurpfile rules "$tmp/zero.json" '{scope:"explicit_symbols",symbols:["XSHG:600519","XSHE:000001"],rules:$rules[0],confirmed:false,offset:0,page_size:1}' >"$tmp/run.json"
test "$(post "$tmp/run.json" /api/v1/screening/run)" = 400
jq -e '.error.code=="confirmation_required"' "$tmp/response" >/dev/null
jq '.confirmed=true' "$tmp/run.json" >"$tmp/confirmed.json"
test "$(post "$tmp/confirmed.json" /api/v1/screening/run)" = 200
jq -e '.universe.size==2 and .universe.has_more==true and (.items|length)==1 and .counts.missing==1 and .items[0].symbol=="XSHE:000001" and all(.items[0].checks[];.value==null)' "$tmp/response" >/dev/null
# BTree 排序是交易所限定代码排序，明确分页而不是默默截断股票池。
jq '.offset=1' "$tmp/confirmed.json" >"$tmp/page.json"
test "$(post "$tmp/page.json" /api/v1/screening/run)" = 200
jq -e '.universe.has_more==false and .items[0].symbol=="XSHG:600519"' "$tmp/response" >/dev/null
for patch in '.symbols += .symbols' '.scope="all_market"' '.offset=2' '.page_size=31' '.rules[0].unit="bad"'; do
 jq "$patch" "$tmp/confirmed.json" >"$tmp/bad.json"
 test "$(post "$tmp/bad.json" /api/v1/screening/run)" = 400
done
jq '.scope="hs300"|.symbols=[]' "$tmp/confirmed.json" >"$tmp/index.json"
test "$(post "$tmp/index.json" /api/v1/screening/run)" = 503
jq -e '.error.code=="market_key_missing"' "$tmp/response" >/dev/null
printf '%s\n' 'PASS: screening schema, strict bounds, units, model stop boundary, missing data and confirmed paginated API.'
