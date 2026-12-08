#!/bin/sh
# 只运行生产执行核心和合成响应，不联网、不加载真实配置。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
printf '%s' '{"action":"catalog","query":"","limit":50}' >"$tmp/input"
"$binary" agent-skill-check "$tmp/input" >"$tmp/catalog"
jq -e '.catalog_count==197 and (.categories|length)==8 and ([.categories[].operation_count]|add)==197' "$tmp/catalog" >/dev/null
printf '%s' '{"action":"catalog","query":"基本资料"}' >"$tmp/input"
"$binary" agent-skill-check "$tmp/input" | jq -e 'any(.items[];.operation=="CompanyBasicInfo")' >/dev/null
printf '%s' '{"action":"reference","skill":"sparkdata-market-data","section":"operations"}' >"$tmp/input"
"$binary" agent-skill-check "$tmp/input" | jq -e '(.text|contains("CompanyBasicInfo"))' >/dev/null
limits='{"max_model_turns":6,"max_tool_calls":6,"max_seconds":10,"max_context_bytes":64000,"max_tool_result_bytes":9000,"max_argument_bytes":6000,"max_total_tokens":1000,"parallel_reads":2}'
jq -n --argjson limits "$limits" '
 def answer: {choices:[{finish_reason:"stop",message:{content:({action:"answer",text:"合成引用已核对",evidence_ids:["e1","e2"]}|tojson)}}],usage:{total_tokens:2}};
 {limits:$limits,delay_ms:20,tools:[{name:"readA",read_only:true},{name:"readB",read_only:true}],evidence_tools:["readA","readB"],outputs:{readA:{value:"10",unit:"元"},readB:{value:"12",unit:"元"}},responses:[{choices:[{finish_reason:"tool_calls",message:{tool_calls:[{id:"call_a",type:"function",function:{name:"readA",arguments:"{}"}},{id:"call_b",type:"function",function:{name:"readB",arguments:"{}"}}]}}],usage:{total_tokens:2}},answer]}' >"$tmp/native"
