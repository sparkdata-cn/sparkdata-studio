#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
root=$(pwd)
binary="$root/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
server_pid=
cleanup(){ if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; chmod -R u+w "$tmp"; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
base=http://127.0.0.1:18790
start(){
 APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18790 >"$tmp/server.log" 2>&1 &
 server_pid=$!
 attempt=0
 until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
 grep -F 'listening at http://127.0.0.1:18790' "$tmp/server.log" >/dev/null
}
request(){ curl --noproxy '*' --silent --show-error --max-time 10 -o "$tmp/response" -w '%{http_code}' "$@"; }
post(){ request -X POST -H 'Content-Type: application/json' --data-binary @"$1" "$base$2"; }
get(){ test "$(request "$base/api/v1/portfolio")" = 200; }
start
get
jq -e '.holdings==[] and .trades==[] and .privacy_hidden and .summary.market_value=="0" and .privacy=="local_only_excluded_from_model"' "$tmp/response" >/dev/null
# 固定合成流水：费用入买成本，卖出扣费，所有断言在Shell/jq。
cat >"$tmp/open.json" <<'JSON'
{"id":"11111111111111111111111111111111","account":"测试账户","symbol":"XSHG:600519","name":"合成股票","type":"opening","date":"2026-01-05","shares":"100","price":"10","note":"PRIVATE_PORTFOLIO_SENTINEL"}
JSON
test "$(post "$tmp/open.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings[0].shares=="100" and .holdings[0].cost_total=="1000" and .holdings[0].market_value==null and .summary.market_value==null' "$tmp/response" >/dev/null
test "$(post "$tmp/open.json" /api/v1/portfolio/trades)" = 200
jq -e '.trades|length==1' "$tmp/response" >/dev/null
jq '.price="20"' "$tmp/open.json" >"$tmp/conflict.json"
test "$(post "$tmp/conflict.json" /api/v1/portfolio/trades)" = 409
jq '.id="22222222222222222222222222222222" | .type="buy" | .date="2026-01-06" | .price="20" | .fee="5"' "$tmp/open.json" >"$tmp/buy.json"
test "$(post "$tmp/buy.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings[0].shares=="200" and .holdings[0].cost_total=="3005" and .holdings[0].unit_cost=="15.025" and .summary.fees=="5"' "$tmp/response" >/dev/null
jq '.id="33333333333333333333333333333333" | .type="sell" | .date="2026-01-07" | .shares="50" | .price="30" | .fee="5"' "$tmp/buy.json" >"$tmp/sell.json"
test "$(post "$tmp/sell.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings[0].shares=="150" and .holdings[0].cost_total=="2253.75" and .holdings[0].realized_pnl=="743.75" and .summary.fees=="10"' "$tmp/response" >/dev/null
cp "$tmp/data/portfolio.json" "$tmp/good.json"
# 跨账户、过去回填与依赖撤销均不得制造空头或悄悄跳过流水。
jq '.id="44444444444444444444444444444444" | .account="另一账户"' "$tmp/sell.json" >"$tmp/bad.json"
test "$(post "$tmp/bad.json" /api/v1/portfolio/trades)" = 409
cmp "$tmp/data/portfolio.json" "$tmp/good.json"
jq '.id="44444444444444444444444444444444" | .date="2026-01-04"' "$tmp/sell.json" >"$tmp/bad.json"
test "$(post "$tmp/bad.json" /api/v1/portfolio/trades)" = 409
test "$(request -X POST "$base/api/v1/portfolio/trades/11111111111111111111111111111111/void")" = 200
# 撤销另一笔买入会导致已存在卖出超卖；失败必须保留文件。
cp "$tmp/data/portfolio.json" "$tmp/good.json"
test "$(request -X POST "$base/api/v1/portfolio/trades/22222222222222222222222222222222/void")" = 409
cmp "$tmp/data/portfolio.json" "$tmp/good.json"
# 作废幂等保留记录，不把重试当成恢复记录。
test "$(request -X POST "$base/api/v1/portfolio/trades/11111111111111111111111111111111/void")" = 200
test "$(post "$tmp/open.json" /api/v1/portfolio/trades)" = 200
jq -e '.trades[0].voided and .holdings[0].shares=="50" and .holdings[0].cost_total=="1002.5"' "$tmp/response" >/dev/null
# 清仓费用、分红单列，拆股只改股数。
jq '.id="55555555555555555555555555555555" | .type="split" | .date="2026-01-08" | .ratio="2" | del(.shares,.price,.fee)' "$tmp/buy.json" >"$tmp/split.json"
test "$(post "$tmp/split.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings[0].shares=="100" and .holdings[0].unit_cost=="10.025" and .holdings[0].cost_total=="1002.5"' "$tmp/response" >/dev/null
jq '.id="66666666666666666666666666666666" | .type="dividend" | .date="2026-01-09" | .amount="20" | del(.ratio)' "$tmp/split.json" >"$tmp/dividend.json"
test "$(post "$tmp/dividend.json" /api/v1/portfolio/trades)" = 200
jq -e '.summary.dividends=="20" and .holdings[0].cost_total=="1002.5"' "$tmp/response" >/dev/null
jq '.id="77777777777777777777777777777777" | .date="2026-01-12" | .shares="100" | .price="12" | .fee="5"' "$tmp/sell.json" >"$tmp/close.json"
test "$(post "$tmp/close.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings==[] and .closed[0].shares=="0" and .closed[0].cost_total=="0" and .summary.realized_pnl=="685" and .summary.dividends=="20" and .summary.fees=="15"' "$tmp/response" >/dev/null
# 负期初成本合法，百分比保持未知。
jq '.id="88888888888888888888888888888888" | .date="2026-01-13" | .price="-1"' "$tmp/open.json" >"$tmp/negative.json"
test "$(post "$tmp/negative.json" /api/v1/portfolio/trades)" = 200
jq -e '.holdings[0].cost_total=="-100" and .holdings[0].unrealized_pct==null' "$tmp/response" >/dev/null
# 严格拒绝浮点金额、非日期、B股、指数、缺费用与无关数字字段。
for patch in '.shares=12.5' '.date="2026-02-30"' '.date="2999-01-01"' '.symbol="XSHG:900901"' '.symbol="XSHG:000001"' '.shares="0"' '.shares="NaN"' '.shares="0.000000001"' '.type="buy"' '.fee="0"' '.amount="10"'; do
 jq '.id="99999999999999999999999999999999"' "$tmp/open.json" | jq "$patch" >"$tmp/bad.json"
 status=$(post "$tmp/bad.json" /api/v1/portfolio/trades)
 case "$status" in 400|422) :;; *) printf 'unexpected status %s for %s\n' "$status" "$patch"; exit 1;; esac
