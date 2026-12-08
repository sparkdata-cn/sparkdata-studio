#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);trap 'rm -rf "$tmp"' EXIT HUP INT TERM
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key-one" LLM_API_KEY_FILE="$tmp/no-model"
printf 'synthetic-one' >"$tmp/key-one";printf 'synthetic-two' >"$tmp/key-two"
jq -n '{key:"quotes-one",parallel:16,ttl:30,delay_ms:100,body:{data:[{instrument_id:"XSHG:600519",last_price:"10",event_time:"2026-10-15T07:00:00Z"}],meta:{quality:"stale",request_id:"synthetic-request"}}}' >"$tmp/case"
"$binary" data-runtime-probe "$tmp/case" >"$tmp/cold"
jq -e '.network_calls==1 and (.results|length)==16 and all(.results[];.ok and .value.meta.quality=="stale" and .value.meta.request_id=="synthetic-request" and .value.local_data.acquired_at!=null) and ([.results[]|select(.value.local_data.cache_hit==false)]|length)==1' "$tmp/cold" >/dev/null
"$binary" data-runtime-probe "$tmp/case" >"$tmp/warm"
jq -e '.network_calls==0 and all(.results[];.value.local_data.cache_hit)' "$tmp/warm" >/dev/null
jq -e --slurpfile cold "$tmp/cold" '.results[0].value.meta.app_acquisition==$cold[0].results[0].value.meta.app_acquisition' "$tmp/warm" >/dev/null
SPARKDATA_API_KEY_FILE="$tmp/key-two" "$binary" data-runtime-probe "$tmp/case" >"$tmp/isolated"
jq -e '.network_calls==1' "$tmp/isolated" >/dev/null
jq '.key="expires"|.ttl=1|.parallel=1' "$tmp/case" >"$tmp/expiry"
"$binary" data-runtime-probe "$tmp/expiry" >/dev/null;sleep 1.1
"$binary" data-runtime-probe "$tmp/expiry" | jq -e '.network_calls==1' >/dev/null
jq '.key="unknown-outcome"|.fail_status=503|.parallel=12' "$tmp/case" >"$tmp/fail"
"$binary" data-runtime-probe "$tmp/fail" | jq -e '.network_calls==1 and all(.results[];.ok==false)' >/dev/null
jq '.key="limited"|.fail_status=429|.retry_after=2' "$tmp/case" >"$tmp/limited"
"$binary" data-runtime-probe "$tmp/limited" | jq -e '.network_calls==1 and all(.results[];.ok==false)' >/dev/null
jq '.key="another-operation"' "$tmp/case" >"$tmp/another"
"$binary" data-runtime-probe "$tmp/another" | jq -e '.network_calls==0 and all(.results[];.ok==false)' >/dev/null
sleep 2.1
"$binary" data-runtime-probe "$tmp/another" | jq -e '.network_calls==1' >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'PRAGMA journal_mode;')" = wal
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'PRAGMA integrity_check;')" = ok
test "$(stat -f '%Lp' "$tmp/data/runtime.sqlite3" 2>/dev/null || stat -c '%a' "$tmp/data/runtime.sqlite3")" = 600
jq '.key="empty-result"|.parallel=1|.body.data=[]' "$tmp/case" >"$tmp/empty-case"
"$binary" data-runtime-probe "$tmp/empty-case" >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" "select last_status from observations where dataset='quotes' order by last_success desc limit 1;")" = empty
# 仅缓存自动淘汰；保留报告/凭证的文件不参与缓存清理。
sqlite3 "$tmp/data/runtime.sqlite3" "WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<520) INSERT INTO cache SELECT 'fixture','item'||i,'quotes','{}','unused',0,0,2 FROM n;"
jq '.key="eviction"|.parallel=1' "$tmp/case" >"$tmp/evict"
"$binary" data-runtime-probe "$tmp/evict" >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from cache;')" -le 512
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE cache SET body='{}' WHERE created>0;"
"$binary" data-runtime-probe "$tmp/evict" | jq -e '.network_calls==0 and .results[0].code=="cache_corrupt"' >/dev/null
jq -n --slurpfile cold "$tmp/cold" --slurpfile warm "$tmp/warm" '{cold_micros:$cold[0].elapsed_micros,warm_micros:$warm[0].elapsed_micros,concurrent_requests:16,cold_source_calls:$cold[0].network_calls,warm_source_calls:$warm[0].network_calls}'
# 请求范围检查与实际质量分开，不把日线条数当作交易日覆盖。
jq -n '{path:"/v1/market-data/quotes/latest",query:{symbols:"XSHG:600519,XSHE:000001"},response:{data:[{instrument_id:"XSHG:600519"}]}}' >"$tmp/scope"
"$binary" data-coverage "$tmp/scope" | jq -e '.status=="partial" and .requested_count==2 and .missing_symbols==["XSHE:000001"]' >/dev/null
jq '.response.data += [{instrument_id:"XSHE:000001"}]' "$tmp/scope" >"$tmp/full"
"$binary" data-coverage "$tmp/full" | jq -e '.status=="received_requested_rows"' >/dev/null
jq '.response.data += [.response.data[0]]' "$tmp/full" >"$tmp/duplicate"
if "$binary" data-coverage "$tmp/duplicate" >/dev/null 2>&1;then exit 1;fi
jq '.response.data[0].instrument_id="OTHER"' "$tmp/full" >"$tmp/wrong"
if "$binary" data-coverage "$tmp/wrong" >/dev/null 2>&1;then exit 1;fi
jq -n '{path:"/v1/market-data/bars",query:{symbols:"XSHG:600519",start:"2026-10-01T00:00:00Z",end:"2026-10-15T00:00:00Z"},response:{data:[{instrument_id:"XSHG:600519",event_time:"2026-10-14T00:00:00Z"}]}}' >"$tmp/bars"
"$binary" data-coverage "$tmp/bars" | jq -e '.status=="observed_only" and .observed_rows==1' >/dev/null
jq '.response.data[0].event_time="2026-10-15T00:00:00Z"' "$tmp/bars" >"$tmp/end"
if "$binary" data-coverage "$tmp/end" >/dev/null 2>&1;then exit 1;fi
# 收盘报价不能把收盘前缓存的当日日线变成已完成日线；昨日收盘也不证明今日收盘。
jq -n '{quote:{event_time:"2026-10-16T07:00:00Z",trade_status:"交易结束"},bars:{data:[{event_time:"2026-10-16T00:00:00Z"}],local_data:{acquired_at:"2026-10-16T06:59:00Z"}}}' >"$tmp/close"
"$binary" bar-cache-policy "$tmp/close" 2026-10-16T07:01:00Z | jq -e '.closed_today and .refresh_after!=null' >/dev/null
jq '.bars.local_data.acquired_at="2026-10-16T07:01:00Z"' "$tmp/close" >"$tmp/closed"
"$binary" bar-cache-policy "$tmp/closed" 2026-10-16T07:01:00Z | jq -e '.closed_today and .refresh_after==null' >/dev/null
jq '.quote.event_time="2026-10-15T07:00:00Z"' "$tmp/close" >"$tmp/yesterday"
"$binary" bar-cache-policy "$tmp/yesterday" 2026-10-16T01:00:00Z | jq -e '.closed_today==false' >/dev/null
printf '%s\n' 'PASS: persistent bounded cache, concurrent coalescing, credential partition, expiry, source cooldown, no ambiguous retries, provenance preservation, WAL and tamper rejection.'
