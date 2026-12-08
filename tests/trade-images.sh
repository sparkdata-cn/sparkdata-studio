#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet
root=$(pwd)
bin="$root/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
server_pid=
cleanup(){ if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -r "$tmp"; }
trap cleanup EXIT HUP INT TERM
base=http://127.0.0.1:18896
APP_DATA_DIR="$tmp/data" LLM_API_KEY_FILE="$tmp/no-model" SPARKDATA_API_KEY_FILE="$tmp/no-market" "$bin" serve --bind 127.0.0.1:18896 >"$tmp/server.log" 2>&1 &
server_pid=$!
i=0
until curl --noproxy '*' -fsS "$base/api/v1/status" >"$tmp/status" 2>/dev/null; do i=$((i+1)); test "$i" -lt 50; sleep .1; done
request(){ curl --noproxy '*' -sS --max-time 10 -o "$tmp/result" -w '%{http_code}' "$@"; }
post(){ request -X POST -H 'Content-Type: application/json' --data-binary @"$1" "$base$2"; }
cat >"$tmp/row" <<'JSON'
{"symbol":"XSHG:600519","name":"合成股票","type":"buy","date":"2026-01-05","shares":"100","price":"10.5","fee":"5","amount":null,"ratio":null}
JSON
jq -n --slurpfile row "$tmp/row" '{complete:true,rows:$row,issues:[]}' >"$tmp/extracted"
jq -n --rawfile text "$tmp/extracted" '{choices:[{finish_reason:"stop",message:{content:$text}}]}' >"$tmp/completion"
"$bin" trade-image-completion "$tmp/completion" >"$tmp/parsed"
jq -e '.rows[0].price=="10.5" and .complete' "$tmp/parsed" >/dev/null
jq '.choices[0].finish_reason="length"' "$tmp/completion" >"$tmp/bad"
if "$bin" trade-image-completion "$tmp/bad" >/dev/null 2>&1; then exit 1; fi
for patch in '.rows[0].price=10.5' '.rows[0].account="EXTERNAL_ACCOUNT"' '.rows[0].note="UNTRUSTED_INSTRUCTION"' '.surprise=true' '.rows=(.rows[0] as $row|[range(21)|$row])'; do
 jq "$patch" "$tmp/extracted" >"$tmp/changed"
 jq -cs '{choices:[{finish_reason:"stop",message:{content:(.[0]|tojson)}}]}' "$tmp/changed" >"$tmp/bad"
 if "$bin" trade-image-completion "$tmp/bad" >/dev/null 2>&1; then exit 1; fi
