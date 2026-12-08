#!/bin/sh
# 显式授权的独立模型验收，仅发送仓库内合成图片，使用临时账本。
set -eu
cd "$(dirname "$0")/.."
if [ "${RUN_LIVE_MODEL:-0}" != 1 ]; then printf '%s\n' 'SKIP: set RUN_LIVE_MODEL=1 to recognize synthetic images.'; exit 0; fi
cargo build --offline --locked --quiet
root=$(pwd)
tmp=$(mktemp -d)
server_pid=
cleanup(){ if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -r "$tmp"; }
trap cleanup EXIT HUP INT TERM
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" "$root/target/debug/sparkdata-studio" serve --bind 127.0.0.1:18898 >"$tmp/server.log" 2>&1 &
server_pid=$!
i=0
until curl --noproxy '*' -fsS http://127.0.0.1:18898/api/v1/status >"$tmp/status" 2>/dev/null; do i=$((i+1)); test "$i" -lt 50; sleep .1; done
post(){ curl --noproxy '*' -fsS --max-time 105 -H 'Content-Type: application/json' --data-binary @"$1" "http://127.0.0.1:18898/api/v1/portfolio$2"; }
for fixture in complete missing-fee; do
 base64 < "tests/fixtures/trade-images/$fixture.png" | tr -d '\n' >"$tmp/base64"
 jq -n --rawfile image "$tmp/base64" '{account:"合成图片验收",image_base64:$image}' >"$tmp/upload"
 post "$tmp/upload" /images >"$tmp/$fixture"
 if [ "$fixture" = complete ]; then
  jq -e '.status=="saved" and .rows[0].symbol=="XSHG:600519" and .rows[0].date=="2026-10-12" and (.rows[0].fee|tonumber)==5 and (.rows[0].shares|tonumber)==100 and (.rows[0].price|tonumber)==10.5 and .rows[1].type=="sell" and (.rows[1].shares|tonumber)==20 and (.rows[1].price|tonumber)==11 and (.rows[1].fee|tonumber)==2 and (.provider_request_id|length)>0 and .usage.prompt_tokens_details.image_tokens>0' "$tmp/$fixture" >/dev/null
  post "$tmp/upload" /images >"$tmp/retry"
  jq -e --slurpfile first "$tmp/$fixture" '.id==$first[0].id and .provider_request_id==$first[0].provider_request_id' "$tmp/retry" >/dev/null
 else
  jq -e '.status=="pending" and .rows[0].fee==null and .saved_trade_ids==[]' "$tmp/$fixture" >/dev/null
 fi
 jq '{status,provider_request_id,model,usage}' "$tmp/$fixture"
done
curl --noproxy '*' -fsS http://127.0.0.1:18898/api/v1/portfolio | jq -e '(.trades|length)==2 and .holdings[0].shares=="80" and .holdings[0].cost_total=="844" and .summary.realized_pnl=="7" and .summary.fees=="7"' >/dev/null
printf '%s\n' 'PASS: live image recognition, direct save, retry deduplication and missing-fee draft; only synthetic images sent.'
