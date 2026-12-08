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
# 完全合成数据，不连接市场或模型。
cat >"$tmp/snapshot.json" <<'JSON'
{"snapshot_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","symbol":"XSHG:600519","name":"合成样本","asset_class":"equity","adjustment":"raw","quality":"available","as_of":"2026-10-12T00:00:00Z","generated_at":"2026-10-12T08:00:00Z","metrics":[{"id":"rsi14","value":"50","status":"available","evidence_ids":["metric:rsi14"]},{"id":"price_ma20","value":"0","status":"available","evidence_ids":["metric:price_ma20"]},{"id":"roc20","value":null,"status":"insufficient_history","evidence_ids":[]}],"series":[{"time":"2026-10-12T00:00:00Z","close":"10","rsi14":"40","macd_hist":"0"},{"time":"2026-10-13T00:00:00Z","close":"20","rsi14":"50","macd_hist":"0.2"},{"time":"2026-10-14T00:00:00Z","close":"30","rsi14":"60","macd_hist":"0.3"}],"evidence":[{"evidence_id":"metric:rsi14","value":"50"}],"dimensions":[],"conflicts":[],"warnings":[],"evidence_summary":{}}
JSON
printf '%s' '[{"metric":"price_ma20","min":"0","max":"0"},{"metric":"rsi14","min":"40","max":"60"}]' >"$tmp/rules.json"
"$binary" review-check "$tmp/snapshot.json" "$tmp/rules.json" >"$tmp/check.json"
jq -e '.state=="met" and .checks[0].value=="0"' "$tmp/check.json" >/dev/null
printf '%s' '[{"metric":"roc20","min":"0","max":null},{"metric":"rsi14","min":"60","max":null}]' >"$tmp/rules.json"
"$binary" review-check "$tmp/snapshot.json" "$tmp/rules.json" >"$tmp/check.json"
jq -e '.state=="unmet" and .checks[0].state=="missing" and .checks[0].value==null' "$tmp/check.json" >/dev/null
jq '.[1].min="40"' "$tmp/rules.json" >"$tmp/missing-rules.json"
"$binary" review-check "$tmp/snapshot.json" "$tmp/missing-rules.json" >"$tmp/check.json"
jq -e '.state=="missing"' "$tmp/check.json" >/dev/null
for rules in '[]' '[{"metric":"rsi14","min":"70","max":"20"}]' '[{"metric":"rsi14","min":"NaN","max":null}]' '[{"metric":"shell","min":"1","max":null}]'; do
 printf '%s' "$rules" >"$tmp/bad-rules.json"
 if "$binary" review-check "$tmp/snapshot.json" "$tmp/bad-rules.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