done
# 畸形/非图片输入先拒绝，不能调用模型。
printf '%s' '{"account":"测试","image_base64":"not-an-image"}' >"$tmp/bad"
test "$(post "$tmp/bad" /api/v1/portfolio/images)" = 400
jq -e '.error.code=="invalid_image"' "$tmp/result" >/dev/null
jq -n '{account:"测试",image_base64:("a"*8388609)}' >"$tmp/big"
test "$(post "$tmp/big" /api/v1/portfolio/images)" = 400
jq -e '.error.code=="image_too_large"' "$tmp/result" >/dev/null
# 只对图片接口扩大限制，普通写接口仍为16KiB。
jq -n '{hidden:false,extra:("a"*20000)}' >"$tmp/big"
test "$(post "$tmp/big" /api/v1/portfolio/privacy)" = 413
# 在隔离账本保存待补全识别结果，不通过HTTP提供伪造模型入口。
id=11111111111111111111111111111111
jq -n --arg id "$id" --slurpfile row "$tmp/row" '{version:1,privacy_hidden:true,trades:[],plans:[],quotes:{},image_imports:{($id):{id:$id,account:"测试账户",status:"pending",rows:$row,original:{complete:false,rows:$row,issues:["缺少费用"]}}}}' >"$tmp/data/portfolio.json"
jq -n --slurpfile row "$tmp/row" '{rows:[$row[0],($row[0]|.type="sell"|.shares="101")],allow_duplicates:false}' >"$tmp/correction"
cp "$tmp/data/portfolio.json" "$tmp/before"
test "$(post "$tmp/correction" /api/v1/portfolio/images/$id)" = 409
cmp "$tmp/before" "$tmp/data/portfolio.json"
jq -n --slurpfile row "$tmp/row" '{rows:[$row[0]|.fee=null]}' >"$tmp/correction"
test "$(post "$tmp/correction" /api/v1/portfolio/images/$id)" = 400
cmp "$tmp/before" "$tmp/data/portfolio.json"
jq -n --slurpfile row "$tmp/row" '{rows:[$row[0],($row[0]|.type="sell"|.date="2026-01-06"|.shares="20"|.price="11"|.fee="2")]}' >"$tmp/correction"
test "$(post "$tmp/correction" /api/v1/portfolio/images/$id)" = 200
jq -e '.status=="saved" and (.saved_trade_ids|length)==2 and .original.complete==false' "$tmp/result" >/dev/null
test "$(request "$base/api/v1/portfolio")" = 200
jq -e '.trades|length==2' "$tmp/result" >/dev/null
jq -e '.holdings[0].shares=="80" and .holdings[0].cost_total=="844" and .summary.realized_pnl=="7" and .summary.fees=="7" and .privacy_hidden' "$tmp/result" >/dev/null
# 成功后丢包/重试不能再记一次。
cp "$tmp/data/portfolio.json" "$tmp/before"
test "$(post "$tmp/correction" /api/v1/portfolio/images/$id)" = 200
cmp "$tmp/before" "$tmp/data/portfolio.json"
jq '.rows[0].price="11"' "$tmp/correction" >"$tmp/changed"
test "$(post "$tmp/changed" /api/v1/portfolio/images/$id)" = 409
jq -e '.error.code=="import_already_saved"' "$tmp/result" >/dev/null
cmp "$tmp/before" "$tmp/data/portfolio.json"
# 相似截图的新导入需要重复确认；同图中相同两行也拦截。
jq --slurpfile row "$tmp/row" '.image_imports["22222222222222222222222222222222"]={id:"22222222222222222222222222222222",account:"测试账户",status:"pending",rows:$row}' "$tmp/data/portfolio.json" >"$tmp/store"
mv "$tmp/store" "$tmp/data/portfolio.json"
jq -n --slurpfile row "$tmp/row" '{rows:[$row[0]|.price="10.50"],allow_duplicates:false}' >"$tmp/correction"
cp "$tmp/data/portfolio.json" "$tmp/before"
test "$(post "$tmp/correction" /api/v1/portfolio/images/22222222222222222222222222222222)" = 409
jq -e '.error.code=="possible_duplicate"' "$tmp/result" >/dev/null
cmp "$tmp/before" "$tmp/data/portfolio.json"
jq '.allow_duplicates=true' "$tmp/correction" >"$tmp/allow"
test "$(post "$tmp/allow" /api/v1/portfolio/images/22222222222222222222222222222222)" = 200
jq --slurpfile row "$tmp/row" '.image_imports["33333333333333333333333333333333"]={id:"33333333333333333333333333333333",account:"另一账户",status:"pending",rows:$row}' "$tmp/data/portfolio.json" >"$tmp/store"
mv "$tmp/store" "$tmp/data/portfolio.json"
test "$(post "$tmp/correction" /api/v1/portfolio/images/33333333333333333333333333333333)" = 200
"$bin" model-context "$tmp/data/portfolio.json" >"$tmp/context"
if grep -Eq '测试账户|另一账户|image_imports|shares|saved_trade_ids' "$tmp/context"; then exit 1; fi
"$bin" news-keywords 机器人 | jq -e 'index("robot")!=null' >/dev/null
"$bin" news-keywords 英伟达 | jq -e 'index("nvidia")!=null' >/dev/null
printf '%s\n' 'PASS: strict image schema, limits, atomic ledger, missing fees, oversell, duplicates, retry, correction, account isolation and privacy'
