#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary=target/debug/sparkdata-studio
version=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
test "$("$binary" --version)" = "sparkdata-studio $version"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
# 测试数据由jq生成；日期、数值和预期固定，无线上请求。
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
for n in 14 15 33 34; do
  jq --argjson n "$n" '.bars=.bars[:$n] | .generated_at=.bars[-1].event_time' "$tmp/up.json" >"$tmp/warm.json"
  "$binary" analyze "$tmp/warm.json" >"$tmp/warm-out.json"
  if [ "$n" -eq 14 ]; then jq -e '(.metrics[]|select(.id=="rsi14")|.value)==null' "$tmp/warm-out.json" >/dev/null; fi
  if [ "$n" -eq 15 ]; then jq -e '(.metrics[]|select(.id=="rsi14")|.value)=="100"' "$tmp/warm-out.json" >/dev/null; fi
  if [ "$n" -eq 33 ]; then jq -e '(.metrics[]|select(.id=="macd_hist")|.value)==null' "$tmp/warm-out.json" >/dev/null; fi
  if [ "$n" -eq 34 ]; then jq -e '(.metrics[]|select(.id=="macd_hist")|.value)!=null' "$tmp/warm-out.json" >/dev/null; fi
done
jq '.bars[].volume="0"' "$tmp/flat.json" >"$tmp/zero.json"
"$binary" analyze "$tmp/zero.json" >"$tmp/zero-out.json"
jq -e '(.metrics[]|select(.id=="volume_ratio20")|.value)==null and .dimensions[2].coverage=="0.5"' "$tmp/zero-out.json" >/dev/null
jq '.bars |= to_entries | .bars |= map(.key as $i | .value | .open=((if $i<55 then 100+$i else 135 end)|tostring) | .close=.open | .high=((.open|tonumber)+1|tostring) | .low=((.open|tonumber)-1|tostring))' "$tmp/flat.json" >"$tmp/conflict.json"
"$binary" analyze "$tmp/conflict.json" >"$tmp/conflict-out.json"
jq -e '.dimensions[0].status=="mixed" and (.dimensions[0].conflicts|length)>0' "$tmp/conflict-out.json" >/dev/null
jq '.generated_at="2027-01-01T00:00:00Z"' "$tmp/up.json" >"$tmp/stale.json"
"$binary" analyze "$tmp/stale.json" >"$tmp/stale-out.json"
jq -e '.quality=="stale" and .evidence_summary.available_dimensions==0' "$tmp/stale-out.json" >/dev/null
jq '.bars[-1].suspended=true' "$tmp/flat.json" >"$tmp/suspended.json"
"$binary" analyze "$tmp/suspended.json" >"$tmp/suspended-out.json"
jq -e '.bars_count==59 and (.warnings|any(contains("停牌")))' "$tmp/suspended-out.json" >/dev/null
jq '.bars=[]' "$tmp/flat.json" >"$tmp/empty.json"
"$binary" analyze "$tmp/empty.json" >"$tmp/empty-out.json"
jq -e '.bars_count==0 and .as_of==null and .evidence_summary.available_dimensions==0' "$tmp/empty-out.json" >/dev/null
# 明确拒绝数据污染与未来数据，不排序后悄悄吞掉问题。
for mutation in '.bars[1].event_time=.bars[0].event_time' '.bars[0].low="999"' '.bars[0].volume="-1"' '.bars[0].adjustment="forward"' '.bars[-1].event_time="2028-01-01T00:00:00Z"' '.symbol="../../secrets"' '.asset_class="unknown"' '.asset_class="etf" | .adjustment="forward"'; do
  jq "$mutation" "$tmp/flat.json" >"$tmp/bad.json"
  if "$binary" analyze "$tmp/bad.json" >"$tmp/ignored" 2>"$tmp/error"; then printf '%s\n' 'FAIL: invalid data accepted' >&2; exit 1; fi
done
jq -n '{title:"有依据的样例",summary:"固定样本保持平价",claims:[{text:"RSI14为50",kind:"fact",evidence_ids:["metric:rsi14"]}],counter_view:"恒定样本不代表市场",missing_data:["财务"],editorial:"文化解释示例"}' >"$tmp/report.json"
"$binary" validate-report "$tmp/report.json" "$tmp/flat-out.json"
jq '.claims[0].evidence_ids=["invented"]' "$tmp/report.json" >"$tmp/bad-report.json"
if "$binary" validate-report "$tmp/bad-report.json" "$tmp/flat-out.json" 2>"$tmp/error"; then exit 1; fi
grep -Fx model_evidence_invalid "$tmp/error" >/dev/null
if "$binary" --trade >"$tmp/out" 2>"$tmp/err"; then exit 1; else test "$?" -eq 2; fi
git check-ignore target/tests/secrets/llm-api-key .env.local >/dev/null
printf '%s\n' 'PASS: golden indicators, warmup, missing/stale/zero data, evidence lineage, conflicts, invalid input and report references.'