cat >"$tmp/record.json" <<'JSON'
{"input":{"id":"11111111111111111111111111111111","snapshot_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","target_date":"2026-10-13","rule":{"metric":"close","min":"15","max":"25"},"reason":"合成验证"},"symbol":"XSHG:600519","name":"合成样本","created_at":"2026-10-12T08:00:00Z","status":"pending","outcome":null}
JSON
jq '.generated_at="2026-10-14T08:00:00Z"' "$tmp/snapshot.json" >"$tmp/result-snapshot.json"
"$binary" review-evaluate "$tmp/record.json" "$tmp/snapshot.json" '2026-10-13T07:09:59Z' >"$tmp/eval.json"
jq -e '.state=="not_due"' "$tmp/eval.json" >/dev/null
"$binary" review-evaluate "$tmp/record.json" "$tmp/result-snapshot.json" '2026-10-14T08:00:00Z' >"$tmp/eval.json"
jq -e '.state=="met" and .value=="20" and .basis.event_time=="2026-10-13T00:00:00Z"' "$tmp/eval.json" >/dev/null
jq '.series|=map(select(.time!="2026-10-13T00:00:00Z"))' "$tmp/result-snapshot.json" >"$tmp/no-target.json"
"$binary" review-evaluate "$tmp/record.json" "$tmp/no-target.json" '2026-10-14T08:00:00Z' >"$tmp/eval.json"
jq -e '.state=="missing" and .value==null' "$tmp/eval.json" >/dev/null
jq '.created_at="2026-10-13T01:15:00Z"' "$tmp/record.json" >"$tmp/late.json"
"$binary" review-evaluate "$tmp/late.json" "$tmp/snapshot.json" '2026-10-14T08:00:00Z' >"$tmp/eval.json"
jq -e '.state=="late"' "$tmp/eval.json" >/dev/null
"$binary" review-evaluate "$tmp/record.json" "$tmp/snapshot.json" '2026-10-14T08:00:00Z' >"$tmp/eval.json"
jq -e '.state=="missing"' "$tmp/eval.json" >/dev/null
"$binary" review-evaluate "$tmp/record.json" "$tmp/result-snapshot.json" '2026-10-13T07:10:00Z' >"$tmp/eval.json"
jq -e '.state=="missing"' "$tmp/eval.json" >/dev/null
jq '.adjustment="forward"' "$tmp/snapshot.json" >"$tmp/forward.json"
"$binary" review-evaluate "$tmp/record.json" "$tmp/forward.json" '2026-10-14T08:00:00Z' >"$tmp/eval.json"
jq -e '.state=="missing"' "$tmp/eval.json" >/dev/null
jq '.journal=[{private_note:"PRIVATE_JOURNAL_SENTINEL",return_pct:"9999"}] | .holdings={quantity:123456}' "$tmp/snapshot.json" >"$tmp/privacy.json"
"$binary" model-context "$tmp/privacy.json" >"$tmp/context.json"
jq -e 'has("journal")|not' "$tmp/context.json" >/dev/null
if grep -q 'PRIVATE_JOURNAL_SENTINEL\|123456\|9999' "$tmp/context.json"; then exit 1; fi
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18788 >"$tmp/server.log" 2>&1 &
server_pid=$!
base=http://127.0.0.1:18788
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
grep -F "listening at http://127.0.0.1:18788" "$tmp/server.log" >/dev/null
cp "$tmp/snapshot.json" "$tmp/data/snapshots/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.json"
request(){ curl --noproxy '*' --silent --show-error --max-time 8 -o "$tmp/response" -w '%{http_code}' "$@"; }
post(){ request -X POST -H 'Content-Type: application/json' --data-binary @"$1" "$base$2"; }
test "$(request "$base/api/v1/review/journal")" = 200
jq -e '.stats.win_rate_percent==null and .stats.average_return_pct==null' "$tmp/response" >/dev/null
printf '%s' '{"symbols":["XSHG:600519"],"rules":[{"metric":"rsi14","min":"40","max":"60"}]}' >"$tmp/candidates.json"
test "$(post "$tmp/candidates.json" /api/v1/candidates)" = 200
jq -e '.items[0].state=="missing" and .items[0].checks[0].value==null' "$tmp/response" >/dev/null
future=$(jq -nr 'now+8*3600+86400 | until((strftime("%u")|tonumber)<6; .+86400) | strftime("%Y-%m-%d")')
today=$(jq -nr 'now+8*3600|strftime("%Y-%m-%d")')
past=$(jq -nr 'now+8*3600-86400|strftime("%Y-%m-%d")')
jq --arg date "$future" '.input | .target_date=$date' "$tmp/record.json" >"$tmp/create.json"
test "$(post "$tmp/create.json" /api/v1/review/conditions)" = 200
test "$(post "$tmp/create.json" /api/v1/review/conditions)" = 200
jq '.reason="different"' "$tmp/create.json" >"$tmp/conflict.json"
test "$(post "$tmp/conflict.json" /api/v1/review/conditions)" = 409
jq --arg date "$past" '.id="22222222222222222222222222222222" | .target_date=$date' "$tmp/create.json" >"$tmp/past.json"
test "$(post "$tmp/past.json" /api/v1/review/conditions)" = 400
test "$(request -X POST "$base/api/v1/review/conditions/evaluate")" = 200
jq -e '.checked==0' "$tmp/response" >/dev/null
test "$(request -X POST "$base/api/v1/review/conditions/11111111111111111111111111111111/cancel")" = 200
jq -e '.status=="canceled"' "$tmp/response" >/dev/null
# 种入隔离测试目录以核验服务端截止锁，不修改真实用户数据。
jq --slurpfile record "$tmp/record.json" '.conditions += [$record[0] | .input.id="33333333333333333333333333333333"]' "$tmp/data/review.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/review.json"
test "$(request -X POST "$base/api/v1/review/conditions/33333333333333333333333333333333/cancel")" = 409
jq -e '.error.code=="condition_locked"' "$tmp/response" >/dev/null
jq --slurpfile record "$tmp/record.json" '.conditions += [range(1;13) as $i | $record[0] | .symbol=("XSHG:"+(600000+$i|tostring)) | .input.id=(("4"*30)+($i|tostring|if length==1 then "0"+. else . end))]' "$tmp/data/review.json" >"$tmp/fair.json"
mv "$tmp/fair.json" "$tmp/data/review.json"
test "$(request -X POST "$base/api/v1/review/conditions/evaluate")" = 200
test "$(request -X POST "$base/api/v1/review/conditions/evaluate")" = 200
jq -e '[.items[]|select(.symbol|startswith("XSHG:6000"))] | length==12 and all(.[];.outcome!=null and .outcome.state=="missing")' "$tmp/response" >/dev/null
for n in 1 2 3 4; do
 case "$n" in 1) value='"10"';; 2) value='"-5"';; 3) value='"0"';; 4) value=null;; esac
 jq -n --arg id "0000000000000000000000000000000$n" --arg date "$today" --argjson value "$value" '{id:$id,symbol:"XSHG:600519",date:$date,return_pct:$value,setup:"测试方法",followed_plan:true,note:"私人测试记录",snapshot_id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}' >"$tmp/journal-$n.json"
 test "$(post "$tmp/journal-$n.json" /api/v1/review/journal)" = 200
