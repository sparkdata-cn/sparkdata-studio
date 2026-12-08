#!/bin/sh
# 合成市场缓存与 CLI 模型替身验证完整后台研究；没有真实行情或模型调用。
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/data" "$tmp/bin"
printf synthetic-professional >"$tmp/key"
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key" LLM_API_KEY_FILE="$tmp/no-model"
now=$(date -u +%Y-%m-%dT%H:%M:%SZ);china=$(jq -rn 'now+28800|strftime("%Y-%m-%d %H:%M:%S")')
seed(){ "$binary" data-cache-fixture "$tmp/seed" >/dev/null; }
jq -n --arg now "$now" --arg china "$china" '{path:"/v1/data/operations/AShareLiveQuote",body:{parameters:{stockObject:["000001.SZ","600519.SH"],pageNo:1,pageSize:100}},response:{data:{payload:{raw:{data:{data:{rows:[{code:"000001.SZ",stockName:"合成候选甲",tradingTimestamp:$china,pettm:"10",latestPrice:"12"},{code:"600519.SH",stockName:"合成排除乙",tradingTimestamp:$china,pettm:"50",latestPrice:"100"}]}}}}},meta:{request_id:"synthetic-screening-quotes",generated_at:$now}}}' >"$tmp/seed";seed
jq -n --arg now "$now" '{path:"/v1/data/operations/CompanyBasicInfo",body:{parameters:{stockObject:["000001.SZ"],pageNo:1,pageSize:20}},response:{data:{payload:{raw:{data:{data:{rows:[{stockcode:"000001",stockname:"合成候选甲",industrysw:"合成行业",briefintrotext:"仅用于软件验证的合成公司"}]}}}}},meta:{request_id:"synthetic-company",generated_at:$now}}}' >"$tmp/seed";seed
printf '%s' '{"private":"PRIVATE_LEDGER_SENTINEL"}' >"$tmp/data/portfolio.json"
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
case "$1" in --version) echo 'codex synthetic';exit 0;;login)exit 0;;esac
dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
cat >"$dir/input"
if grep -q PRIVATE_LEDGER_SENTINEL "$dir/input";then exit 19;fi
sed '1d' "$dir/input" >"$dir/messages"
draft=$(jq -r '[.[]|.content|fromjson? | .tool_result_untrusted_data.draft_id? //empty]|last //empty' "$dir/messages")
seen_describe=$(jq '[.[]|.content|fromjson?|select(.tool=="sparkdata_describe")]|length' "$dir/messages")
seen_query=$(jq '[.[]|.content|fromjson?|select(.tool=="sparkdata_query")]|length' "$dir/messages")
seen_status=$(jq '[.[]|.content|fromjson?|select(.tool=="research_status" and has("tool_result_untrusted_data"))]|length' "$dir/messages")
stage=$(jq -r '[.[]|.content|fromjson?|.research_plan.stage? //empty]|first //empty' "$dir/messages")
if [ -n "$draft" ];then
 body=$(jq -nc --arg id "$draft" '{action:"tool",tool:"submit_report",arguments:{draft_id:$id}}')
elif [ "$stage" = screen_candidates ] && [ "$seen_status" = 0 ];then
 body='{"action":"tool","tool":"research_status","arguments":{"offset":0}}'
elif [ "$stage" = screen_candidates ] && [ "$seen_describe" = 0 ];then
 body='{"action":"tool","tool":"sparkdata_describe","arguments":{"operation":"CompanyBasicInfo"}}'
elif [ "$stage" = screen_candidates ] && [ "$seen_query" = 0 ];then
 body='{"action":"tool","tool":"sparkdata_query","arguments":{"operation":"CompanyBasicInfo","parameters":{"stockObject":["000001.SZ"]}}}'
elif [ "$stage" = screen_candidates ] && [ "$seen_status" = 1 ];then
 body='{"action":"tool","tool":"research_status","arguments":{"offset":0}}'
else
 evidence=$(jq -r '[.[]|.content|fromjson?|.initial_evidence.evidence[]? | select(.data.value?=="10") | .evidence_id //empty]|first' "$dir/messages")
 body=$(jq -nc --arg id "$evidence" '{action:"tool",tool:"review_draft",arguments:{title:"合成候选研究",summary:"条件已核对，经营判断仍需更多资料支持。",claims:[{text:"程序核对的该项指标原值为10。",kind:"fact",evidence_ids:[$id]},{text:"当前候选通过已确认条件，但不能据此保证未来表现。",kind:"inference",evidence_ids:[$id]}],counter_view:"后续资料若否定经营假设，当前判断失效；需继续核对财务和同业口径。",missing_data:["本报告仅供合成流程验证"],editorial:""}}')
