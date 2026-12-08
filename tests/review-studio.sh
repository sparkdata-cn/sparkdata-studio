#!/bin/sh
# 固定账本、隔离任务与模型替身；断言只使用Shell/jq，不访问线上服务。
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -r "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/data" "$tmp/bin"
cat >"$tmp/ledger" <<'JSON'
{"version":1,"privacy_hidden":false,"plans":[],"quotes":{},"image_imports":{},"trades":[
{"id":"11111111111111111111111111111111","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"opening","date":"2026-10-10","shares":"100","price":"10","note":"PRIVATE_NOTE_SENTINEL","created_at":"2026-10-10T08:00:00Z","voided":false},
{"id":"22222222222222222222222222222222","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"buy","date":"2026-10-11","shares":"100","price":"20","fee":"5","note":"UNSELECTED_BUY_SENTINEL","created_at":"2026-10-11T08:00:00Z","voided":false},
{"id":"33333333333333333333333333333333","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"sell","date":"2026-10-12","shares":"50","price":"30","fee":"5","note":"PRIVATE_NOTE_SENTINEL","created_at":"2026-10-12T08:00:00Z","voided":false},
{"id":"44444444444444444444444444444444","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"dividend","date":"2026-10-13","amount":"20","note":"","created_at":"2026-10-13T08:00:00Z","voided":false},
{"id":"55555555555555555555555555555555","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"split","date":"2026-10-14","ratio":"2","note":"","created_at":"2026-10-14T08:00:00Z","voided":false},
{"id":"66666666666666666666666666666666","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"sell","date":"2026-10-15","shares":"100","price":"12","fee":"5","note":"","created_at":"2026-10-15T08:00:00Z","voided":false},
{"id":"77777777777777777777777777777777","account":"PRIVATE_OTHER_ACCOUNT","symbol":"XSHG:600000","name":"UNSELECTED_STOCK_SENTINEL","type":"opening","date":"2026-10-12","shares":"10","price":"10","note":"PRIVATE_NOTE_SENTINEL","created_at":"2026-10-12T08:00:00Z","voided":false},
{"id":"88888888888888888888888888888888","account":"PRIVATE_ACCOUNT_SENTINEL","symbol":"XSHG:600519","name":"合成公司","type":"buy","date":"2026-10-15","shares":"100","price":"10","fee":"5","note":"VOIDED_SENTINEL","created_at":"2026-10-15T09:00:00Z","voided":true}
]}
JSON
"$binary" review-ledger "$tmp/ledger" 2026-10-12 2026-10-15 >"$tmp/period"
jq -e '.summary.realized_pnl=="1187.5" and .summary.dividends=="20" and .summary.fees=="10" and .summary.net_realized_and_dividends=="1207.5" and .summary.wins==2 and .summary.profitable_sales_percent=="100" and .summary.max_drawdown==null and .summary.account_return==null and .summary.risk_adjusted_return==null and .summary.timeline[-1].cumulative_realized=="1207.5" and (.items[]|select(.id=="33333333333333333333333333333333")|.allocated_cost=="751.25" and .realized_pnl=="743.75" and .holding_days==2) and (.holdings[]|select(.symbol=="XSHG:600519")|.shares=="200" and .cost_total=="1502.5") and all(.items[];.id!="88888888888888888888888888888888")' "$tmp/period" >/dev/null
"$binary" review-ledger "$tmp/ledger" 2026-10-12 2026-10-12 | jq -e '.summary.realized_pnl=="743.75" and .summary.fees=="5" and .summary.dividends=="0" and (.holdings[]|select(.symbol=="XSHG:600519")|.shares=="150")' >/dev/null
"$binary" review-ledger "$tmp/ledger" 2026-09-01 2026-09-30 | jq -e '.items==[] and .summary.profitable_sales_percent==null' >/dev/null
jq '.quotes["XSHG:600519"]={state:"available",price:"999",as_of:"2026-10-16T07:00:00Z"}' "$tmp/ledger" >"$tmp/future"
"$binary" review-ledger "$tmp/future" 2026-10-12 2026-10-15 | jq -e 'all(.holdings[];.market_value==null)' >/dev/null
jq -n --slurpfile ledger "$tmp/period" '{ledger:$ledger[0],ids:["33333333333333333333333333333333"]}' >"$tmp/selection"
"$binary" review-selection "$tmp/selection" >"$tmp/projected"
jq -e '.records|length==1' "$tmp/projected" >/dev/null
if grep -Eq 'PRIVATE_|UNSELECTED_|VOIDED_' "$tmp/projected";then exit 1;fi
for patch in '.ids=[]' '.ids+=.ids' '.ids=["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"]';do
 jq "$patch" "$tmp/selection" >"$tmp/bad"
 if "$binary" review-selection "$tmp/bad" >/dev/null 2>&1;then exit 1;fi
done
# 明确阻止真实验收遇到的重复扣费文字，核算数字不能由模型改写。
jq -n --slurpfile p "$tmp/projected" '{evidence:[{evidence_id:"review:selected_trades",data:$p[0]}]}' >"$tmp/comment-source"
"$binary" review-model-context "$tmp/comment-source" >"$tmp/comment-input"
jq -e '.evidence[0].data|has("statistics")|not' "$tmp/comment-input" >/dev/null
if grep -Eq '743.75|751.25|"allocated_cost"|"realized_pnl"|"shares"|"price"|"fee"|"account"' "$tmp/comment-input";then exit 1;fi
jq -n '{summary:"先核对记录与原图是否一致。",observations:[{topic:"data_quality",text:"记录缺少精确时间，无法判断盘中动作。",evidence_ids:["E001"]}],questions:["补充当时的观察条件。"]}' >"$tmp/comment"
jq -n --slurpfile p "$tmp/comment" '{choices:[{finish_reason:"stop",message:{content:($p[0]|tojson)}}]}' >"$tmp/comment-raw"
"$binary" review-commentary-check "$tmp/comment-raw" "$tmp/comment-source" | jq -e '.report.claims[0].evidence_ids==["review:selected_trades"]' >/dev/null
for text in '已实现盈亏为7元，还需扣除费用。' '扣除费用后净结果为零。' '手续费尚未扣除。' '得到七元。' '净额为0。' 'profit is zero';do
 jq --arg text "$text" '.choices[0].message.content|=(fromjson|.summary=$text|tojson)' "$tmp/comment-raw" >"$tmp/comment-bad"
 "$binary" review-commentary-check "$tmp/comment-bad" "$tmp/comment-source" | jq -e ' .blocked_segments==1 and .summary_source=="system" ' >/dev/null
 jq --arg text "$text" '.choices[0].message.content|=(fromjson|.observations[0].text=$text|tojson)' "$tmp/comment-bad" >"$tmp/comment-all-bad"
 if "$binary" review-commentary-check "$tmp/comment-all-bad" "$tmp/comment-source" >/dev/null 2>&1;then exit 1;fi
done
jq '.choices[0].message.content|=(fromjson|.observations[0].evidence_ids=["NONEXISTENT"]|tojson)' "$tmp/comment-raw" >"$tmp/comment-unknown"
if "$binary" review-commentary-check "$tmp/comment-unknown" "$tmp/comment-source" >/dev/null 2>&1;then exit 1;fi
# 日线先截断到选定日期，再交同一Rust指标内核；未收盘当日不计入。
jq -n '{symbol:"XSHG:600519",name:"合成公司",asset_class:"equity",adjustment:"raw",generated_at:"2026-10-16T08:00:00Z",bars:[range(0;90) as $i|{instrument_id:"XSHG:600519",event_time:(("2026-08-01T07:00:00Z"|fromdateiso8601)+$i*86400|todateiso8601),open:(10+$i|tostring),close:(10+$i|tostring),high:(11+$i|tostring),low:(9+$i|tostring),volume:"1000",adjustment:"raw",aggregation_source:"provider",timeframe:"1d"}]}' >"$tmp/bars"
"$binary" review-stock "$tmp/bars" 2026-10-13 2026-10-15 >"$tmp/chart"
jq -e '.as_of=="2026-10-15" and (.series|length)==3 and .baseline_close=="82" and .last_price=="85" and .change_percent=="3.65853659" and .last_session_change_percent=="1.19047619" and .period_change_percent==.change_percent and all(.series[];.time<"2026-10-16")' "$tmp/chart" >/dev/null
jq '.generated_at="2026-10-15T01:00:00Z"' "$tmp/bars" >"$tmp/intraday"
"$binary" review-stock "$tmp/intraday" 2026-10-13 2026-10-15 | jq -e '.as_of=="2026-10-14" and (.series|length)==2' >/dev/null
jq '.generated_at="2026-11-15T08:00:00Z"' "$tmp/bars" >"$tmp/historical"
"$binary" review-stock "$tmp/historical" 2026-10-13 2026-10-15 | jq -e '.as_of=="2026-10-15" and .collected_at=="2026-11-15T08:00:00Z" and any(.metrics[];.id=="rsi14" and .status=="available")' >/dev/null
jq -n --slurpfile selected "$tmp/projected" --slurpfile chart "$tmp/chart" '{selected:$selected[0],market:{stocks:[$chart[0]]}}' >"$tmp/timing"
"$binary" review-trade-timing "$tmp/timing" | jq -e '.[0].prior_close==null and .[0].later_date=="2026-10-15" and (.[0].notice|contains("事后"))' >/dev/null
printf synthetic-review-key >"$tmp/key"
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key" LLM_API_KEY_FILE="$tmp/no-model"
cp "$tmp/ledger" "$tmp/data/portfolio.json"
jq -n '{path:"/v1/instruments/XSHG:600519",response:{data:{instrument_id:"XSHG:600519",name:"合成公司",asset_class:"equity"},meta:{request_id:"synthetic"}}}' >"$tmp/identity"
"$binary" data-cache-fixture "$tmp/identity" >/dev/null
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
case "$1" in --version) echo 'codex synthetic';exit 0;;login)exit 0;;esac
cat >"$dir/input"
printf 'call\n' >>"$dir/calls"
if [ -f "$dir/fail" ];then exit 7;fi
jq -nc '{summary:"这是合成记录，需要先核对资料完整性。",observations:[{topic:"data_quality",text:"记录缺少精确时间，不能据此判断盘中动作。",evidence_ids:["E001"]}],questions:["补充当时的观察计划与触发条件。"]} as $r|{type:"item.completed",item:{type:"agent_message",text:($r|tojson)}},{type:"turn.completed",usage:{input_tokens:1,output_tokens:1}}'

MOCK
chmod 700 "$tmp/bin/codex";export PATH="$tmp/bin:$PATH"
base=http://127.0.0.1:18831
"$binary" serve --bind 127.0.0.1:18831 >"$tmp/server.log" 2>&1 & pid=$!
n=0;until curl --noproxy '*' -fsS "$base/api/v1/status" >/dev/null 2>&1;do n=$((n+1));test "$n" -lt 100;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/review-studio?period=week&end_date=2026-10-15" >"$tmp/workspace"
jq -e '.period.start=="2026-10-09" and .ledger.summary.realized_pnl=="1187.5" and .plans==[]' "$tmp/workspace" >/dev/null
jq -n '{id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",scope:"trades",period:"week",end_date:"2026-10-15",trade_ids:["33333333333333333333333333333333"],symbols:[],confirm_private:false,question:"分析这笔合成交易"}' >"$tmp/request"
post_review(){ curl --noproxy '*' -sS -o "$tmp/out" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/request" "$base/api/v1/review-studio/runs"; }
test "$(post_review)" = 400
jq '.confirm_private=true' "$tmp/request" >"$tmp/yes";mv "$tmp/yes" "$tmp/request"
test "$(post_review)" = 202;job=$(jq -r '.job.id' "$tmp/out")
wait_report(){ n=0;until curl --noproxy '*' -fsS "$base/api/v1/review-studio/runs/$1" >"$tmp/report" && jq -e "$2" "$tmp/report" >/dev/null;do n=$((n+1));if [ "$n" -ge 300 ];then cat "$tmp/server.log";jq '{job,stages}' "$tmp/report";exit 1;fi;sleep .1;done; }
wait_report aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa '.job.status=="complete"'
jq -e '.job.cursor==2 and .stages.analysis.report.claims[0].evidence_ids==["review:selected_trades"] and .selected_private.records[0].realized_pnl=="743.75" and .stages.analysis.data_receipt.input_retained' "$tmp/report" >/dev/null
if grep -Eq 'PRIVATE_|UNSELECTED_|VOIDED_' "$tmp/bin/input";then exit 1;fi
if grep -Eq '743.75|751.25|"allocated_cost"|"realized_pnl"' "$tmp/bin/input";then exit 1;fi

test "$(post_review)" = 202
test "$(wc -l <"$tmp/bin/calls"|tr -d ' ')" = 1
jq '.question="不同问题"' "$tmp/request" >"$tmp/change";mv "$tmp/change" "$tmp/request";test "$(post_review)" = 409
# 模型失败后仅重做分析，已核对资料不变；无外部模型调用。
touch "$tmp/bin/fail"
jq '.id="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"' "$tmp/request" >"$tmp/second";mv "$tmp/second" "$tmp/request";test "$(post_review)" = 202
wait_report bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb '.job.status=="failed" and .job.cursor==1'
jq '.stages.facts' "$tmp/report" >"$tmp/facts"
job=$(jq -r '.job.id' "$tmp/report");rm "$tmp/bin/fail"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' -d '{"action":"resume","expected_stage":"analysis"}' "$base/api/v1/research-jobs/$job" >/dev/null
wait_report bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb '.job.status=="complete"'
jq -e --slurpfile facts "$tmp/facts" '.stages.facts==$facts[0]' "$tmp/report" >/dev/null
# 计划和盯盘在同一事务内保存，重复提交不重复开启。
jq -n '{id:"cccccccccccccccccccccccccccccccc",report_id:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",reason:"合成观察",confirmed:true,rule:{id:"cccccccccccccccccccccccccccccccc",symbol:"XSHG:600519",name:"合成公司",kind:"price_above",threshold:"35",reference_price:null,enabled:true,notify_webhook:false}}' >"$tmp/plan"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/plan" "$base/api/v1/review-studio/plans" >"$tmp/first-plan"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$tmp/plan" "$base/api/v1/review-studio/plans" >"$tmp/repeat-plan"
cmp "$tmp/first-plan" "$tmp/repeat-plan"
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from watch_rules')" = 1
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from review_plans')" = 1
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO watch_events VALUES('synthetic-event','cccccccccccccccccccccccccccccccc','{\"id\":\"synthetic-event\",\"created_at\":\"2026-10-15T06:00:00Z\",\"title\":\"合成触发\"}','2026-10-15T06:00:00Z','disabled',NULL);"
curl --noproxy '*' -fsS "$base/api/v1/review-studio?period=week&end_date=2026-10-15" | jq -e '.plans[0].current_rule.enabled and (.plans[0].events|length)==1 and (.reports|length)==2' >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'PRAGMA user_version;')" = 6
printf '%s\n' 'PASS: shared ledger accounting, period boundaries, exact selected-trade privacy, no future bars, queued review/retry, atomic observation plans and trigger receipts.'