"$binary" harness-run "$tmp/native" >"$tmp/out"
jq -e '.ok and .tool_calls==2 and .max_parallel==2 and ([.trace[]|select(.kind=="tool")|.evidence_id]==["e1","e2"]) and ([.model_inputs[1][]|select(.role=="tool")]|length)==2' "$tmp/out" >/dev/null
jq '.tools[1].read_only=false' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="agent_batch_write" and .tool_calls==0' >/dev/null
jq '.responses[0].choices[0].message.tool_calls[1].function.name="shell"' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="unknown_agent_tool" and .tool_calls==0' >/dev/null
jq '.limits.max_total_tokens=1' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="agent_budget_exhausted" and .tool_calls==0' >/dev/null
jq '.trace=[{kind:"tool",status:"running",tool:"readA",arguments:{}}]' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="agent_uncertain_checkpoint" and .tool_calls==0' >/dev/null
jq '.responses[0].choices[0].message.tool_calls[1].id="call_a"' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="agent_tool_schema" and .tool_calls==0' >/dev/null
jq '.responses[1]=.responses[0]' "$tmp/native" >"$tmp/bad"
"$binary" harness-run "$tmp/bad" | jq -e '.ok==false and .error=="agent_loop_stopped" and .tool_calls==2' >/dev/null
jq '.limits.max_context_bytes=16000 | .limits.max_tool_result_bytes=16000 | .outputs={readA:{items:[range(0;8)|{text:("a"*1400),value:"10"}]},readB:{items:[range(0;8)|{text:("b"*1400),value:"12"}]}}' "$tmp/native" >"$tmp/large"
"$binary" harness-run "$tmp/large" >"$tmp/out"
jq -e '.ok and any(.trace[];.kind=="context" and .status=="compacted") and all(.model_inputs[];(tojson|utf8bytelength)<=16000)' "$tmp/out" >/dev/null
jq '.outputs.readA={items:[range(0;100)|{text:("公开资料"*500),value:"10"}]}' "$tmp/native" >"$tmp/large"
"$binary" harness-run "$tmp/large" >"$tmp/out"
jq -e '.ok and any(.trace[];.kind=="tool" and .result.partial==true and .result.data.items[0].value=="10")' "$tmp/out" >/dev/null
jq -n '{stage:"financials",snapshot:{evidence:[{evidence_id:"f1",operation:"FinancialStatement",as_of:"2026-10-16T07:00:00Z",data:{financevalue:"10.00",unit:"元"}}],warnings:[]},report:{title:"合成证据审查",summary:"只是测试",claims:[{text:"2026年10月16日的原值为10元",kind:"fact",evidence_ids:["f1"]}],counter_view:"样本不足，无法作投资结论。",missing_data:[],editorial:""}}' >"$tmp/audit"
"$binary" research-audit "$tmp/audit" | jq -e '.passed and .coverage[0].state=="sample_available"' >/dev/null
jq '.report.claims[0].text="2026H1和2026Q2记录的原值为10元"' "$tmp/audit" >"$tmp/period"
"$binary" research-audit "$tmp/period" | jq -e '.passed' >/dev/null
jq '.report.claims[0].text="所引资料E001记录的原值为10元"' "$tmp/audit" >"$tmp/citation-label"
"$binary" research-audit "$tmp/citation-label" | jq -e '.passed' >/dev/null
jq '.report.claims[0].text="截至2026-10-16 07:00:00+00:00，原值为10元"' "$tmp/audit" >"$tmp/timestamp"
"$binary" research-audit "$tmp/timestamp" | jq -e '.passed' >/dev/null
jq '.report.claims[0].text="原值为999元"'    "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and .issues[0].code=="numeric_not_in_cited_evidence"' >/dev/null
jq '.report.claims[0].evidence_ids=["invented"]' "$tmp/audit" >"$tmp/bad"
if "$binary" research-audit "$tmp/bad" >/dev/null 2>&1;then exit 1;fi
# 新资料按追加顺序编号；字典排序不能改变前面已经引用的编号。
jq -n '{evidence:[{evidence_id:"z:last",data:{value:"10"}},{evidence_id:"b:second",data:{value:"20"}}]}' >"$tmp/aliases"
"$binary" model-cited-context "$tmp/aliases" >"$tmp/old-aliases"
jq '.evidence += [{evidence_id:"a:new",data:{value:"30"}}]' "$tmp/aliases" >"$tmp/more-aliases"
"$binary" model-cited-context "$tmp/more-aliases" | jq -e --slurpfile old "$tmp/old-aliases" '.evidence[0:2]==$old[0].evidence' >/dev/null
# 证据归档不因初始取样丢失；合法单位展示由Rust计算，私人字段仍被投影排除。
jq -n '{evidence:[range(0;70)|{evidence_id:("evidence-"+tostring),operation:"ConsensusExpectation",data:{opincomeavg:"17671000",opincomeavg_unit:"万元",pnetprofitavg:"8414950.78",pnetprofitavg_unit:"万元",portfolio:"PRIVATE_SENTINEL"}}]}' >"$tmp/archive"
"$binary" research-archive "$tmp/archive" >"$tmp/archive-out"
jq -e '(.evidence|length)==70 and .evidence[0].data.display_amounts.pnetprofitavg.value=="841.50" and .evidence[0].data.display_amounts.opincomeavg.value=="1767.10" and all(.evidence[];.data.portfolio==null)' "$tmp/archive-out" >/dev/null
"$binary" research-initial-context "$tmp/archive-out" | jq -e '(.evidence|length)<70 and (.evidence_index|length)==70' >/dev/null
printf '%s\n' 'PASS: 8大模块197公开目录、渐进读取、原生调用、并行边界、预算、重复与未知结果、结构化上下文、引用和数值审校。'
