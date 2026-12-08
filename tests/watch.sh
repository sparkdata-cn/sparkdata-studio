#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
jq -n '{rule:{id:"11111111111111111111111111111111",symbol:"XSHG:600519",name:"合成股票",kind:"price_below",threshold:"18",reference_price:null,enabled:true,notify_webhook:false},state:{},now:"2026-10-16T01:30:00Z",quote:{instrument_id:"XSHG:600519",last_price:"20",change_percent:"0",event_time:"2026-10-16T01:30:00Z",trade_status:"正常交易",meta:{request_id:"synthetic"}}}' >"$tmp/input"
eval_case(){ "$binary" watch-evaluate "$tmp/input" >"$tmp/out"; }
next(){ jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T01:30:15Z"|.quote.event_time=.now|.quote.last_price="18"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input"; }
eval_case;jq -e '(.events|length)==0 and .state.status=="watching"' "$tmp/out" >/dev/null
next;eval_case;jq -e '(.events|length)==1 and .events[0].observed=="18" and (.events[0].reason|contains("连续")) and .events[0].quote.meta.request_id=="synthetic"' "$tmp/out" >/dev/null
next;eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 重启后的已触发状态及断流后持续满足，不重复发送。
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T02:15:00Z"|.quote.event_time=.now' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 回到阈值外再穿越，冷却已过。
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T02:15:15Z"|.quote.event_time=.now|.quote.last_price="19"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T02:15:30Z"|.quote.event_time=.now|.quote.last_price="18"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==1' "$tmp/out" >/dev/null
# 离开阈值后很快再次触达仍在 30 分钟冷却内。
cp "$tmp/input" "$tmp/golden"
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T02:15:45Z"|.quote.event_time=.now|.quote.last_price="19"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.now="2026-10-16T02:16:00Z"|.quote.event_time=.now|.quote.last_price="18"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
for filter in '.quote.last_price=null' '.quote.event_time="2026-10-15T07:00:00Z"' '.quote.event_time="2026-10-16T08:00:00Z"' '.quote.trade_status="停牌"' '.quote.trade_status="集合竞价"' '.quote.instrument_id="XSHE:000001"' '.rule.enabled=false' '.now="2026-10-17T02:00:00Z"|.quote.event_time=.now';do
 jq ".state={}|$filter" "$tmp/golden" >"$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
done
# 首次观察已达条件必须区别于穿越；阈值精确到分，不浮点比较。
jq '.state={}|.quote.last_price="18.00"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '(.events|length)==1 and (.events[0].reason|contains("首次"))' "$tmp/out" >/dev/null
jq '.state={}|.quote.last_price="18.01"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 跨交易日重建判断，不把隔夜除权跳空称为连续穿越。
jq '.state={last_time:"2026-10-15T06:00:00Z",condition:false}|.quote.last_price="17"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 五分钟采样，连续一分钟样本覆盖，不用日涨幅代替。
printf '{}' >"$tmp/out"
for minute in 30 31 32 33 34 35;do
 price=100;[ "$minute" != 35 ]||price=104
 jq --arg time "2026-10-16T01:$minute:00Z" --arg price "$price" --slurpfile prev "$tmp/out" '.rule.kind="rapid_up"|.rule.threshold="3"|.state=($prev[0].state//{})|.now=$time|.quote.event_time=$time|.quote.last_price=$price' "$tmp/golden" >"$tmp/input";eval_case
 if [ "$minute" != 35 ];then jq -e '(.events|length)==0' "$tmp/out" >/dev/null;fi
