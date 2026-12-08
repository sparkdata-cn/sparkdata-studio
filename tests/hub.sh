#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
pid=
cleanup(){ if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
cat >"$tmp/quotes.json" <<'JSON'
{"data":[{"instrument_id":"XSHG:600519","last_price":"100.01","change_percent":"0","event_time":"2026-10-15T07:00:00Z","trade_status":"交易结束"},{"instrument_id":"XSHE:000001","last_price":"0","change_percent":null,"event_time":"2026-10-15T07:00:00Z"}],"meta":{"request_id":"synthetic-quote","generated_at":"2026-10-15T08:00:00Z"}}
JSON
"$binary" hub-quotes "$tmp/quotes.json" XSHG:600519,XSHE:000001,XSHG:510300 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.items[0].last_price=="100.01" and .items[0].change_percent=="0" and .items[0].status=="available" and .items[1].last_price==null and .items[1].status=="unavailable" and .items[2].last_price==null and .items[2].event_time==null' "$tmp/out" >/dev/null
"$binary" hub-quotes "$tmp/quotes.json" XSHG:600519 2026-11-15T08:00:00Z >"$tmp/out"
jq -e '.items[0].status=="stale"' "$tmp/out" >/dev/null
"$binary" hub-quotes "$tmp/quotes.json" XSHG:600519 2026-10-14T08:00:00Z >"$tmp/out"
jq -e '.items[0].status=="invalid_time"' "$tmp/out" >/dev/null
cat >"$tmp/breadth.json" <<'JSON'
{"data":{"payload":{"raw":{"data":{"data":{"rows":[{"secuMarketCode":"SH","tradetime":"2026-10-15","upCount":2,"downCount":3,"flatCount":0,"uplimitCount":0,"downlimitCount":1},{"secuMarketCode":"SZ","tradetime":"2026-10-15","upCount":4,"downCount":2,"flatCount":1,"uplimitCount":1,"downlimitCount":0},{"secuMarketCode":"SH","tradetime":"2026-10-14","upCount":9999},{"secuMarketCode":"ALL","tradetime":"2026-10-16","upCount":99999}]}}}},"meta":{"request_id":"synthetic-breadth"}}}
JSON
printf '%s' '{"data":{"payload":{"raw":{"data":{"data":{"rows":[{"enddate":"2026-10-14","hsjamount":"10.1"},{"enddate":"2026-10-15","hsjamount":"20.01"}]}}}}}}' >"$tmp/turnover.json"
printf '%s' '{"data":{"payload":{"raw":{"data":{"data":{"rows":[{"prodCode":"TEST","prodName":"合成板块","pxChangeRate":"0","marketDate":"20261015","memberCount":2}]}}}}}}' >"$tmp/sectors.json"
"$binary" hub-overview "$tmp/breadth.json" "$tmp/turnover.json" "$tmp/sectors.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.breadth.status=="available" and .breadth.rising=="6" and .breadth.falling=="5" and .breadth.flat=="1" and .breadth.limit_up=="1" and .breadth.as_of=="2026-10-15" and .turnover.value=="20.01" and .turnover.unit=="亿元" and .sectors[0].change_percent=="0" and .sectors[0].as_of=="2026-10-15"' "$tmp/out" >/dev/null
jq 'del(.data.payload.raw.data.data.rows[1].upCount)' "$tmp/breadth.json" >"$tmp/missing"
"$binary" hub-overview "$tmp/missing" "$tmp/turnover.json" "$tmp/sectors.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.breadth.status=="partial" and .breadth.rising==null' "$tmp/out" >/dev/null
jq '.data.payload.raw.data.data.rows += [.data.payload.raw.data.data.rows[0]|.upCount=7]' "$tmp/breadth.json" >"$tmp/conflict"
"$binary" hub-overview "$tmp/conflict" "$tmp/turnover.json" "$tmp/sectors.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.breadth.status=="partial" and .breadth.rising=="4" and .breadth.conflicting_markets==["SH"]' "$tmp/out" >/dev/null
printf '%s' null >"$tmp/null"
"$binary" hub-overview "$tmp/null" "$tmp/null" "$tmp/null" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.breadth.rising==null and .turnover.value==null and .sectors==[]' "$tmp/out" >/dev/null
for sample in stale future; do
  if [ "$sample" = stale ]; then day=2000-01-01; compact=20000101; expected=stale; else day=2099-01-01; compact=20990101; expected=invalid_time; fi
  jq --arg day "$day" '.data.payload.raw.data.data.rows |= map(.tradetime=$day)' "$tmp/breadth.json" >"$tmp/dated-breadth"
  jq --arg day "$day" '.data.payload.raw.data.data.rows |= map(.enddate=$day)' "$tmp/turnover.json" >"$tmp/dated-turnover"
  jq --arg day "$compact" '.data.payload.raw.data.data.rows |= map(.marketDate=$day)' "$tmp/sectors.json" >"$tmp/dated-sectors"
  "$binary" hub-overview "$tmp/dated-breadth" "$tmp/dated-turnover" "$tmp/dated-sectors" 2026-10-15T08:00:00Z >"$tmp/out"
  jq -e --arg expected "$expected" '.breadth.status==$expected and .turnover.status==$expected and .sectors[0].status==$expected' "$tmp/out" >/dev/null
done
jq '.data.payload.raw.data.data.rows |= map(.hsjamount="-7")' "$tmp/turnover.json" >"$tmp/negative"
"$binary" hub-overview "$tmp/breadth.json" "$tmp/negative" "$tmp/sectors.json" 2026-10-15T08:00:00Z >"$tmp/out"
jq -e '.turnover.value==null and .turnover.status=="unavailable"' "$tmp/out" >/dev/null
printf '%s' '[{"stockcode":"600519","stockname":"合成甲"},{"stockcode":"000001.SZ","stockname":"合成乙"},{"stockcode":"600519","stockname":"重复"},{"stockcode":"bad"}]' >"$tmp/members"
"$binary" hub-members "$tmp/members" >"$tmp/out"
jq -e '.==[["XSHG:600519","合成甲"],["XSHE:000001","合成乙"]]' "$tmp/out" >/dev/null
# 同名行业必须带分类代码，不把证券Ⅱ的中信分类混入申万板块。
"$binary" sector-query 490100.XBHS 证券Ⅱ | jq -e '.sector_code=="38-2-490100" and .operation=="IndustrySectorConstituentRank"' >/dev/null
"$binary" sector-query 480200.XBHS 国有大型银行Ⅱ | jq -e '.sector_code=="38-2-480200"' >/dev/null
"$binary" sector-query R85000.XBHS 新闻和出版业 | jq -e '.sector_code=="22-2-R85"' >/dev/null
"$binary" sector-query GN2161.XBHS 26三季报预增 | jq -e '.operation=="ConceptSectorConstituentRank" and .sector_code=="26三季报预增"' >/dev/null
"$binary" sector-query 003711.XBHS 券商 | jq -e '.operation=="ConceptSectorConstituentRank" and .sector_code=="15020004"' >/dev/null
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18791 >"$tmp/server.log" 2>&1 &
pid=$!; attempt=0; base=http://127.0.0.1:18791
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
request(){ curl --noproxy '*' --silent --show-error --max-time 5 -o "$tmp/out" -w '%{http_code}' "$@"; }
test "$(request "$base/api/v1/hub/quotes?symbols=bad")" = 400
test "$(request "$base/api/v1/hub/quotes?symbols=XSHG:600519,XSHG:600519")" = 400
test "$(request "$base/api/v1/hub/quotes")" = 503
test "$(request "$base/api/v1/hub/overview")" = 200
jq -e '.indices==[] and .watchlist==[] and (.warnings|length)>=5 and .breadth.rising==null' "$tmp/out" >/dev/null
# 默认兼容涨幅榜；跌幅必须重新向数据源按升序取前 12，不能复用涨幅榜缓存。
jq -e '.sector_order=="gain" and .sector_ranking.order=="gain" and .sector_ranking.parameters=={sectorSortingField:"涨跌幅",fieldSortingMethod:"降序",pageNo:1,pageSize:12} and .cache_hit==false' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/hub/overview?sector_order=loss")" = 200
jq -e '.sector_order=="loss" and .sector_ranking.order=="loss" and .sector_ranking.parameters.fieldSortingMethod=="升序" and .sector_ranking.limit==12 and .sector_ranking.returned==0 and .cache_hit==false' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/hub/overview?sector_order=gain")" = 200
jq -e '.sector_order=="gain" and .sector_ranking.parameters.fieldSortingMethod=="降序" and .cache_hit==true' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/hub/overview?sector_order=loss")" = 200
jq -e '.sector_order=="loss" and .cache_hit==true' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/hub/overview?sector_order=loss&refresh=true")" = 200
jq -e '.sector_order=="loss" and .sector_ranking.parameters.fieldSortingMethod=="升序" and .cache_hit==false' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/hub/overview")" = 200
jq -e '.sector_order=="gain" and .cache_hit==true' "$tmp/out" >/dev/null
for query in 'sector_order=name' 'sector_order=desc' 'sector_order=GAIN' 'unexpected=true'; do
  test "$(request "$base/api/v1/hub/overview?$query")" = 400
done
test "$(request "$base/api/v1/industries")" = 200
jq -e '(.items|length)==20 and all(.items[];(.stages|length)==5)' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/industries/not-a-theme")" = 400
test "$(request "$base/api/v1/hub/watch-snapshots")" = 200
jq -e '.items==[]' "$tmp/out" >/dev/null
test "$(request -H 'Content-Type: application/json' -d '{"symbols":[]}' "$base/api/v1/hub/watch-snapshots")" = 400
test "$(request -H 'Content-Type: application/json' -d '{"symbols":["XSHG:600519"]}' "$base/api/v1/hub/watch-snapshots")" = 503
printf '%s' '{broken' >"$tmp/data/watchlist.json"
test "$(request "$base/api/v1/hub/overview")" = 503
jq -e '.error.code=="invalid_stored_data"' "$tmp/out" >/dev/null
printf '%s' '{"items":[{"symbol":"bad","name":"损坏条目"}]}' >"$tmp/data/watchlist.json"
test "$(request "$base/api/v1/hub/quotes")" = 503
jq -e '.error.code=="invalid_watchlist"' "$tmp/out" >/dev/null
printf '%s\n' 'PASS: quote quality/time, exact-date breadth, duplicate conflicts, decimal turnover, missing values, overview partial failures, navigation catalogs and snapshot boundaries.'
