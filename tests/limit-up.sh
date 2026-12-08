#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
pid=
cleanup(){ if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
cat >"$tmp/quotes" <<'JSON'
[
 {"code":"600001.SH","stockCode":"600001","stockName":"合成主板","latestPrice":"11","highPrice":"11","limitUpPrice":"11","changePCT":"10","bidGrp":"买一价:11CNY,买一挂单量:12.5手,买二价:10.99CNY,买二挂单量:1手","sharesPerHand":"200"},
 {"code":"300001.SZ","stockName":"合成创业板","latestPrice":"12","highPrice":"12","limitUpPrice":"12","changePCT":"20"},
 {"code":"920001.BJ","stockName":"合成北证","latestPrice":"13","highPrice":"13","limitUpPrice":"13","changePCT":"30"},
 {"code":"600002.SH","stockName":"合成取整","latestPrice":"3.71","highPrice":"3.71","limitUpPrice":"3.71","changePCT":"9.98"},
 {"code":"600003.SH","stockName":"合成触板","latestPrice":"10.8","highPrice":"11","limitUpPrice":"11","changePCT":"8","bidGrp":"买一价:11CNY,买一挂单量:10手","sharesPerHand":"100"},
 {"code":"600004.SH","stockName":"合成新股","latestPrice":"50","highPrice":"51","limitUpPrice":0,"changePCT":"400"},
 {"code":"600005.SH","stockName":"合成未到板","latestPrice":"11","highPrice":"11","limitUpPrice":"12","changePCT":"10"},
 {"code":"600006.SH","stockName":"合成错误上限","latestPrice":"12","highPrice":"12","limitUpPrice":"11","changePCT":"20"}
]
JSON
jq -n --slurpfile q "$tmp/quotes" '
  def wrap($rows): {data:{payload:{raw:{success:true,data:{data:{rows:$rows}}}}},meta:{request_id:"synthetic",generated_at:"2026-10-15T08:00:00Z"}};
  ["2026-10-14","2026-10-13","2026-10-12","2026-10-09","2026-10-08"] as $days |
  {rank:wrap($q[0]|map({prodCode:.code,prodName:.stockName,marketDate:"20261015"})),
   quotes:wrap($q[0]|map(.+{tradingTimestamp:"2026-10-15 15:00",tradeStatus:"交易结束",turnoverRate:"2.3"})),
   calendar:wrap($days|map({code:"000001.SH",indexcode:"000001",tradingday:.,closeprice:"3500"})),
   history:($days|map(. as $day | {key:$day,value:wrap($q[0]|map(. as $row|{code:.code,stockname:.stockName,begindate:$day,enddate:$day,tradedays:1,suspendday:0,restorationstatus:"不复权",limitupdaysbt:(if $row.code=="600001.SH" then 1 elif $row.code=="920001.BJ" and $day=="2026-10-14" then 1 elif $row.code=="600002.SH" then 1 else 0 end)})|map(select(.code!="600002.SH" or $day!="2026-10-13")))})|from_entries)}' >"$tmp/input"
run(){ "$binary" limit-up-normalize "$1" "${2:-2026-10-15T08:00:00Z}" >"$tmp/out"; }
run "$tmp/input"
jq -e '.summary.limit_up==4 and .summary.touched==1 and .summary.consecutive==2 and .summary.unknown==2 and .summary.scanned==8
 and (.items[]|select(.symbol=="XSHG:600001")|.consecutive_boards==6 and .consecutive_capped==true and .seal_amount_cny=="27500")
 and (.items[]|select(.symbol=="XSHE:300001")|.consecutive_boards==1 and .consecutive_capped==false)
 and (.items[]|select(.symbol=="XBSE:920001")|.consecutive_boards==2)
 and (.items[]|select(.symbol=="XSHG:600002")|.classification=="limit_up" and .consecutive_boards==null)
 and (.items[]|select(.symbol=="XSHG:600003")|.classification=="touched" and .seal_amount_cny==null)
 and (.items[]|select(.symbol=="XSHG:600005")|.classification=="other")
 and all(.items[];.first_seal_time==null and .open_count==null)' "$tmp/out" >/dev/null
# 确认报价日期、时间质量与盘口格式；不能用 10% 阈值代替实际涨停价。
jq '.quotes.data.payload.raw.data.data.rows[0].tradingTimestamp="2026-10-14 15:00"' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="unknown" and .items[0].status=="unavailable" and .items[0].seal_amount_cny==null' "$tmp/out" >/dev/null
run "$tmp/input" 2026-11-15T08:00:00Z
jq -e 'all(.items[];.status=="stale" and .classification=="unknown")' "$tmp/out" >/dev/null
run "$tmp/input" 2026-10-14T08:00:00Z
jq -e 'all(.items[];.status=="invalid_time" and .classification=="unknown")' "$tmp/out" >/dev/null
jq '.quotes.data.payload.raw.data.data.rows[0].bidGrp="买一价:10.99CNY,买一挂单量:12.5手"' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="limit_up" and .items[0].seal_amount_cny==null' "$tmp/out" >/dev/null
jq '.quotes.data.payload.raw.data.data.rows[0].sharesPerHand=null' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].seal_amount_cny==null' "$tmp/out" >/dev/null
# 双重证券代码冲突不得串股。
jq '.quotes.data.payload.raw.data.data.rows[0].stockCode="600999"' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="unknown"' "$tmp/out" >/dev/null
jq '.quotes.data.payload.raw.data.data.rows += [.quotes.data.payload.raw.data.data.rows[0]|.latestPrice="10.9"]' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="unknown" and .items[0].status=="conflict"' "$tmp/out" >/dev/null
jq '.rank.data.payload.raw.data.data.rows += [.rank.data.payload.raw.data.data.rows[0]|.prodName="冲突"]' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.summary.scanned==7 and all(.items[];.symbol!="XSHG:600001")' "$tmp/out" >/dev/null
# 单日涨停统计必须匹配日期、复权和交易日数量，资料缺失不能变成首板。
jq '.history["2026-10-14"].data.payload.raw.data.data.rows[0].enddate="2026-10-13"' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].consecutive_boards==null and .items[0].previous_limit_up==null' "$tmp/out" >/dev/null
jq '.history["2026-10-14"].data.payload.raw.data.data.rows[0] += {tradedays:0,suspendday:1,limitupdaysbt:0}' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].consecutive_boards==1 and .items[0].previous_limit_up==false' "$tmp/out" >/dev/null
jq '.history["2026-10-14"].data.payload.raw.data.data.rows[0].limitupdaysbt=2' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].consecutive_boards==null' "$tmp/out" >/dev/null
jq '.calendar=null' "$tmp/input" >"$tmp/variant"
run "$tmp/variant"
jq -e '.summary.limit_up==4 and all(.items[];.consecutive_boards==null and .previous_limit_up==null)' "$tmp/out" >/dev/null
# 夜间实时涨停价与时间被数据源清空时，显示已核实的收盘涨停，不虚构触板/封单。
jq '.closing=.history["2026-10-14"] |
 .closing.data.payload.raw.data.data.rows |= map(.begindate="2026-10-15"|.enddate="2026-10-15"|.closepricebt="11"|.changepctbt="10"|.turnoverratebt="2") |
 .quotes.data.payload.raw.data.data.rows |= map(.tradingTimestamp=null|.limitUpPrice=null)' "$tmp/input" >"$tmp/variant"