done
test "$(post "$tmp/journal-1.json" /api/v1/review/journal)" = 200
test "$(request "$base/api/v1/review/journal")" = 200
jq -e '.stats.count==4 and .stats.covered==3 and .stats.wins==1 and .stats.losses==1 and .stats.flat==1 and .stats.missing==1 and .stats.win_rate_percent=="50" and .stats.average_return_pct=="1.66666667" and .privacy=="local_only_excluded_from_model"' "$tmp/response" >/dev/null
jq '.return_pct="-101" | .id="00000000000000000000000000000009"' "$tmp/journal-1.json" >"$tmp/bad-journal.json"
test "$(post "$tmp/bad-journal.json" /api/v1/review/journal)" = 400
printf '%s' '{"archived":true}' >"$tmp/archive.json"
test "$(post "$tmp/archive.json" /api/v1/review/journal/00000000000000000000000000000001/archive)" = 200
test "$(request "$base/api/v1/review/journal")" = 200
jq -e '.stats.count==3 and .stats.win_rate_percent=="0"' "$tmp/response" >/dev/null
test "$(post "$tmp/archive.json" /api/v1/review/journal/00000000000000000000000000000002/archive)" = 200
test "$(request "$base/api/v1/review/journal")" = 200
jq -e '.stats.win_rate_percent==null and .stats.average_return_pct=="0"' "$tmp/response" >/dev/null
printf '%s' '{"archived":false}' >"$tmp/archive.json"
test "$(post "$tmp/archive.json" /api/v1/review/journal/00000000000000000000000000000002/archive)" = 200
test "$(post "$tmp/archive.json" /api/v1/review/journal/00000000000000000000000000000001/archive)" = 200
printf '%s' '{"hidden":true}' >"$tmp/privacy-mode.json"
test "$(post "$tmp/privacy-mode.json" /api/v1/review/privacy)" = 200
cp "$tmp/data/review.json" "$tmp/before.json"
jq '.id="00000000000000000000000000000008"' "$tmp/journal-1.json" >"$tmp/write-fail.json"
chmod 500 "$tmp/data"
test "$(post "$tmp/write-fail.json" /api/v1/review/journal)" = 503
chmod 700 "$tmp/data"
cmp "$tmp/data/review.json" "$tmp/before.json"
kill "$server_pid"; wait "$server_pid" 2>/dev/null || true; server_pid=
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18788 >"$tmp/server.log" 2>&1 &
server_pid=$!; attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >/dev/null; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
test "$(request "$base/api/v1/review/journal")" = 200
jq -e '.stats.count==4 and .stats.win_rate_percent=="50" and .privacy_hidden==true' "$tmp/response" >/dev/null
printf '%s\n' 'PASS: three-state screening, exact-date verification, lock boundaries, idempotency, local journal statistics, privacy and persistence.'
