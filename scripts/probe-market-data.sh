#!/bin/sh
# 显式运行的线上只读验收；仅验证 SparkData 开放行情接口，不调用模型接口。
set -eu
umask 077
cd "$(dirname "$0")/.."
app_home="${SPARKDATA_STUDIO_HOME:-$HOME/.sparkdata-studio}"
if [ -f "$app_home/config/env" ]; then
  set -a
  . "$app_home/config/env"
  set +a
fi
base=${SPARKDATA_BASE_URL:-https://spark-data.cn}
key_file=${SPARKDATA_API_KEY_FILE:-$app_home/config/secrets/sparkdata-api-key}
if [ "$base" != 'https://spark-data.cn' ]; then
  printf '%s\n' 'Refused: update the verified origin before sending a credential.' >&2; exit 2
fi
test -s "$key_file"
mkdir -p target
chmod 700 target
tmp=$(mktemp -d target/probe.XXXXXX)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
key=$(cat "$key_file")
case "$key" in spk_*) ;; *) printf '%s\n' 'Invalid data key format.' >&2; exit 2;; esac
case "$key" in *[!A-Za-z0-9_]*) printf '%s\n' 'Invalid data key characters.' >&2; exit 2;; esac
printf 'Authorization: Bearer %s\n' "$key" >"$tmp/headers"
unset key
curl --noproxy '*' --silent --show-error --fail --max-time 20 --header @"$tmp/headers" \
  "$base/v1/instruments/XSHG:510300" >"$tmp/instrument"
jq -e '.data.instrument_id == "XSHG:510300" and .data.asset_class == "etf" and .meta.source == "sparkdata-market-data"' "$tmp/instrument" >/dev/null
curl --noproxy '*' --silent --show-error --fail --max-time 20 --header @"$tmp/headers" \
  "$base/v1/market-data/quotes/latest?symbols=XSHG%3A510300" >"$tmp/quote"
jq -e '(.data | length) == 1 and .data[0].instrument_id == "XSHG:510300" and (.data[0].last_price | type) == "string"' "$tmp/quote" >/dev/null
jq '{source:.meta.source,request_id:.meta.request_id,generated_at:.meta.generated_at,cache_status:.meta.cache_status,event_time:.data[0].event_time,trade_status:.data[0].trade_status,instrument_id:.data[0].instrument_id}' "$tmp/quote"
printf '%s\n' 'PASS: online market identity and snapshot. No model endpoint called.'
