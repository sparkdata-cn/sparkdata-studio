#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
jq -n '{rule:{id:"11111111111111111111111111111111",symbol:"XSHG:600519",name:"合成打板公司",kind:"board_watch",threshold:"1",reference_price:null,enabled:true,notify_webhook:false,board:{events:["near","sealed","opened","resealed","seal_drop"],seal_drop_percent:"50",cooldown_seconds:60}},state:{},quote:{instrument_id:"XSHG:600519",last_price:"10.8",high:"11",limit_up_price:"11",seal_amount_cny:null,event_time:"2026-10-16T01:30:00Z",trade_status:"正常交易",meta:{request_id:"synthetic-board"}},now:"2026-10-16T01:30:00Z"}' >"$tmp/base"
cp "$tmp/base" "$tmp/in"
run(){ "$binary" watch-evaluate "$tmp/in" >"$tmp/out"; }
step(){ jq --slurpfile prev "$tmp/out" --arg time "$1" --arg price "$2" --argjson amount "$3" '.state=$prev[0].state|.now=$time|.quote.event_time=$time|.quote.last_price=$price|.quote.seal_amount_cny=$amount' "$tmp/in" >"$tmp/next";mv "$tmp/next" "$tmp/in";run; }
run;jq -e '.events==[] and .state.distance_percent=="1.81818182"' "$tmp/out" >/dev/null
step 2026-10-16T01:30:15Z 10.9 null
jq -e '.events[0].event_type=="near" and .events[0].observed=="0.90909091" and .events[0].observed_unit=="%"' "$tmp/out" >/dev/null
step 2026-10-16T01:30:30Z 11 '"100000"'
jq -e '.events[0].event_type=="sealed" and .events[0].observed_unit=="元" and .state.first_observed_seal=="2026-10-16T01:30:30+00:00"' "$tmp/out" >/dev/null
cp "$tmp/in" "$tmp/sealed-in";cp "$tmp/out" "$tmp/sealed-out"
step 2026-10-16T01:32:00Z 10.95 null
jq -e '([.events[].event_type]|sort)==["near","opened"] and .state.open_count==1' "$tmp/out" >/dev/null
cp "$tmp/sealed-in" "$tmp/in";cp "$tmp/sealed-out" "$tmp/out"
step 2026-10-16T01:30:45Z 11 '"200000"'
jq -e '.events==[] and .state.seal_peak=="200000"' "$tmp/out" >/dev/null
step 2026-10-16T01:31:00Z 11 '"100000"'
jq -e '.events[0].event_type=="seal_drop" and .events[0].observed=="50" and .events[0].previous_quote.seal_amount_cny=="200000"' "$tmp/out" >/dev/null
step 2026-10-16T01:31:15Z 10.7 null
jq -e '.events[0].event_type=="opened" and .state.open_count==1' "$tmp/out" >/dev/null
step 2026-10-16T01:31:30Z 11 '"90000"'
jq -e '.events[0].event_type=="resealed" and .state.reseal_count==1 and .state.seal_peak=="90000"' "$tmp/out" >/dev/null
step 2026-10-16T01:31:30Z 10.5 null
jq -e '.events==[] and .state.board_mode=="sealed"' "$tmp/out" >/dev/null
# 停牌、缺字段、矛盾、错误证券、未来或旧时间不触发；恢复不能跨断流臆造开板。
for patch in '.quote.limit_up_price=null' '.quote.last_price="12"' '.quote.high="12"' '.quote.trade_status="停牌"' '.quote.trade_status="集合竞价"' '.quote.event_time="2026-10-15T01:30:00Z"' '.quote.event_time="2026-10-16T08:00:00Z"' '.quote.instrument_id="XSHE:000001"' '.rule.enabled=false';do
 jq "$patch" "$tmp/base" >"$tmp/in";run;jq -e '.events==[]' "$tmp/out" >/dev/null
