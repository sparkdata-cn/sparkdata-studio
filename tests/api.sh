#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
root=$(pwd)
tmp=$(mktemp -d)
server_pid=
cleanup() { if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market-key" LLM_API_KEY_FILE="$tmp/no-model-key" \
  "$root/target/debug/sparkdata-studio" serve --bind 127.0.0.1:18787 >"$tmp/server.log" 2>&1 &
server_pid=$!
base=http://127.0.0.1:18787
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do
  attempt=$((attempt+1)); if [ "$attempt" -ge 50 ]; then cat "$tmp/server.log"; exit 1; fi
  sleep 0.1
done
jq -e '.market.configured==false and .model.configured==false and .trading_enabled==false' "$tmp/status" >/dev/null
request() { curl --noproxy '*' --silent --show-error --max-time 5 --output "$tmp/response" --write-out '%{http_code}' "$@"; }
test "$(request -H 'Host: evil.example' "$base/api/v1/status")" = 403
test "$(request -H 'Origin: https://evil.example' "$base/api/v1/status")" = 403
test "$(request -H 'Sec-Fetch-Site: cross-site' "$base/api/v1/status")" = 403
test "$(request "$base/api/v1/analysis?symbol=bad")" = 400
test "$(request "$base/api/v1/analysis?symbol=XSHG%3A600519")" = 503
jq -e '.error.code=="market_key_missing"' "$tmp/response" >/dev/null
test "$(request -X PUT -H 'Content-Type: application/json' -d '{"items":[]}' "$base/api/v1/watchlist")" = 400
test "$(request -X PUT -H 'Content-Type: application/json' -d '{"items":[{"symbol":"XSHG:510300","name":"测试ETF"}]}' "$base/api/v1/watchlist")" = 200
test "$(request "$base/api/v1/watchlist")" = 200
jq -e '.items[0].name=="测试ETF" and (.items|length)==1' "$tmp/response" >/dev/null
cmp "$tmp/response" "$tmp/data/watchlist.json" >/dev/null 2>&1 || jq -e '.items[0].name=="测试ETF"' "$tmp/data/watchlist.json" >/dev/null
test "$(request "$base/api/v1/snapshots/not-an-id")" = 400
test "$(request "$base/api/v1/snapshots/00000000000000000000000000000000")" = 404
test "$(request "$base/.env.local")" = 404
test "$(request -X POST -H 'Content-Type: application/json' -d '{"snapshot_id":"bad","question":"test"}' "$base/api/v1/research")" = 400
jq -n '{symbol:"XSHG:600519",name:"HTTP测试",asset_class:"equity",adjustment:"raw",generated_at:"2026-09-01T00:00:00Z",bars:[range(60) as $i|{instrument_id:"XSHG:600519",event_time:(("2026-07-01T00:00:00Z"|fromdateiso8601)+86400*$i|todateiso8601),timeframe:"1d",open:"100",high:"101",low:"99",close:"100",volume:"1000",adjustment:"raw",aggregation_source:"provider"}]}' >"$tmp/input.json"
"$root/target/debug/sparkdata-studio" analyze "$tmp/input.json" >"$tmp/snapshot.json"
id=$(jq -r '.snapshot_id' "$tmp/snapshot.json")
cp "$tmp/snapshot.json" "$tmp/data/snapshots/$id.json"
test "$(request "$base/api/v1/snapshots/$id")" = 200
jq -e '.dimensions|length==6' "$tmp/response" >/dev/null
jq -n --arg id "$id" '{snapshot_id:$id,question:"核验固定快照"}' >"$tmp/research.json"
test "$(request -X POST -H 'Content-Type: application/json' --data-binary @"$tmp/research.json" "$base/api/v1/research")" = 503
jq -e '.error.code=="model_key_missing"' "$tmp/response" >/dev/null
# 重启后仍能读取自选和固定快照。
kill "$server_pid"; wait "$server_pid" 2>/dev/null || true; server_pid=
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market-key" LLM_API_KEY_FILE="$tmp/no-model-key" \
  "$root/target/debug/sparkdata-studio" serve --bind 127.0.0.1:18787 >"$tmp/server.log" 2>&1 &
server_pid=$!
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >/dev/null; do
  attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1
done
test "$(request "$base/api/v1/watchlist")" = 200
jq -e '.items[0].name=="测试ETF"' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/snapshots")" = 200
jq -e '.items|length==1' "$tmp/response" >/dev/null
printf '%s\n' 'PASS: local API boundary, errors, credential absence, watchlist/snapshot persistence. No external data/model requests.'