fi
body=$(printf '%s' "$body" | jq -c 'if .tool=="review_draft" then .arguments.research_thesis={statement:"当前筛选结果不足以证明经营改善",supporting_claims:[1],opposing_claims:[2],invalidation_condition:"新披露否定经营假设",follow_up:"核对下一次正式财务披露"} else . end')
tokens=10
# 最后阶段模拟接近预算；通过审查的初稿应直接保存，不能多调用一轮后反而丢失结果。
if [ "$stage" = screen_report ];then tokens=100000;fi
jq -nc --arg text "$body" --argjson tokens "$tokens" '{type:"item.completed",item:{type:"agent_message",text:$text}},{type:"turn.completed",usage:{input_tokens:$tokens,output_tokens:10}}'
MOCK
chmod 700 "$tmp/bin/codex";export PATH="$tmp/bin:$PATH"
base=http://127.0.0.1:18843
"$binary" serve --bind 127.0.0.1:18843 >"$tmp/server.log" 2>&1 & pid=$!
i=0;until curl --noproxy '*' -fsS "$base/api/v1/status" >/dev/null 2>&1;do i=$((i+1));test "$i" -lt 80;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
id=88888888888888888888888888888888
jq -n --arg id "$id" '{id:$id,question:"比较已满足候选的质量和反证",candidate_symbols:["XSHE:000001","XSHG:600519"],criteria:{scope:"explicit_symbols",symbols:["XSHE:000001","XSHG:600519"],rules:[{metric:"pe_ttm",min:"0",max:"20",min_inclusive:false,max_inclusive:true,unit:"倍"}],confirmed:true,page_size:30,offset:0}}' >"$tmp/create"
post(){ curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary "@$1" "$base$2"; }
post "$tmp/create" /api/v1/screening/research >"$tmp/created"
job=$(jq -r .job.id "$tmp/created")
post "$tmp/create" /api/v1/screening/research | jq -e --arg job "$job" '.job.id==$job' >/dev/null
i=0;until curl --noproxy '*' -fsS "$base/api/v1/research-jobs/$job" >"$tmp/job" && jq -e '.status=="complete"' "$tmp/job" >/dev/null;do
 i=$((i+1));if [ "$i" -ge 250 ];then jq '{status,error,current_stage,cursor}' "$tmp/job";exit 1;fi;sleep .1
done
curl --noproxy '*' -fsS "$base/api/v1/screening/research/$id" >"$tmp/result"
jq -e '.job.status=="complete" and .job.cursor==4 and .selected_candidates[0].symbol=="XSHE:000001" and (.selected_candidates|length)==1 and .selection_changed==["XSHG:600519"] and .stages[0].model_status=="not_required" and all(.stages[1:][];.model_status=="completed" and .report_markdown!=null and .research_trace_id!=null and .quality_review.passed)' "$tmp/result" >/dev/null
jq -e '.stages[3].quality_review.finalization=="budget_checked_draft"' "$tmp/result" >/dev/null
jq -e 'all(.stages[1:][];.report.research_thesis.follow_up=="核对下一次正式财务披露" and (.report_markdown|contains("研究命题与后续验证")) and .quality_review.sufficiency=="partial")' "$tmp/result" >/dev/null
trace=$(jq -r '.stages[1].research_trace_id' "$tmp/result")
curl --noproxy '*' -fsS "$base/api/v1/research-traces/$trace" >"$tmp/trace"
jq -e '.status=="complete" and .research_contract.version=="financial-research-v1" and .research_state.unresolved_count>0 and .audit.sufficiency=="partial" and any(.trace[];.tool=="research_status" and .status=="complete") and any(.trace[];.tool=="sparkdata_describe" and .status=="complete") and any(.trace[];.tool=="sparkdata_query" and .status=="complete") and any(.trace[];.tool=="review_draft" and .status=="complete") and any(.trace[];.tool=="submit_report" and .status=="complete") and any(.evidence[];.operation=="CompanyBasicInfo") and .audit.passed' "$tmp/trace" >/dev/null
jq -e '[.trace[]|select(.tool=="research_status" and .status=="complete")|.result.unresolved_count] as $states | ($states|length)==2 and $states[0]>$states[1]' "$tmp/trace" >/dev/null
if grep -q PRIVATE_LEDGER_SENTINEL "$tmp/trace";then exit 1;fi
# 创建边界与已有研究重开：不接受未经确认的条件，也不接受额外私人字段。
jq '.id="99999999999999999999999999999999"|.criteria.confirmed=false' "$tmp/create" >"$tmp/bad"
code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/bad" "$base/api/v1/screening/research");test "$code" = 400
jq '.criteria.confirmed=true|.criteria.portfolio="PRIVATE_LEDGER_SENTINEL"' "$tmp/bad" >"$tmp/private"
code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/private" "$base/api/v1/screening/research");test "$code" = 400
curl --noproxy '*' -fsS "$base/api/v1/screening/research" | jq -e '.items|length==1' >/dev/null
printf '%s\n' 'PASS: 选股重新核验、仅满足集合、四步后台研究、描述后取数、初稿审查与提交、轨迹重开、幂等及私人字段隔离。'