done
for time in 2026-10-16T01:35:00Z 2026-10-16T05:00:00Z 2026-10-19T01:30:00Z;do
 cp "$tmp/sealed-in" "$tmp/in";cp "$tmp/sealed-out" "$tmp/out"
 step "$time" 10.9 null
 jq -e '.events==[] and .state.observed_open==false' "$tmp/out" >/dev/null
done
jq '.quote.last_price="11"|.quote.seal_amount_cny="1000"' "$tmp/base" >"$tmp/in";run
jq -e '.events[0].event_type=="sealed" and (.events[0].reason|contains("开始观察"))' "$tmp/out" >/dev/null
# 阈值和配置不允许静默降级。
for patch in '.rule.threshold="0"' '.rule.threshold="6"' '.rule.board.events=[]' '.rule.board.events=["near","near"]' '.rule.board.events=["auction"]' '.rule.board.seal_drop_percent=null' '.rule.board.cooldown_seconds=0' '.rule.board.seal_drop_percent="100"' '.rule.kind="price_above"';do
 jq "$patch" "$tmp/base" >"$tmp/in"
 if "$binary" watch-evaluate "$tmp/in" >/dev/null 2>&1;then exit 1;fi
done
# 原始盘口适配保留精确每手股数，冲突或未知时间不可变为有效快照。
jq -n '{symbols:["XSHG:600519"],raw:{data:{payload:{raw:{data:{data:{rows:[{code:"600519.SH",stockCode:"600519",latestPrice:"11",limitUpPrice:"11",highPrice:"11",tradeStatus:"交易中",tradingTimestamp:"2026-10-16 09:30:00",bidGrp:"买一价:11CNY,买一挂单量:12.5手",sharesPerHand:"200"}]}}}}},meta:{request_id:"synthetic-board-quote"}}}' >"$tmp/raw"
"$binary" board-quotes-normalize "$tmp/raw" | jq -e '.[0].seal_amount_cny=="27500" and .[0].event_time=="2026-10-16T01:30:00+00:00" and .[0].meta.request_id=="synthetic-board-quote"' >/dev/null
jq '.raw.data.payload.raw.data.data.rows += [.raw.data.payload.raw.data.data.rows[0]|.latestPrice="10"]' "$tmp/raw" >"$tmp/duplicate"
"$binary" board-quotes-normalize "$tmp/duplicate" | jq -e '.[0].quality=="conflict" and .[0].last_price==null' >/dev/null
# 下一日样本不能跨日期、复权或将缺失算 0。
jq -n '{saved:{date:"2026-10-15",cohort:[{symbol:"XSHG:600519",name:"合成打板公司",close:"10"},{symbol:"XSHE:000001",name:"缺失公司",close:"10"}]},next_date:"2026-10-16",raw:{data:{payload:{raw:{data:{data:{rows:[{code:"600519.SH",begindate:"2026-10-16",enddate:"2026-10-16",restorationstatus:"不复权",tradedays:1,suspendday:0,openpricebt:"10.5",closepricebt:"9.8"}]}}}}}}}' >"$tmp/compare"
"$binary" board-compare "$tmp/compare" | jq -e '.items[0].open_change_percent=="5" and .items[0].close_change_percent=="-2" and .items[1].close_change_percent==null and .summary.known==1 and .summary.average_close_change_percent=="-2"' >/dev/null
jq '.raw.data.payload.raw.data.data.rows[0].enddate="2026-10-17"' "$tmp/compare" >"$tmp/wrong"
"$binary" board-compare "$tmp/wrong" | jq -e '.summary.known==0 and .summary.average_close_change_percent==null' >/dev/null
mkdir -p "$tmp/data" "$tmp/bin";printf synthetic-board-key >"$tmp/key"
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key" LLM_API_KEY_FILE="$tmp/no-model"
seed(){ "$binary" data-cache-fixture "$tmp/seed" >/dev/null; }
jq -n '{path:"/v1/instruments/XSHG:600519",response:{data:{instrument_id:"XSHG:600519",name:"合成打板公司",asset_class:"equity"},meta:{request_id:"synthetic"}}}' >"$tmp/seed";seed
jq -n '{path:"/v1/data/operations/CompanyBasicInfo",body:{parameters:{stockObject:["合成打板公司"],pageNo:1,pageSize:5}},response:{data:{payload:{raw:{data:{data:{rows:[{stockcode:"600519",stockname:"合成打板公司"}]}}}}},meta:{request_id:"synthetic"}}}' >"$tmp/seed";seed
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
case "$1" in --version)echo 'codex synthetic';exit 0;;login)exit 0;;esac
input=$(cat)
case "$input" in *tool_result_untrusted_data*)body='{"action":"tool","tool":"watch_propose","arguments":{"symbol":"XSHG:600519","kind":"board_watch","threshold":"1","reference_price":null,"board":{"events":["sealed","opened","resealed"],"seal_drop_percent":null,"cooldown_seconds":300}}}' ;;
*)body='{"action":"tool","tool":"stock_lookup","arguments":{"query":"合成打板公司"}}';;esac
jq -nc --arg body "$body" '{type:"item.completed",item:{type:"agent_message",text:$body}},{type:"turn.completed",usage:{input_tokens:1,output_tokens:1}}'
MOCK
chmod 700 "$tmp/bin/codex";export PATH="$tmp/bin:$PATH"
base=http://127.0.0.1:18832
"$binary" serve --bind 127.0.0.1:18832 >"$tmp/server.log" 2>&1 & pid=$!
n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent" >"$tmp/agent" 2>/dev/null;do n=$((n+1));test "$n" -lt 100;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","text":"合成打板公司封板开板回封提醒"}' "$base/api/v1/agent/messages" >/dev/null
wait_turn(){ n=0;until curl --noproxy '*' -fsS "$base/api/v1/agent?details=true" >"$tmp/agent" && jq -e --arg id "$1" '.items[]|select(.id==$id)|.status=="complete" or .status=="failed"' "$tmp/agent" >/dev/null;do n=$((n+1));test "$n" -lt 250;sleep .1;done; }
wait_turn aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
jq -e '.items[]|select(.id=="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")|.pending_status=="pending" and any(.trace[];.tool=="stock_lookup" and .status=="complete")' "$tmp/agent" >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'SELECT count(*) FROM watch_rules;')" = 0
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"id":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","text":"确认"}' "$base/api/v1/agent/messages" >/dev/null
wait_turn bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
curl --noproxy '*' -fsS "$base/api/v1/watch" | jq -e '(.rules|length)==1 and .rules[0].rule.kind=="board_watch" and .rules[0].rule.board.events==["sealed","opened","resealed"] and .rules[0].rule.enabled' >/dev/null
# 数据源不可用时仍能暂停已有规则，不能把暂停依赖于重新查询证券。
curl --noproxy '*' -fsS "$base/api/v1/watch" | jq '.rules[0].rule|.enabled=false' >"$tmp/pause"
sqlite3 "$tmp/data/runtime.sqlite3" 'DELETE FROM cache;'
curl --noproxy '*' -fsS --max-time 5 -H 'Content-Type: application/json' --data-binary @"$tmp/pause" "$base/api/v1/watch/rules" | jq -e '.rule.enabled==false' >/dev/null
# 默认回归无外部通知连接；暂停与重启不丢失新规则结构。
kill "$pid";wait "$pid" 2>/dev/null||true;pid=
test "$(sqlite3 "$tmp/data/runtime.sqlite3" "SELECT json_extract(body,'$.board.cooldown_seconds') FROM watch_rules;")" = 300
printf '%s\n' 'PASS: board snapshot edges, lifecycle, cooldown, gaps, unknown data, next-day samples and confirmed shared agent rules.'
