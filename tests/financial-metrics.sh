#!/bin/sh
# 生产Rust金融计算与证据审查；仅合成数据，无线上行情或模型调用。
set -eu
umask 077
cd "$(dirname "$0")/.."
python3 scripts/check-artifact-budget.py
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$PWD/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
jq -n '
 def row($id;$subject;$date;$value): {evidence_id:$id,operation:"FinancialStatement",instrument_id:"XSHG:600519",as_of:$date,data:{stockcode:"600519",finstatementsubject:$subject,date:$date,financevalue:$value,unit:"元",currency:"CNY",consolidation_scope:"consolidated",accountingmethod:"累计值"}};
 {symbol:"XSHG:600519",research_contract:{knowledge_cutoff:"2026-11-09T12:00:00Z"},warnings:[],evidence:[
 row("a";"归属于母公司所有者的净利润";"2024-12-31";"100"),
 row("b";"归属于母公司所有者的净利润";"2024-09-30";"60"),
 row("c";"归属于母公司所有者的净利润";"2025-03-31";"40"),
 row("d";"归属于母公司所有者的净利润";"2025-06-30";"70"),
 row("e";"归属于母公司所有者的净利润";"2025-09-30";"90"),
 row("f";"经营活动产生的现金流量净额";"2025-09-30";"-10"),
 row("g";"资产总计";"2025-09-30";"1000") ]}' >"$tmp/input"
"$binary" financial-metrics "$tmp/input" >"$tmp/out"
jq -e '
 any(.records[];.metric_id=="parent_net_profit" and .period_end=="2025-09-30" and .period_type=="quarter" and .value=="20") and
 any(.records[];.metric_id=="parent_net_profit" and .period_end=="2025-09-30" and .period_type=="ttm" and .value=="130" and .source_evidence_ids==["a","b","e"]) and
 any(.records[];.metric_id=="parent_net_profit_yoy" and .period_end=="2025-09-30" and .period_type=="ytd" and .value=="50") and
 all(.records[]|select(.metric_id=="total_assets");.period_type=="instant") and
 .checks[0].state=="divergent" and .pit_verified==false
' "$tmp/out" >/dev/null
# 缺前季不补零；混合范围、币种不参与TTM；未知口径仍可引用原值，但不能派生。
jq '.evidence|=map(select(.evidence_id!="d"))' "$tmp/input" >"$tmp/missing"
"$binary" financial-metrics "$tmp/missing" | jq -e 'all(.records[];(.period_end=="2025-09-30" and .period_type=="quarter")|not)' >/dev/null
jq '.evidence[0].data.consolidation_scope="parent"' "$tmp/input" >"$tmp/scope"
"$binary" financial-metrics "$tmp/scope" | jq -e 'all(.records[];(.period_end=="2025-09-30" and .period_type=="ttm")|not)' >/dev/null
jq '.evidence[0].data.currency="USD"' "$tmp/input" >"$tmp/currency"
"$binary" financial-metrics "$tmp/currency" | jq -e 'all(.records[];(.period_end=="2025-09-30" and .period_type=="ttm")|not)' >/dev/null
jq 'del(.evidence[4].data.accountingmethod)' "$tmp/input" >"$tmp/unknown"
"$binary" financial-metrics "$tmp/unknown" | jq -e 'any(.records[];.source_evidence_ids==["e"] and .status=="source_value") and any(.gaps[];.code=="financial_basis_unknown")' >/dev/null
# 同期修订冲突不按顺序选；错主体不能借任务证券兜底。
jq '.evidence += [(.evidence[4]|.evidence_id="revision"|.data.financevalue="99")]' "$tmp/input" >"$tmp/conflict"
"$binary" financial-metrics "$tmp/conflict" | jq -e 'any(.gaps[];.code=="financial_revision_conflict") and all(.records[];(.period_end=="2025-09-30" and .metric_id=="parent_net_profit" and .period_type=="ttm")|not)' >/dev/null
jq '.evidence[4].data.stockcode="000001"' "$tmp/input" >"$tmp/identity"
"$binary" financial-metrics "$tmp/identity" | jq -e 'any(.gaps[];.code=="financial_subject_mismatch")' >/dev/null
# 负/零基数独立展示，不输出貌似精确的增长百分比。
for base in 0 -60; do
 jq --arg base "$base" '.evidence[1].data.financevalue=$base' "$tmp/input" >"$tmp/base"
 "$binary" financial-metrics "$tmp/base" >"$tmp/base-out"
 jq -e 'any(.records[];.metric_id=="parent_net_profit_yoy" and .period_end=="2025-09-30" and .period_type=="ytd" and .value==null and (.status=="zero_base" or .status=="turned_profitable"))' "$tmp/base-out" >/dev/null