done
cat >"$tmp/plan.json" <<'JSON'
{"account":"测试账户","symbol":"XSHG:600519","name":"合成股票","status":"planned","planned_price":"11","stop_price":"9","target_price":"15","max_position_pct":"25","thesis":"PRIVATE_PLAN_SENTINEL"}
JSON
test "$(request -X PUT -H 'Content-Type: application/json' --data-binary @"$tmp/plan.json" "$base/api/v1/portfolio/plans")" = 200
jq -e '.plans[0].planned_price=="11" and .holdings[0].plan.thesis=="PRIVATE_PLAN_SENTINEL"' "$tmp/response" >/dev/null
jq '.max_position_pct="101"' "$tmp/plan.json" >"$tmp/bad.json"
test "$(request -X PUT -H 'Content-Type: application/json' --data-binary @"$tmp/bad.json" "$base/api/v1/portfolio/plans")" = 400
jq '.stop_price="20"' "$tmp/plan.json" >"$tmp/bad.json"
test "$(request -X PUT -H 'Content-Type: application/json' --data-binary @"$tmp/bad.json" "$base/api/v1/portfolio/plans")" = 400
# 完全隔离，无市场Key；刷新失败明确null，不复用伪行情。
test "$(request -X POST "$base/api/v1/portfolio/refresh")" = 200
jq -e '.holdings[0].quote_state=="missing" and .holdings[0].market_value==null and .summary.market_value==null' "$tmp/response" >/dev/null
# 在隔离目录种入带时间戳的合成日K报价，测试估值与计划提示。
now=$(jq -nr 'now|strftime("%Y-%m-%dT%H:%M:%SZ")')
jq --arg now "$now" '.quotes["XSHG:600519"]={state:"available",price:"12",as_of:$now,collected_at:$now,snapshot_id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",source:"synthetic"}' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[0].market_value=="1200" and .holdings[0].unrealized_pnl=="1300" and .holdings[0].unrealized_pct==null and .holdings[0].weight_pct=="100" and .holdings[0].alerts==["weight_exceeded"] and .summary.market_value=="1200"' "$tmp/response" >/dev/null
jq '.quotes["XSHG:600519"].as_of="2020-01-01T00:00:00Z"' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[0].quote_state=="stale" and .holdings[0].price==null and .summary.market_value==null and .holdings[0].alerts==[]' "$tmp/response" >/dev/null
printf '%s' '{"hidden":false}' >"$tmp/privacy.json"
test "$(post "$tmp/privacy.json" /api/v1/portfolio/privacy)" = 200
jq -e '.privacy_hidden|not' "$tmp/response" >/dev/null
# 原子写入失败保留原文件。
cp "$tmp/data/portfolio.json" "$tmp/good.json"
printf '%s' '{"hidden":true}' >"$tmp/privacy.json"
chmod 500 "$tmp/data"
test "$(post "$tmp/privacy.json" /api/v1/portfolio/privacy)" = 503
chmod 700 "$tmp/data"
cmp "$tmp/data/portfolio.json" "$tmp/good.json"
# 模型上下文白名单不得携带私人财务记录。
"$binary" model-context "$tmp/data/portfolio.json" >"$tmp/context.json"
if grep -q 'PRIVATE_PORTFOLIO_SENTINEL\|PRIVATE_PLAN_SENTINEL\|shares\|realized_pnl' "$tmp/context.json"; then exit 1; fi
kill "$server_pid"; wait "$server_pid" 2>/dev/null || true; server_pid=
start
get
jq -e '.privacy_hidden==false and .holdings[0].shares=="100" and (.plans|length)>=1' "$tmp/response" >/dev/null
# 送转后的股数不能乘送转前的raw价格；按账户+证券和上海交易日期判断。
before_date=$(jq -nr 'now+8*3600-2*86400|strftime("%Y-%m-%d")')
split_date=$(jq -nr 'now+8*3600-86400|strftime("%Y-%m-%d")')
jq -n --arg before "$before_date" --arg now "$now" '{version:1,privacy_hidden:false,trades:[{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1",account:"A",symbol:"XSHG:600519",name:"合成股票",type:"opening",date:$before,shares:"100",price:"10",note:"",created_at:$now,voided:false},{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2",account:"B",symbol:"XSHG:600519",name:"合成股票",type:"opening",date:$before,shares:"100",price:"10",note:"",created_at:$now,voided:false},{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3",account:"A",symbol:"XSHE:000001",name:"另一合成股票",type:"opening",date:$before,shares:"100",price:"10",note:"",created_at:$now,voided:false}],plans:[{account:"A",symbol:"XSHG:600519",name:"合成股票",status:"holding",planned_price:null,stop_price:"8",target_price:"9",max_position_pct:"20",thesis:"",updated_at:$now}],quotes:{"XSHG:600519":{state:"available",price:"10",as_of:($before+"T15:00:00+08:00"),collected_at:$now,source:"synthetic"},"XSHE:000001":{state:"available",price:"10",as_of:($before+"T15:00:00+08:00"),collected_at:$now,source:"synthetic"}}}' >"$tmp/data/portfolio.json"
get
jq -e '.summary.market_value=="3000" and .summary.unrealized_pnl=="0"' "$tmp/response" >/dev/null
jq -n --arg day "$split_date" '{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4",account:"A",symbol:"XSHG:600519",name:"合成股票",type:"split",date:$day,ratio:"2",note:"合成送转"}' >"$tmp/new-split.json"
test "$(post "$tmp/new-split.json" /api/v1/portfolio/trades)" = 200
jq -e '(.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.shares=="200" and .cost_total=="1000" and .price==null and .market_value==null and .unrealized_pnl==null and .quote_state=="corporate_action_pending" and .quote_error=="split_after_quote" and (.quote_reason|length)>0 and .alerts==[]) and (.holdings[]|select(.account=="B")|.quote_state=="available" and .market_value=="1000") and (.holdings[]|select(.symbol=="XSHE:000001")|.market_value=="1000") and .summary.quoted_count==2 and .summary.market_value==null and .summary.unrealized_pnl==null and .summary.covered_market_value=="2000"' "$tmp/response" >/dev/null
# 模拟刷新仍只拿到旧日K：不能通过重新填缓存绕过日期兼容检查。
jq --arg before "$before_date" '.quotes["XSHG:600519"].as_of=($before+"T15:00:00+08:00")' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.price==null and .quote_state=="corporate_action_pending"' "$tmp/response" >/dev/null
# 同日完整收盘价5与200股兼容；后日也兼容，不能永久禁用该标的估值。
jq --arg day "$split_date" '.quotes["XSHG:600519"].as_of=($day+"T15:00:00+08:00")|.quotes["XSHG:600519"].price="5"' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.quote_state=="available" and .market_value=="1000" and .unrealized_pnl=="0" and (.alerts|index("stop_reached"))!=null' "$tmp/response" >/dev/null
# UTC前一日16:30已是上海送转日00:30（完成日K可以用区间起点标时）。
cross_time=$(jq -nr --arg day "$before_date" '$day+"T16:30:00Z"')
jq --arg time "$cross_time" '.quotes["XSHG:600519"].as_of=$time' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.quote_state=="available" and .market_value=="1000"' "$tmp/response" >/dev/null
jq --arg now "$now" '.quotes["XSHG:600519"].as_of=$now' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
get
jq -e '.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.quote_state=="available" and .unrealized_pnl=="0"' "$tmp/response" >/dev/null
# 作废送转后恢复原股数，原7日内收盘价可以重新用于估值。
jq --arg before "$before_date" '.quotes["XSHG:600519"].as_of=($before+"T15:00:00+08:00")|.quotes["XSHG:600519"].price="10"' "$tmp/data/portfolio.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/portfolio.json"
test "$(request -X POST "$base/api/v1/portfolio/trades/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4/void")" = 200
jq -e '(.holdings[]|select(.account=="A" and .symbol=="XSHG:600519")|.shares=="100" and .quote_state=="available" and .market_value=="1000" and .unrealized_pnl=="0") and .summary.market_value=="3000" and .summary.unrealized_pnl=="0"' "$tmp/response" >/dev/null
printf '%s\n' 'PASS: portfolio ledger, fees, isolation, corporate actions, void dependencies, plans, privacy, persistence, quote coverage'