done
jq -e '.events[0].observed=="4"' "$tmp/out" >/dev/null
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.rule.kind="rapid_up"|.rule.threshold="3"|.now="2026-10-16T05:00:00Z"|.quote.event_time=.now|.quote.last_price="110"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '.state.status=="warming" and (.events|length)==0' "$tmp/out" >/dev/null
# 固定参考价回撤，精确 5%。
jq '.state={}|.rule.kind="drawdown"|.rule.threshold="5"|.rule.reference_price="20"|.quote.last_price="19"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '.events[0].observed=="5"' "$tmp/out" >/dev/null
# 收盘当日一次，昨日收盘不能当今日。
jq '.state={}|.rule.kind="daily"|.rule.threshold=null|.now="2026-10-16T08:00:00Z"|.quote.event_time="2026-10-16T07:00:00Z"|.quote.trade_status="交易结束"' "$tmp/golden" >"$tmp/input";eval_case;jq -e '(.events|length)==1 and .state.daily_date=="2026-10-16"' "$tmp/out" >/dev/null
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
jq '.state={}|.quote.event_time="2026-10-15T07:00:00Z"' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 公告首次建立基线，新增按稳定 ID 去重。
jq '.rule.kind="announcement"|.rule.threshold=null|.state={}|.rows=[{id:"a1",title:"合成公告"}]' "$tmp/golden" >"$tmp/input";eval_case;jq -e '.state.seen==["a1"] and (.events|length)==0' "$tmp/out" >/dev/null
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state|.rows += [{id:"a2",title:"新合成公告",source_url:"https://example.com/a2",published_date:"2026-10-16"}]' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==1 and .events[0].announcement_id=="a2"' "$tmp/out" >/dev/null
jq --slurpfile prev "$tmp/out" '.state=$prev[0].state' "$tmp/input" >"$tmp/next";mv "$tmp/next" "$tmp/input";eval_case;jq -e '(.events|length)==0' "$tmp/out" >/dev/null
# 接口、存储、恢复与凭证隔离；不调用线上数据。
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
base=http://127.0.0.1:18819
start(){ "$binary" serve --bind 127.0.0.1:18819 >"$tmp/server.log" 2>&1 & pid=$!;n=0;until curl --noproxy '*' -fsS "$base/api/v1/watch" >"$tmp/api" 2>/dev/null;do n=$((n+1));test "$n" -lt 100;sleep .1;done; }
start
jq -e '.rules==[] and .events==[]' "$tmp/api" >/dev/null
jq '.rule|.enabled=false' "$tmp/golden" >"$tmp/rule"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/rule" "$base/api/v1/watch/rules" >"$tmp/api"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/rule" "$base/api/v1/watch/rules" >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select revision from watch_rules;')" = 1
jq '.threshold="-1"' "$tmp/rule" >"$tmp/invalid"
test "$(curl --noproxy '*' -s -o "$tmp/api" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/invalid" "$base/api/v1/watch/rules")" = 400
curl --noproxy '*' -fsS "$base/api/v1/watch/webhook" | jq -e '.enabled==false and .configured==false and (has("url")|not)' >/dev/null
test "$(curl --noproxy '*' -s -o "$tmp/api" -w '%{http_code}' -H 'Content-Type: application/json' -d '{}' "$base/api/v1/watch/webhook/test")" = 400
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO watch_events VALUES('test','test','{\"id\":\"test\",\"kind\":\"test\",\"read\":false}','2026-10-16T01:00:00Z','sending',NULL);"
kill "$pid";wait "$pid" 2>/dev/null||true;pid=;start
curl --noproxy '*' -fsS "$base/api/v1/watch" | jq -e '(.rules|length)==1 and .events[0].delivery=="unknown"' >/dev/null
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{}' "$base/api/v1/watch/events/test/read" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/watch" | jq -e '.events[0].read' >/dev/null
curl --noproxy '*' -fsS -X DELETE "$base/api/v1/watch/rules/11111111111111111111111111111111" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/watch" | jq -e '.rules==[] and (.events|length)==1' >/dev/null
printf '%s\n' 'PASS: threshold edges, cooldown, gaps, quote validity, five-minute window, drawdown, announcements, daily close, API persistence and uncertain delivery recovery.'
# AI only receives allowlisted public quote fields; thresholds, reference highs, ledgers, webhook configs, and raw response payloads are stripped.
jq -n '{symbol:"XSHG:600519",threshold:"PRIVATE_PRICE",reference_price:"PRIVATE_HIGH",portfolio:"PRIVATE_PORTFOLIO",quote:{last_price:"10",previous_close:"9",event_time:"2026-10-16T07:00:00Z",payload:{secret:"PRIVATE_RAW"},meta:{secret:"PRIVATE_META"}},webhook:{context:"PRIVATE_CONTEXT"}}' >"$tmp/context"
"$binary" watch-context "$tmp/context" >"$tmp/model-context"
jq -e '.prices.last_price=="10" and .prices.unit=="元"' "$tmp/model-context" >/dev/null
if grep -q 'PRIVATE_' "$tmp/model-context";then exit 1;fi
printf '%s\n' 'PASS: model context contains public quote allowlist only.'
