#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
cat >"$tmp/valuation" <<'JSON'
{
 "meta":{"request_id":"synthetic-valuation"},
 "data":{"payload":{"raw":{"success":true,"data":{"data":{
   "rows":[{"conceptobject":"123","industryname":"合成概念","enddate":"2026-10-15","totalmv":12,"pettm":20,"pblf":2,"private":"PRIVATE_SENTINEL"}],
   "attributes":{"queryfound":"1"}
 }}}}}
}
JSON
"$binary" industry-source-normalize ConceptValuation "$tmp/valuation" >"$tmp/normalized"
jq -e '.status=="available" and .rows[0].pettm==20 and .rows[0].totalmv_unit=="亿元" and .total==1 and (.rows[0]|has("private")|not)' "$tmp/normalized" >/dev/null
# 多概念的最新值优先于同一概念的旧值，避免模型只看到首个概念。
jq '.data.payload.raw.data.data.rows=[{industryname:"概念甲",enddate:"2026-10-15",pettm:10},{industryname:"概念甲",enddate:"2026-10-14",pettm:11},{industryname:"概念乙",enddate:"2026-10-15",pettm:20}]' "$tmp/valuation" >"$tmp/multi"
"$binary" industry-source-normalize ConceptValuation "$tmp/multi" >"$tmp/multi-normalized"
jq -e '.rows[0].industryname=="概念甲" and .rows[1].industryname=="概念乙" and .rows[2].enddate=="2026-10-14"' "$tmp/multi-normalized" >/dev/null
jq '.meta.request_id="synthetic-chain" | .data.payload.raw.data.data.rows=[{themechain:({themename:"合成产业",nodes:{"上游":[{nodecode:"n1",nodename:"核心部件",children:[{nodename:"零件A",children:[]}]}],"下游":[{nodecode:"n3",nodename:"应用"}],"中游":[{nodecode:"n2",nodename:"制造"}]},private:"PRIVATE_SENTINEL"}|tojson)}]' "$tmp/valuation" >"$tmp/chain"
"$binary" industry-source-normalize ThemeChainList "$tmp/chain" >"$tmp/chain-normalized"
jq -e '.rows[0].theme_name=="合成产业" and .rows[0].stage=="上游" and .rows[0].name=="核心部件" and .rows[0].keywords==["零件A"] and .rows[0].source=="online_sparkdata" and [.rows[].stage]==["上游","中游","下游"]' "$tmp/chain-normalized" >/dev/null
jq '.data.payload.raw.data.data.rows[0].themechain="bad-json"' "$tmp/chain" >"$tmp/bad"
if "$binary" industry-source-normalize ThemeChainList "$tmp/bad" >"$tmp/out" 2>&1; then exit 1; fi
jq -n --slurpfile valuation "$tmp/normalized" --slurpfile chain "$tmp/chain-normalized" '{id:"synthetic",name:"合成行业",constituents:[],news:[],source_notes:["当前主题的范围说明"],warnings:["RSS仅为公开线索"],data_gaps:[],research_sources:[$valuation[0],$chain[0]],private:"PRIVATE_SENTINEL"}' >"$tmp/industry"
"$binary" industry-evidence "$tmp/industry" >"$tmp/invalid-command" 2>&1 && exit 1
"$binary" industry-evidence overview "$tmp/industry" >"$tmp/evidence"
jq -e '.gaps==[] and (.source_notes|length)>0 and any(.evidence[];.operation=="ConceptValuation" and .data.pettm=="20") and (any(.evidence[];.operation=="ThemeChainList")|not)' "$tmp/evidence" >/dev/null
"$binary" workflow-context "$tmp/evidence" >"$tmp/context"
jq -e 'any(.evidence[];.operation=="ConceptValuation" and .data.totalmv_unit=="亿元") and (.evidence_summary.scope_notes|length)>0 and .warnings==[]' "$tmp/context" >/dev/null
if grep -q PRIVATE_SENTINEL "$tmp/context" "$tmp/normalized" "$tmp/chain-normalized"; then exit 1; fi
"$binary" industry-evidence chain "$tmp/industry" >"$tmp/evidence"
jq -e '.gaps==[] and any(.evidence[];.operation=="ThemeChainList" and .source=="online_sparkdata")' "$tmp/evidence" >/dev/null
jq '.research_sources[0]={operation:"ConceptValuation",status:"unavailable",rows:[],code:"market_feature_not_purchased",message:"合成订阅错误"}' "$tmp/industry" >"$tmp/missing"
"$binary" industry-evidence overview "$tmp/missing" >"$tmp/evidence"
jq -e 'any(.gaps[];.operation=="ConceptValuation" and .reason_code=="market_feature_not_purchased")' "$tmp/evidence" >/dev/null
jq -e '(.items|length)==20 and all(.items[];(.concepts|length)>0 and (.theme_chains|length)>0 and (.research_keyword|length)>0)' resources/industries.json >/dev/null
printf '%s\n' 'PASS: industry source fields, units, real chain parsing, stage relevance, bounded-scope notes, actual failures and privacy projection.'
