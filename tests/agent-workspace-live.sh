#!/bin/sh
# 显式真实模型验收，仅发送合成文档/图片，使用隔离数据目录。
set -eu
umask 077
cd "$(dirname "$0")/.."
[ "${RUN_LIVE_MODEL:-0}" = 1 ] || { printf '%s\n' 'SKIP: set RUN_LIVE_MODEL=1 to test selected synthetic attachments with your model.';exit 0; }
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
root="$(pwd)/target/tests/research-v18/live-workspace-$(date +%Y%m%d%H%M%S)"
mkdir -p "$root/data";pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi; }
trap cleanup EXIT HUP INT TERM
export APP_DATA_DIR="$root/data"
base=http://127.0.0.1:18845
"$binary" serve --bind 127.0.0.1:18845 >"$root/server.log" 2>&1 & pid=$!
i=0;until curl --noproxy '*' -fsS "$base/api/v1/status" >/dev/null 2>&1;do i=$((i+1));test "$i" -lt 100;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"api"}' "$base/api/v1/settings" >/dev/null
jq -n '{format:"xlsx",title:"合成公司季度数据",columns:["项目","合成甲","合成乙"],rows:[["收入（万元）","100.25","80.50"],["净利润（万元）","10.10","-2.20"]],source:"软件验收的合成数据，不是真实证券"}' >"$root/spec.json"
"$binary" document-create "$root/spec.json" "$root/synthetic.xlsx"
base64 <"$root/synthetic.xlsx" | tr -d '\n' >"$root/base64"
jq -n --rawfile data "$root/base64" '{id:"11111111111111111111111111111111",name:"合成公司数据.xlsx",data_base64:$data}' >"$root/upload.json"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$root/upload.json" "$base/api/v1/agent/files" >"$root/upload-result.json"
jq -n '{id:"22222222222222222222222222222222",text:"这是合成测试数据，不要联网查行情。只依据所选Excel，简述甲乙差异并分别生成：一份XLSX对照表、一份DOCX简报、一份中文PDF简报、一张SVG净利润柱状图。保留原始小数和单位，来源写本次合成附件。不要做提醒或修改自选。",attachments:["11111111111111111111111111111111"]}' >"$root/message.json"
curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary @"$root/message.json" "$base/api/v1/agent/messages" >/dev/null
i=0;while :;do
 curl --noproxy '*' -fsS "$base/api/v1/agent?details=true" >"$root/state.json"
 status=$(jq -r '.items[]|select(.id=="22222222222222222222222222222222")|.status' "$root/state.json")
 case "$status" in complete|failed|interrupted)break;;esac
 i=$((i+1));if [ "$i" -gt 220 ];then printf '%s\n' 'TIMEOUT: live workspace still running';exit 1;fi;sleep 2
done
curl --noproxy '*' -fsS "$base/api/v1/agent/files" >"$root/files.json"
jq '{items:[.items[]|{status,reply,tools:[.trace[]|select(.kind=="tool")|{tool,status,error:.result.error}],models:[.trace[]|select(.kind=="model")|{status,usage,request_id}]}]}' "$root/state.json" >"$root/summary.json"
cat "$root/summary.json"
jq -e '.items[0].status=="complete"' "$root/state.json" >/dev/null
jq -e '[.items[]|select(.kind=="generated")|.name|split(".")[-1]]|sort==["docx","pdf","svg","xlsx"]' "$root/files.json" >/dev/null
printf 'PASS: live attachment read and four generated files. Evidence: %s\n' "$root"
