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
base=http://127.0.0.1:18792
start(){
 APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18792 >"$tmp/server.log" 2>&1 &
 server_pid=$!;attempt=0
 until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
 grep -F 'listening at http://127.0.0.1:18792' "$tmp/server.log" >/dev/null
}
request(){ curl --noproxy '*' --silent --show-error --max-time 12 -o "$tmp/response" -w '%{http_code}' "$@"; }
post(){ request -X POST -H 'Content-Type: application/json' --data-binary @"$1" "$base$2"; }
start
id=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
cat >"$tmp/create.json" <<'JSON'
{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","symbol":"XSHG:600519","name":"合成公司"}
JSON
test "$(post "$tmp/create.json" /api/v1/workflows)" = 200
jq -e '.status=="pending" and (.stages|length)==6 and all(.stages[];.report==null)' "$tmp/response" >/dev/null
jq -e '.progress.total==6 and .progress.completed==0 and .progress.processed==0 and .progress.current_stage==null and .result==null and all(.stages[];.activity=="idle" and .report_markdown==null)' "$tmp/response" >/dev/null
test "$(post "$tmp/create.json" /api/v1/workflows)" = 200
jq '.name="冲突公司"' "$tmp/create.json" >"$tmp/bad.json"
test "$(post "$tmp/bad.json" /api/v1/workflows)" = 409
jq '.id="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"|.symbol="XSHG:510300"' "$tmp/create.json" >"$tmp/bad.json"
test "$(post "$tmp/bad.json" /api/v1/workflows)" = 400
jq '.symbol="XSHG:000001"' "$tmp/bad.json" >"$tmp/index.json"
test "$(post "$tmp/index.json" /api/v1/workflows)" = 400
printf '%s' '{"question":"合成测试，不发真实行情","use_model":false}' >"$tmp/execute.json"
test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/report")" = 409
test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/shell")" = 400
# 没有行情/模型Key，失败采集必须留下缺口，不能把六阶段全标完成。
for stage in profile financials estimates valuation risk report; do
 test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/$stage")" = 200
done
jq -e '.status=="incomplete" and all(.stages[];.status=="incomplete" and .model_status=="disabled" and .report==null and (.gaps|length)>0) and .stages[5].data_status=="missing"' "$tmp/response" >/dev/null
jq -e '.progress.completed==0 and .progress.processed==6 and .progress.partial==6 and .result==null and all(.stages[];.activity=="finished")' "$tmp/response" >/dev/null
# 回到前序重跑：保留历史，同时后序旧报告失效。
test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/profile")" = 200
jq -e '.stages[0].attempts==2 and (.stages[0].history|length)==1 and all(.stages[1:][];.status=="pending" and (.history|length)==1)' "$tmp/response" >/dev/null
test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/report")" = 409
# 种入合成前序公开证据，只用来验证模型缺Key失败仍保存数据。
jq '.stages[0].evidence=[{evidence_id:"synthetic:profile",operation:"synthetic",source:"synthetic",request_id:"synthetic-request",as_of:"2026-01-01T00:00:00Z",collected_at:"2026-01-01T00:00:00Z",data:{value:"12",unit:"元"}}] | .stages[1:5]|=map(.status="incomplete")' "$tmp/data/workflows/$id.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/workflows/$id.json"
printf '%s' '{"question":"只核对合成证据","use_model":true}' >"$tmp/model.json"
test "$(post "$tmp/model.json" "/api/v1/workflows/$id/stages/report")" = 200
jq -e '.stages[5].status=="failed" and .stages[5].model_status=="failed" and .stages[5].report==null and (.stages[5].evidence|length)==1 and any(.stages[5].gaps[];.reason_code=="model_key_missing")' "$tmp/response" >/dev/null
# 模型白名单排除顶层私人记录、任意上下文扩展。
cat >"$tmp/private.json" <<'JSON'
{"symbol":"XSHG:600519","name":"合成公司","evidence":[{"evidence_id":"synthetic:one","private":"PRIVATE_EVIDENCE_SENTINEL","data":{"value":"12","unit":"元","journal":"PRIVATE_NESTED_SENTINEL"}}],"gaps":[{"operation":"synthetic","message":"合成缺口","note":"PRIVATE_GAP_SENTINEL"}],"portfolio":{"note":"PRIVATE_PORTFOLIO_SENTINEL"},"journal":{"note":"PRIVATE_JOURNAL_SENTINEL"},"secrets":"PRIVATE_KEY_SENTINEL"}
JSON
"$binary" workflow-context "$tmp/private.json" >"$tmp/context.json"
if grep -q 'PRIVATE_' "$tmp/context.json"; then exit 1; fi
jq -e '(.evidence|length)==1 and (has("journal")|not) and (has("portfolio")|not)' "$tmp/context.json" >/dev/null
jq -n '{symbol:"XSHG:600519",name:"合成公司",gaps:[],evidence:[range(0;40)|{evidence_id:("large:"+tostring),data:{summary:("中"*1200),description:("文"*1200),briefintrotext:("样"*1200)}}]}' >"$tmp/large.json"
"$binary" workflow-context "$tmp/large.json" >"$tmp/large-context.json"
test "$(wc -c <"$tmp/large-context.json" | tr -d ' ')" -le 49153
jq -e '.evidence_summary.omitted_evidence>0 and (.evidence|length)>0' "$tmp/large-context.json" >/dev/null
jq -n '{symbol:"XSHG:600519",name:"合成公司",gaps:[],evidence:([range(0;45)|{evidence_id:("financial:"+tostring),operation:"FinancialStatement",data:{value:"10",unit:"元"}}]+[{evidence_id:"estimate",operation:"ConsensusExpectation",data:{epsavg:"2",epsavg_unit:"元/股",forecast_kind:"analyst_consensus_not_realized"}},{evidence_id:"valuation",operation:"AShareLiveQuote",data:{value:"10",unit:"倍"}},{evidence_id:"news",operation:"AShareAnnouncement",data:{title:"合成公告"}}])}' >"$tmp/balanced.json"
"$binary" workflow-context "$tmp/balanced.json" >"$tmp/balanced-context.json"
jq -e '(.evidence|length)==40 and (.evidence|map(.operation)|unique|length)==4 and .evidence_summary.omitted_evidence==8 and any(.evidence[];.data.epsavg_unit=="元/股")' "$tmp/balanced-context.json" >/dev/null
# 同一报告验收器：无效来源不能作为分阶段报告成功保存。
cat >"$tmp/report.json" <<'JSON'
{"title":"合成报告","summary":"有缺口","claims":[{"text":"值为12元","kind":"fact","evidence_ids":["synthetic:one"]}],"counter_view":"不能推导价格趋势","missing_data":["财务缺失"],"editorial":""}
JSON
"$binary" validate-report "$tmp/report.json" "$tmp/context.json"
jq '.claims[0].evidence_ids=["unknown"]' "$tmp/report.json" >"$tmp/bad-report.json"
if "$binary" validate-report "$tmp/bad-report.json" "$tmp/context.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
# 服务中断遗留running会被识别，已取证据不丢。
jq '.stages[5].status="running"|.status="running"' "$tmp/data/workflows/$id.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/workflows/$id.json"
kill "$server_pid"; wait "$server_pid" 2>/dev/null || true; server_pid=
start
test "$(request "$base/api/v1/workflows/$id")" = 200
jq -e '.stages[5].status=="failed" and .stages[5].model_status=="interrupted" and (.stages[5].evidence|length)==1' "$tmp/response" >/dev/null
jq -e '.progress.failed==1 and .progress.current_stage==null and .stages[5].activity=="finished" and .result==null' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/workflows")" = 200
jq -e '(.items|length)==1 and .items[0].total_stages==6 and (.stages|length)==6' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/industries/unknown/reports")" = 200
jq -e '.items==[] and (.stages|length)==5' "$tmp/response" >/dev/null
printf '%s' '{"stage":"shell","use_model":false}' >"$tmp/industry.json"
test "$(post "$tmp/industry.json" /api/v1/industries/unknown/research)" = 400
# 超过100条其他行业报告不能挤掉目标行业；同一行业各阶段的最新结果也须可重开。
mkdir -p "$tmp/data/industry-reports"
for stage in overview chain drivers risks summary; do
 jq -n --arg stage "$stage" '{id:("head-"+$stage),industry_id:"humanoid",stage:$stage,updated_at:"2025-01-01T00:00:00Z",status:"complete",evidence:[{evidence_id:("old:"+$stage)}],gaps:[]}' >"$tmp/data/industry-reports/head-$stage.json"
done
n=1
while [ "$n" -le 105 ]; do
 jq -n --arg id "other-$n" '{id:$id,industry_id:"other",stage:"summary",updated_at:"2026-01-01T00:00:00Z",status:"complete",evidence:[],gaps:[]}' >"$tmp/data/industry-reports/other-$n.json"
 n=$((n+1))
done
test "$(request "$base/api/v1/industries/humanoid/reports")" = 200
jq -e '(.items|length)==5 and all(.items[];.industry_id=="humanoid") and ([.items[].stage]|sort)==["chain","drivers","overview","risks","summary"]' "$tmp/response" >/dev/null
n=1
while [ "$n" -le 105 ]; do
 jq -n --arg id "repeated-$n" '{id:$id,industry_id:"humanoid",stage:"summary",updated_at:"2026-02-01T00:00:00Z",status:"complete",evidence:[],gaps:[]}' >"$tmp/data/industry-reports/repeated-$n.json"
 n=$((n+1))
done
test "$(request "$base/api/v1/industries/humanoid/reports")" = 200
jq -e '(.items|length)==100 and all(.items[];.industry_id=="humanoid") and ([.items[].stage]|unique|sort)==["chain","drivers","overview","risks","summary"] and any(.items[];.id=="head-overview") and (any(.items[];.id=="head-summary")|not)' "$tmp/response" >/dev/null
# 旧格式报告无需迁移即可重开；新Markdown只是已有经过校验字段的排版。
jq --slurpfile report "$tmp/report.json" '.stages[5].status="incomplete" | .stages[5].model_status="completed" | .stages[5].report=$report[0] | .stages[5].evidence=[{evidence_id:"synthetic:one",data:{value:"12",unit:"元"}}] | .stages[5].input_snapshot_id=("a"*64) | .stages[5].data_receipt={evidence_count:1} | del(.stages[5].activity,.stages[5].report_markdown)' "$tmp/data/workflows/$id.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/workflows/$id.json"
test "$(request "$base/api/v1/workflows/$id")" = 200
jq -e '.result.input_snapshot_id==("a"*64) and .result.data_receipt.evidence_count==1 and .result.is_final==true and .result.stage_id=="report" and (.result.report_markdown|contains("## 先看结论") and contains("## 判断依据") and contains("## 主要风险") and contains("## 接下来关注") and contains("值为12元") and contains("财务缺失")) and .progress.completed==0 and .stages[5].activity=="finished"' "$tmp/response" >/dev/null
jq -e '.stages[5].status=="incomplete" and .stages[5].model_status=="completed" and (.stages[5].report_markdown|type)=="string" and (.stages[5].gaps|length)>0' "$tmp/response" >/dev/null
# 不允许用陌生引用的旧报告充当结论；也不凭空生成替代文本。
jq '.stages[5].report.claims[0].evidence_ids=["unknown"]' "$tmp/data/workflows/$id.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/workflows/$id.json"
test "$(request "$base/api/v1/workflows/$id")" = 200
jq -e '.result==null and .stages[5].report_markdown==null and .stages[5].model_status=="completed"' "$tmp/response" >/dev/null
# 非最终阶段只能称为阶段结果；重跑该步会清除旧结果，不继续展示失效结论。
jq --slurpfile report "$tmp/report.json" '.stages[0].report=$report[0] | .stages[0].model_status="completed" | .stages[0].evidence=[{evidence_id:"synthetic:one",data:{value:"12",unit:"元"}}]' "$tmp/data/workflows/$id.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/workflows/$id.json"
test "$(request "$base/api/v1/workflows/$id")" = 200
jq -e '.result.is_final==false and .result.stage_id=="profile" and (.result.notice|contains("还不是综合结论"))' "$tmp/response" >/dev/null
test "$(post "$tmp/execute.json" "/api/v1/workflows/$id/stages/profile")" = 200
jq -e '.result==null and all(.stages[1:][];.status=="pending" and .report_markdown==null)' "$tmp/response" >/dev/null
# 行业研究公开展示真实中断状态，已取资料保留，不画完成勾。
cat >"$tmp/data/industry-reports/cccccccccccccccccccccccccccccccc.json" <<'JSON'
{"id":"cccccccccccccccccccccccccccccccc","industry_id":"running-test","stage":"overview","label":"行业概览","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z","status":"running","activity":"analyzing","evidence":[{"evidence_id":"synthetic:one"}],"gaps":[],"report":null}
JSON
test "$(request "$base/api/v1/industries/running-test/reports")" = 200
jq -e '.progress.total==5 and .progress.completed==0 and .progress.failed==1 and .progress.current_stage==null and .latest_result==null and .progress.stages[0].status=="failed" and .progress.stages[0].activity=="finished" and .items[0].model_status=="interrupted" and (.items[0].evidence|length)==1' "$tmp/response" >/dev/null
# 固定范围说明不再令已完成研究永久处于资料不全；真实失败仍保留。
jq --slurpfile report "$tmp/report.json" '.id="scope-notes" | .industry_id="scope-test" | .stage="overview" | .status="incomplete" | .activity="finished" | .model_status="completed" | .report=$report[0] | .evidence=[{evidence_id:"synthetic:one",source:"synthetic",data:{value:"12",unit:"元"}}] | .gaps=[{operation:"industry_research",reason_code:"bounded_public_sources",message:"行业链为项目研究框架"},{operation:"evidence",reason_code:"bounded_context",message:"模型使用有界样本"}]' "$tmp/data/industry-reports/cccccccccccccccccccccccccccccccc.json" >"$tmp/data/industry-reports/scope-notes.json"
test "$(request "$base/api/v1/industries/scope-test/reports")" = 200
jq -e '.progress.completed==1 and .progress.partial==0 and .items[0].status=="complete" and .items[0].gaps==[] and (.items[0].source_notes|length)==2' "$tmp/response" >/dev/null
jq '.gaps += [{operation:"ConceptValuation",reason_code:"source_unavailable",message:"合成取数失败"}]' "$tmp/data/industry-reports/scope-notes.json" >"$tmp/store.json"
mv "$tmp/store.json" "$tmp/data/industry-reports/scope-notes.json"
test "$(request "$base/api/v1/industries/scope-test/reports")" = 200
jq -e '.progress.partial==1 and .items[0].status=="incomplete" and (.items[0].gaps|length)==1' "$tmp/response" >/dev/null
# 行业前序研究更新后，下游旧总结只留在历史里，不冒充当前最终结论。
jq --slurpfile report "$tmp/report.json" '.id="summary-old" | .industry_id="refresh-test" | .stage="summary" | .status="incomplete" | .activity="finished" | .model_status="completed" | .report=$report[0]' "$tmp/data/industry-reports/cccccccccccccccccccccccccccccccc.json" >"$tmp/data/industry-reports/summary-old.json"
test "$(request "$base/api/v1/industries/refresh-test/reports")" = 200
jq -e '.latest_result.id=="summary" and (.latest_result.report_markdown|contains("值为12元"))' "$tmp/response" >/dev/null
jq '.id="overview-new" | .industry_id="refresh-test" | .stage="overview" | .status="incomplete" | .updated_at="2027-01-01T00:00:00Z" | .created_at="2027-01-01T00:00:00Z"' "$tmp/data/industry-reports/cccccccccccccccccccccccccccccccc.json" >"$tmp/data/industry-reports/overview-new.json"
test "$(request "$base/api/v1/industries/refresh-test/reports")" = 200
jq -e '.latest_result==null and .progress.stages[4].status=="pending" and .progress.stages[4].invalidated==true and any(.items[];.id=="summary-old" and .report_markdown!=null)' "$tmp/response" >/dev/null
cp "$tmp/data/workflows/$id.json" "$tmp/good.json"
jq '.stages[0].gaps=null' "$tmp/good.json" >"$tmp/data/workflows/$id.json"
test "$(request "$base/api/v1/workflows/$id")" = 503
jq -e '.error.code=="invalid_workflow"' "$tmp/response" >/dev/null
mv "$tmp/good.json" "$tmp/data/workflows/$id.json"
# 高频进度查询不重复传旧尝试的全文，完整记录和磁盘内容仍保留。
cp "$tmp/data/workflows/$id.json" "$tmp/before-compact.json"
test "$(request "$base/api/v1/workflows/$id?compact=true")" = 200
jq -e 'all(.stages[];has("history")|not)' "$tmp/response" >/dev/null
compact_bytes=$(wc -c <"$tmp/response" | tr -d ' ')
test "$(request "$base/api/v1/workflows/$id")" = 200
jq -e 'all(.stages[];has("history"))' "$tmp/response" >/dev/null
test "$compact_bytes" -lt "$(wc -c <"$tmp/response" | tr -d ' ')"
cmp "$tmp/before-compact.json" "$tmp/data/workflows/$id.json"
printf '%s\n' 'PASS: workflow stage order, source gaps, model failures, invalidation, history, privacy, evidence validation, real progress, Markdown conclusions, interrupted recovery'
