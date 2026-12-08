#!/bin/sh
# 合成模型响应的反例验收；不读取Key，不发网络请求。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary=target/debug/sparkdata-studio
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
printf '%s' '{"evidence":[{"evidence_id":"metric:rsi14","value":"50"}]}' >"$tmp/snapshot.json"
cat >"$tmp/report.json" <<'JSON'
{"title":"合成样本核验","summary":"RSI14为50。","claims":[{"text":"RSI14为50","kind":"fact","evidence_ids":["metric:rsi14"]}],"counter_view":"合成样本不能代表市场。","missing_data":["企业质量","估值空间","宏观事件"],"editorial":"时位仅作为文化解释，不具有已证实的价格预测作用。"}
JSON
jq -n --slurpfile r "$tmp/report.json" '{id:"synthetic-completion",choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}],usage:{prompt_tokens:0,completion_tokens:0,total_tokens:0}}' >"$tmp/completion.json"
"$binary" validate-completion "$tmp/completion.json" "$tmp/snapshot.json"
checks=1
reject() {
  if "$binary" "$1" "$tmp/bad.json" "$tmp/snapshot.json" >"$tmp/out" 2>"$tmp/error"; then
    printf 'FAIL: accepted invalid model case: %s\n' "$3" >&2; exit 1
  fi
  grep -Fx "$2" "$tmp/error" >/dev/null
  checks=$((checks+1))
}
for reason in length content_filter tool_calls function_call unknown ''; do
  jq --arg reason "$reason" '.choices[0].finish_reason=$reason' "$tmp/completion.json" >"$tmp/bad.json"
  code=model_incomplete
  if [ "$reason" = length ]; then code=model_truncated; fi
  reject validate-completion "$code" "finish_reason=$reason"
done
jq 'del(.choices[0].finish_reason)' "$tmp/completion.json" >"$tmp/bad.json"
reject validate-completion model_incomplete missing_finish_reason
jq '.choices[0].message.content=null' "$tmp/completion.json" >"$tmp/bad.json"
reject validate-completion model_empty empty_content
jq '.choices[0].message.content="```json {} ```"' "$tmp/completion.json" >"$tmp/bad.json"
reject validate-completion model_invalid_json markdown_instead_of_json
for mutation in '.extra="injected"' 'del(.counter_view)' '.claims[0].extra=true' '.missing_data="unknown"'; do
  jq "$mutation" "$tmp/report.json" >"$tmp/bad.json"
  reject validate-report model_schema_invalid "$mutation"
done
for mutation in '.title=" "' '.summary=""' '.counter_view=""' '.claims=[]' '.claims=[range(16)|{text:"x",kind:"fact",evidence_ids:["metric:rsi14"]}]' '.title=("x"*501)' '.summary=("x"*8001)' '.editorial=("x"*10001)' '.missing_data=[range(21)|"unknown"]'; do
  jq "$mutation" "$tmp/report.json" >"$tmp/bad.json"
  reject validate-report model_output_invalid "$mutation"
done
for mutation in '.claims[0].text=""' '.claims[0].text=("x"*3001)' '.claims[0].kind="order"' '.claims[0].evidence_ids=[]' '.claims[0].evidence_ids=["fabricated"]' '.claims[0].evidence_ids=["metric:rsi14","fabricated"]'; do
  jq "$mutation" "$tmp/report.json" >"$tmp/bad.json"
  reject validate-report model_evidence_invalid "$mutation"
done
# 有效推断可以引用证据；JSON引用校验不等于对文字的语义事实核验。
jq '.claims[0].kind="inference"' "$tmp/report.json" >"$tmp/inference.json"
"$binary" validate-report "$tmp/inference.json" "$tmp/snapshot.json"
checks=$((checks+1))
jq '.journal={note:"PRIVATE_SENTINEL"} | .holdings={quantity:999} | .api_key="SYNTHETIC_SENTINEL" | .series=[{close:"123456789"}] | .research_contract={version:"financial-research-v1",journal:"PRIVATE_SENTINEL",nested:{note:"PRIVATE_SENTINEL"}}' "$tmp/snapshot.json" >"$tmp/private.json"
"$binary" model-context "$tmp/private.json" >"$tmp/context.json"
jq -e 'keys==["adjustment","as_of","conflicts","dimensions","evidence","evidence_summary","name","research_contract","stage_memos","symbol","warnings"] and .research_contract=={version:"financial-research-v1"}' "$tmp/context.json" >/dev/null
if grep -Eq 'PRIVATE_SENTINEL|SYNTHETIC_SENTINEL|123456789' "$tmp/context.json"; then exit 1; fi
checks=$((checks+1))
printf 'PASS: %s model response/schema/evidence/privacy cases. No external model called.\n' "$checks"

# 模型短引用严格还原为原始ID；不猜测、不放行未知引用。
"$binary" model-cited-context "$tmp/private.json" >"$tmp/cited"
jq -e '.allowed_evidence_ids==["E001"] and .evidence[0].evidence_id=="E001" and (has("journal")|not)' "$tmp/cited" >/dev/null
jq '.choices[0].message.content|=(fromjson|.claims[0].evidence_ids=["E001"]|tojson)' "$tmp/completion.json" >"$tmp/short-completion"
"$binary" model-cited-completion "$tmp/short-completion" "$tmp/snapshot.json" | jq -e '.claims[0].evidence_ids==["metric:rsi14"]' >/dev/null
for ref in E999 wf:invented;do
 jq --arg ref "$ref" '.choices[0].message.content|=(fromjson|.claims[0].evidence_ids=[$ref]|tojson)' "$tmp/completion.json" >"$tmp/unknown-completion"
 if "$binary" model-cited-completion "$tmp/unknown-completion" "$tmp/snapshot.json" >/dev/null 2>&1;then exit 1;fi
done
jq '.evidence[0].evidence_id="E001"' "$tmp/snapshot.json" >"$tmp/collision"
"$binary" model-cited-context "$tmp/collision" | jq -e '.allowed_evidence_ids==["EE001"]' >/dev/null
printf '%s\n' 'PASS: exact short citation mapping, collision handling and unknown citation rejection.'