run "$tmp/variant" 2026-10-16T00:00:00Z
jq -e '.summary.closing_records==8 and .summary.limit_up==3 and .summary.touched==null
 and .items[0].classification=="limit_up" and .items[0].classification_basis=="daily_close_count"
 and .items[0].consecutive_boards==6 and .items[0].event_time==null and .items[0].last_price=="11"
 and all(.items[];.seal_amount_cny==null and .limit_up_price==null)' "$tmp/out" >/dev/null
run "$tmp/variant" 2026-11-16T00:00:00Z
jq -e '.summary.closing_records==0 and all(.items[];.classification=="unknown")' "$tmp/out" >/dev/null
# 当天收盘以后也能回看，15:10 之前禁止把盘中统计当成收盘。
cp "$tmp/variant" "$tmp/closing-current"
run "$tmp/closing-current" 2026-10-15T07:10:00Z
jq -e '.summary.closing_records==8 and .summary.limit_up==3 and .summary.touched==null' "$tmp/out" >/dev/null
for instant in 2026-10-15T06:00:00Z 2026-10-15T07:09:59Z;do
 run "$tmp/closing-current" "$instant";jq -e '.summary.closing_records==0 and .summary.limit_up==null' "$tmp/out" >/dev/null
done
jq '.quotes.data.payload.raw.data.data.rows|=map(.tradingTimestamp="2026-10-15 15:00")' "$tmp/closing-current" >"$tmp/no-limit"
run "$tmp/no-limit" 2026-10-15T14:00:00Z
jq -e '.summary.closing_records==8 and .summary.limit_up==3' "$tmp/out" >/dev/null
jq '.rank.data.payload.raw.data.data.rows[0].marketDate="20261014"' "$tmp/closing-current" >"$tmp/wrong-rank"
run "$tmp/wrong-rank" 2026-10-15T14:00:00Z
jq -e '.items[0].classification=="unknown"' "$tmp/out" >/dev/null
jq --slurpfile good "$tmp/input" '.quotes=$good[0].quotes' "$tmp/closing-current" >"$tmp/conflicting-close"
run "$tmp/conflicting-close" 2026-10-15T14:00:00Z
jq -e '(.items[]|select(.symbol=="XSHG:600006")|.classification=="unknown" and .classification_basis=="live_limit_price")' "$tmp/out" >/dev/null
# 有效→缺失时只保留整份近期快照，正确统计数量、跨日与跨方向不回退。
run "$tmp/input";cp "$tmp/out" "$tmp/good-result"
jq -n --slurpfile p "$tmp/good-result" '{previous:$p[0],current:($p[0]|.summary.limit_up=null|.collected_at="2026-10-15T08:01:00Z")}' >"$tmp/retain"
"$binary" limit-up-retain "$tmp/retain" 2026-10-15T08:01:00Z | jq -e '.refresh_status=="retained" and .summary.limit_up==4 and .collected_at=="2026-10-15T08:00:00+00:00"' >/dev/null
for patch in '.current.summary.limit_up=0' '.current.as_of="2026-10-16"' '.current.direction="down"' '.previous.collected_at="2026-10-15T07:40:00Z"' '.previous.collected_at="2026-10-15T09:00:00Z"';do
 jq "$patch" "$tmp/retain" >"$tmp/no-retain"
 "$binary" limit-up-retain "$tmp/no-retain" 2026-10-15T08:01:00Z | jq -e '.==null' >/dev/null