done
# 单位换算由Rust十进制处理，原值可追溯。
jq '.evidence[4].data.financevalue="0.009"|.evidence[4].data.unit="万元"' "$tmp/input" >"$tmp/unit"
"$binary" financial-metrics "$tmp/unit" | jq -e 'any(.records[];.metric_id=="parent_net_profit" and .period_end=="2025-09-30" and .period_type=="ytd" and .value=="90" and .original_value=="0.009" and .original_unit=="万元")' >/dev/null
# 新研究的财务数字必须绑定程序指标，派生值还须引用全部输入。
profit=$(jq -r '.records[]|select(.metric_id=="parent_net_profit" and .period_end=="2025-09-30" and .period_type=="ytd")|.id' "$tmp/out")
cash=$(jq -r '.records[]|select(.metric_id=="operating_cash_flow" and .period_end=="2025-09-30" and .period_type=="ytd")|.id' "$tmp/out")
jq -n --slurpfile s "$tmp/input" --arg p "$profit" --arg c "$cash" '{stage:"financials",snapshot:$s[0],report:{title:"合成财务研究",summary:"利润与现金回款存在背离。",claims:[{text:"归母利润原值90元。",kind:"fact",evidence_ids:["e"],metric_refs:[$p]},{text:"现金流原值-10元。",kind:"fact",evidence_ids:["f"],metric_refs:[$c]}],counter_view:"回款变化可能来自结算时点，不能据此认定违规。",missing_data:["资产负债风险仍需核对"],editorial:"",research_thesis:{statement:"盈利质量需继续验证",supporting_claims:[1],opposing_claims:[2],invalidation_condition:"后续同口径回款否定改善假设",follow_up:"核对下一次正式披露"},research_answers:[{question_id:"profit_quality",conclusion:"利润和现金流出现背离",state:"challenged",claim_numbers:[1,2]},{question_id:"financial_risk",conclusion:"尚未取得专项风险资料",state:"unresolved",claim_numbers:[]},{question_id:"aligned_cashflow",conclusion:"同期间回款背离",state:"challenged",claim_numbers:[1,2]}]}}' >"$tmp/audit"
"$binary" research-audit "$tmp/audit" | jq -e '.passed and .sufficiency=="partial" and .professional_review.research_state.financial_metrics.checks[0].state=="divergent"' >/dev/null
jq 'del(.report.claims[0].metric_refs)' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="financial_metric_reference_required")' >/dev/null
jq '.report.claims[0].metric_refs=["invented"]' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="invalid_metric_reference")' >/dev/null
jq '.report.claims[1].kind="inference"|.report.claims[1].text="预计增加999元"' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="numeric_not_in_cited_evidence")' >/dev/null
jq '.report.research_answers[1].state="supported"|.report.research_answers[1].claim_numbers=[1]' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="research_answer_not_supported")' >/dev/null
jq '.snapshot.evidence[0].available_at="2027-01-01T00:00:00Z"' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="future_evidence")' >/dev/null
jq '.snapshot.evidence[0].data.date="2027-12-31"' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="future_financial_period")' >/dev/null
jq '.report.research_answers[0].conclusion="盈利增加999元"' "$tmp/audit" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="narrative_numeric_without_evidence")' >/dev/null
ttm=$(jq -r '.records[]|select(.metric_id=="parent_net_profit" and .period_end=="2025-09-30" and .period_type=="ttm")|.id' "$tmp/out")
jq --arg m "$ttm" '.report.claims[0]={text:"TTM归母利润为130元",kind:"fact",evidence_ids:["a","b","e"],metric_refs:[$m]}' "$tmp/audit" >"$tmp/derived"
"$binary" research-audit "$tmp/derived" | jq -e '.passed' >/dev/null
jq '.report.claims[0].evidence_ids=["a","e"]' "$tmp/derived" >"$tmp/bad"
"$binary" research-audit "$tmp/bad" | jq -e '.passed==false and any(.issues[];.code=="invalid_metric_reference")' >/dev/null
# 完整覆盖且逐项答复才能标充分；模型不能只写一段总结替代问题核对。
jq -n '{stage:"profile",snapshot:{symbol:"XSHG:600519",research_contract:{knowledge_cutoff:"2026-11-09T12:00:00Z"},evidence:[{evidence_id:"p",operation:"CompanyBasicInfo",data:{businessmajor:"合成业务"}},{evidence_id:"q",operation:"MainOperIncData",data:{summary:"合成业务的反方经营线索"}}]},report:{title:"合成公司研究",summary:"主营业务有反方线索，需持续核对",claims:[{text:"公司披露了主营业务",kind:"fact",evidence_ids:["p"]},{text:"经营线索限制当前判断",kind:"inference",evidence_ids:["q"]}],counter_view:"反方线索有待下次披露检验",missing_data:[],editorial:"",research_thesis:{statement:"当前业务假设需要验证",supporting_claims:[1],opposing_claims:[2],invalidation_condition:"主营持续性受到后续披露否定",follow_up:"下一次经营数据发布后复核"},research_answers:[{question_id:"business",conclusion:"取得主营资料",state:"supported",claim_numbers:[1]},{question_id:"business_validation",conclusion:"取得相反经营线索",state:"challenged",claim_numbers:[2]}]}}' >"$tmp/complete"
"$binary" research-audit "$tmp/complete" | jq -e '.passed and .sufficiency=="complete" and .professional_review.thesis_state=="challenged"' >/dev/null
jq 'del(.report.research_answers)' "$tmp/complete" >"$tmp/partial"
"$binary" research-audit "$tmp/partial" | jq -e '.passed and .sufficiency=="partial"' >/dev/null
jq '{stage:"financials",snapshot:(.snapshot|.evidence[0].data.industrysw="银行"|.evidence+=[{evidence_id:"bank",operation:"FinInstSpecialIndicator",data:{indicator:"合成金融专项指标"}}])}' "$tmp/complete" >"$tmp/bank"
"$binary" research-status "$tmp/bank" | jq -e '.sector_method=="financial_institution" and ([.questions[].id]|sort)==["institution_asset_quality","institution_return"] and (.financial_metrics.checks|length)==0 and all(.questions[];.id!="aligned_cashflow")' >/dev/null
python3 scripts/check-artifact-budget.py
printf '%s\n' 'PASS: 财务期间、十进制单季/TTM、增速边界、现金流背离、修订/主体/范围/币种、指标引用、问题完成条件与未来证据。'
