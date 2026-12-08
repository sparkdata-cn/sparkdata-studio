#!/bin/sh
# 固定合成资料与CLI替身，不调用真实市场或模型。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d); pid=
cleanup(){ if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
cat >"$tmp/snapshot" <<'JSON'
{"snapshot_id":"11111111111111111111111111111111","symbol":"XSHG:600519","name":"合成样本","as_of":"2026-10-16T07:00:00Z","evidence":[{"evidence_id":"metric:rsi14","value":"50","source":"synthetic","request_id":"synthetic-request","available_at":null}],"warnings":["合成范围限制"],"evidence_summary":{"omitted_evidence":2},"journal":"PRIVATE_JOURNAL_SENTINEL","holdings":"PRIVATE_HOLDINGS_SENTINEL","api_key":"SECRET_SENTINEL"}
JSON
"$binary" research-input-capture "$tmp/snapshot" >"$tmp/receipt"
id=$(jq -r '.input_snapshot_id' "$tmp/receipt")
jq -e '(.input_snapshot_id|length)==64 and .evidence_count==1 and .input_retained==true and .coverage.completeness=="not_assessed" and .coverage.omitted_evidence==2 and .pit.historical_backtest_ready==false and .sources[0].request_id=="synthetic-request"' "$tmp/receipt" >/dev/null
cp "$tmp/data/research-inputs/$id.json" "$tmp/original"
if grep -q 'PRIVATE_.*SENTINEL\|SECRET_SENTINEL' "$tmp/original"; then exit 1; fi
test "$(stat -f '%Lp' "$tmp/data/research-inputs/$id.json" 2>/dev/null || stat -c '%a' "$tmp/data/research-inputs/$id.json")" = 600
# 同样输入并发提交仍只有同一内容地址，不覆盖已有文件。
"$binary" research-input-capture "$tmp/snapshot" >"$tmp/repeat1" & child1=$!
"$binary" research-input-capture "$tmp/snapshot" >"$tmp/repeat2" & child2=$!
wait "$child1"; wait "$child2"
cmp "$tmp/receipt" "$tmp/repeat1"; cmp "$tmp/receipt" "$tmp/repeat2"; cmp "$tmp/original" "$tmp/data/research-inputs/$id.json"
jq '.evidence[0].value="51"' "$tmp/snapshot" >"$tmp/changed"
"$binary" research-input-capture "$tmp/changed" | jq -e --arg id "$id" '.input_snapshot_id!=$id' >/dev/null
printf '%s' '{"evidence":[]}' >"$tmp/empty"
if "$binary" research-input-capture "$tmp/empty" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
grep -q '^no_evidence$' "$tmp/err"
jq '.evidence[0].value=("x"*600000)' "$tmp/snapshot" >"$tmp/huge"
if "$binary" research-input-capture "$tmp/huge" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
grep -q '^research_input_too_large$' "$tmp/err"
mkdir -p "$tmp/bin" "$tmp/home"
cat >"$tmp/bin/codex" <<'CLI'
#!/bin/sh
cat >/dev/null
cat "$HOME/completion.jsonl"
CLI
chmod 700 "$tmp/bin/codex"
jq -n '{title:"合成研究",summary:"RSI14为50。",claims:[{text:"RSI14为50",kind:"fact",evidence_ids:["metric:rsi14"]}],counter_view:"样本不代表真实市场。",missing_data:[],editorial:"仅合成测试"}' >"$tmp/report"
jq -nc --slurpfile r "$tmp/report" '{type:"item.completed",item:{type:"agent_message",text:($r[0]|tojson)}},{type:"turn.completed",usage:{input_tokens:1,output_tokens:1}}' >"$tmp/home/completion.jsonl"
HOME="$tmp/home" PATH="$tmp/bin:$PATH" "$binary" serve --bind 127.0.0.1:18805 >"$tmp/server.log" 2>&1 & pid=$!
base=http://127.0.0.1:18805; attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep .1; done
request(){ curl --noproxy '*' --silent --show-error --max-time 10 -o "$tmp/out" -w '%{http_code}' "$@"; }
test "$(request "$base/api/v1/research-inputs/$id")" = 200
jq -e --arg id "$id" '.input_snapshot_id==$id and .input.context.evidence[0].value=="50" and .data_receipt.pit.quality=="unverified"' "$tmp/out" >/dev/null
test "$(request "$base/api/v1/research-inputs/bad")" = 400
test "$(request "$base/api/v1/research-inputs/$(printf '%064d' 0)")" = 404
test "$(request -H 'Origin: https://evil.example' "$base/api/v1/research-inputs/$id")" = 403
# 读取拒绝损坏、错误摘要、符号链接和过大的文件；重跑不覆盖损坏证据。
jq '.input.context.evidence[0].value="tampered"' "$tmp/original" >"$tmp/data/research-inputs/$id.json"
test "$(request "$base/api/v1/research-inputs/$id")" = 503
jq -e '.error.code=="research_input_corrupt"' "$tmp/out" >/dev/null
if "$binary" research-input-capture "$tmp/snapshot" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
grep -q '^research_input_corrupt$' "$tmp/err"
jq -e '.input.context.evidence[0].value=="tampered"' "$tmp/data/research-inputs/$id.json" >/dev/null
rm "$tmp/data/research-inputs/$id.json"
ln -s "$tmp/original" "$tmp/data/research-inputs/$id.json"
test "$(request "$base/api/v1/research-inputs/$id")" = 503
rm "$tmp/data/research-inputs/$id.json"
cp "$tmp/huge" "$tmp/data/research-inputs/$id.json"
test "$(request "$base/api/v1/research-inputs/$id")" = 503
cp "$tmp/original" "$tmp/data/research-inputs/$id.json"
# 实际研究API使用同一个保存入口，并把凭证带到已校验报告。
cp "$tmp/snapshot" "$tmp/data/snapshots/11111111111111111111111111111111.json"
test "$(request -X PUT -H 'Content-Type: application/json' --data '{"model_provider":"codex"}' "$base/api/v1/settings")" = 200
test "$(request -H 'Content-Type: application/json' --data '{"snapshot_id":"11111111111111111111111111111111","question":"核验合成资料"}' "$base/api/v1/research")" = 200
jq -e '.data_receipt.input_snapshot_id==.input_snapshot_id and .data_receipt.evidence_count==1 and .provider=="codex" and .report.claims[0].evidence_ids==["metric:rsi14"]' "$tmp/out" >/dev/null
report_input=$(jq -r '.input_snapshot_id' "$tmp/out")
test "$(request "$base/api/v1/research-inputs/$report_input")" = 200
jq -e '.input.request.messages[1].content|contains("核验合成资料")' "$tmp/out" >/dev/null
if grep -q 'PRIVATE_.*SENTINEL\|SECRET_SENTINEL' "$tmp/out"; then exit 1; fi
printf '%s\n' 'PASS: immutable input identity, concurrent publication, privacy projection, bounded files, tamper rejection, read API and report integration.'