done
# 空、缺行、错日历史不能进入完整页长缓存。
jq '{ids:[.rank.data.payload.raw.data.data.rows[].prodCode],date:"2026-10-14",raw:.history["2026-10-14"]}' "$tmp/input" >"$tmp/history-check"
"$binary" limit-up-history-check "$tmp/history-check" | jq -e '.complete' >/dev/null
for patch in '.raw.data.payload.raw.data.data.rows=[]' '.raw.data.payload.raw.data.data.rows|=.[1:]' '.raw.data.payload.raw.data.data.rows[0].enddate="2026-10-13"';do
 jq "$patch" "$tmp/history-check" >"$tmp/history-missing"
 "$binary" limit-up-history-check "$tmp/history-missing" | jq -e '.complete==false' >/dev/null
done
# 跌停使用实际下限、最低价、卖一挂单和独立的单日跌停统计。
jq '.direction="down" |
 .quotes.data.payload.raw.data.data.rows |= map(
   .limitDownPrice=(if (.limitUpPrice|tonumber)>0 then (20-(.limitUpPrice|tonumber)|tostring) else "0" end) |
   .lowPrice=(20-(.highPrice|tonumber)|tostring) |
   .latestPrice=(20-(.latestPrice|tonumber)|tostring) |
   .changePCT=(-(.changePCT|tonumber)|tostring) |
   .offerGrp="卖一价:9CNY,卖一挂单量:12.5手,卖二价:9.01CNY,卖二挂单量:1手") |
 .history |= with_entries(.value.data.payload.raw.data.data.rows |= map(.limitdwondaysbt=.limitupdaysbt|.limitupdaysbt=0))' "$tmp/input" >"$tmp/down"
