#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ ! -x target/debug/sparkdata-studio ]; then
  cargo build --locked --quiet -p sparkdata-studio
fi
binary=target/debug/sparkdata-studio
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
test "$("$binary" --version)" = "sparkdata-studio $version"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# 测试数据由 jq 生成；日期、数值和预期固定，无外部网络请求。
jq -n '{symbol:"XSHG:600519",name:"黄金样本",asset_class:"equity",adjustment:"raw",generated_at:"2026-09-01T00:00:00Z",bars:[range(60) as $i | {instrument_id:"XSHG:600519",event_time:(("2026-07-01T00:00:00Z"|fromdateiso8601)+86400*$i|todateiso8601),timeframe:"1d",open:"100",high:"101",low:"99",close:"100",volume:"1000",adjustment:"raw",aggregation_source:"provider",suspended:false}]}' >"$tmp/flat.json"
"$binary" analyze "$tmp/flat.json" >"$tmp/flat-out.json"
jq -e '(.dimensions|length)==6 and (.metrics[]|select(.id=="rsi14")|.value)=="50" and (.metrics[]|select(.id=="macd_hist")|.value)=="0" and (.metrics[]|select(.id=="atr14")|.value)=="2" and (.metrics[]|select(.id=="boll_upper")|.value)=="100" and (.metrics[]|select(.id=="sma20")|.value)=="100" and .evidence_summary.input_group_count==2 and .evidence_summary.available_dimensions==3' "$tmp/flat-out.json" >/dev/null
jq -e 'all(.dimensions[3:][]; .coverage=="0" and .status=="unavailable" and all(.signals[];.value==null)) and .dimensions[0].source_groups==.dimensions[1].source_groups and .editorial.can_submit_orders==false' "$tmp/flat-out.json" >/dev/null

jq '.bars |= to_entries | .bars |= map(.key as $i | .value | .open=((100+$i)|tostring) | .close=.open | .high=((101+$i)|tostring) | .low=((99+$i)|tostring))' "$tmp/flat.json" >"$tmp/up.json"
"$binary" analyze "$tmp/up.json" >"$tmp/up-out.json"
jq -e '(.metrics[]|select(.id=="rsi14")|.value)=="100" and (.metrics[]|select(.id=="sma20")|.value)=="149.5" and (.metrics[]|select(.id=="ema20")|.value)=="149.5" and (.metrics[]|select(.id=="obv_change20")|.value)=="20000" and .dimensions[0].status=="supportive"' "$tmp/up-out.json" >/dev/null

jq '.bars |= to_entries | .bars |= map(.key as $i | .value | .open=((200-$i)|tostring) | .close=.open | .high=((201-$i)|tostring) | .low=((199-$i)|tostring))' "$tmp/flat.json" >"$tmp/down.json"
"$binary" analyze "$tmp/down.json" >"$tmp/down-out.json"
jq -e '(.metrics[]|select(.id=="rsi14")|.value)=="0" and .dimensions[0].status=="adverse"' "$tmp/down-out.json" >/dev/null

for mutation in '.bars[1].event_time=.bars[0].event_time' '.bars[0].low="999"' '.bars[0].volume="-1"' '.bars[0].adjustment="forward"' '.bars[-1].event_time="2028-01-01T00:00:00Z"' '.symbol="../../secrets"' '.asset_class="unknown"' '.asset_class="etf" | .adjustment="forward"'; do
  jq "$mutation" "$tmp/flat.json" >"$tmp/bad.json"
  if "$binary" analyze "$tmp/bad.json" >"$tmp/ignored" 2>"$tmp/error"; then printf '%s\n' 'FAIL: invalid data accepted' >&2; exit 1; fi
done

if "$binary" --trade >"$tmp/out" 2>"$tmp/err"; then exit 1; else test "$?" -eq 2; fi
git check-ignore target/tests/secrets/llm-api-key .env.local >/dev/null
printf '%s\n' 'PASS: version parity, golden indicators, missing/zero data, and invalid input rejection.'