run "$tmp/down"
jq -e '.direction=="down" and .summary.limit_down==4 and .summary.limit_up==null and .summary.touched==1 and .summary.consecutive==2
 and .items[0].classification=="limit_down" and .items[0].limit_down_price=="9" and .items[0].limit_up_price==null
 and .items[0].seal_amount_cny=="22500" and .items[0].consecutive_boards==6 and .items[0].previous_limit_down==true and .items[0].previous_limit_up==null
 and (.items[]|select(.symbol=="XSHE:300001")|.classification=="limit_down" and .limit_down_price=="8")
 and (.items[]|select(.symbol=="XBSE:920001")|.classification=="limit_down" and .limit_down_price=="7")
 and (.items[]|select(.symbol=="XSHG:600003")|.classification=="touched" and .seal_amount_cny==null)' "$tmp/out" >/dev/null
jq '.quotes.data.payload.raw.data.data.rows[0].offerGrp="卖一价:9.01CNY,卖一挂单量:12.5手"' "$tmp/down" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="limit_down" and .items[0].seal_amount_cny==null' "$tmp/out" >/dev/null
jq '.quotes.data.payload.raw.data.data.rows[0].limitDownPrice=null' "$tmp/down" >"$tmp/variant"
run "$tmp/variant"
jq -e '.items[0].classification=="unknown"' "$tmp/out" >/dev/null
jq '.closing=.history["2026-10-14"] |
 .closing.data.payload.raw.data.data.rows |= map(.begindate="2026-10-15"|.enddate="2026-10-15"|.closepricebt="9"|.changepctbt="-10") |
 .quotes.data.payload.raw.data.data.rows |= map(.tradingTimestamp=null|.limitDownPrice=null)' "$tmp/down" >"$tmp/variant"
run "$tmp/variant" 2026-10-16T00:00:00Z
jq -e '.summary.closing_records==8 and .summary.limit_down==3 and .summary.touched==null
 and .items[0].classification=="limit_down" and .items[0].consecutive_boards==6
 and all(.items[];.seal_amount_cny==null and .limit_down_price==null)' "$tmp/out" >/dev/null
printf '%s' '{}' >"$tmp/empty"
run "$tmp/empty"
jq -e '.items==[] and .summary.scanned==0 and .as_of==null' "$tmp/out" >/dev/null
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18796 >"$tmp/server.log" 2>&1 &
pid=$!; attempt=0; base=http://127.0.0.1:18796
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
test "$(curl --noproxy '*' --silent --show-error --max-time 5 -o "$tmp/out" -w '%{http_code}' "$base/api/v1/limit-up")" = 503
jq -e '.error.code=="market_key_missing"' "$tmp/out" >/dev/null
test "$(curl --noproxy '*' --silent --show-error --max-time 5 -o "$tmp/out" -w '%{http_code}' "$base/api/v1/limit-up?refresh=maybe")" = 400
test "$(curl --noproxy '*' --silent --show-error --max-time 5 -o "$tmp/out" -w '%{http_code}' "$base/api/v1/limit-up?direction=down")" = 503
test "$(curl --noproxy '*' --silent --show-error --max-time 5 -o "$tmp/out" -w '%{http_code}' "$base/api/v1/limit-up?direction=invalid")" = 400
printf '%s\n' 'PASS: actual limit prices, board differences, touching vs sealed history, decimal bid amount, conflicting identities, stale/future/missing quotes, conservative consecutive-board counts and read-only API.'
