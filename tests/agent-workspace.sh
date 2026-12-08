#!/bin/sh
# 合成文档、隔离数据库与模型替身；不调用真实行情/模型，不写日常记录。
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/data"
# 六种导出格式：真实文件结构、中文、原值和注入内容。
for format in txt csv xlsx docx pdf svg;do
 jq -n --arg format "$format" '{format:$format,title:"合成股票研究",text:"贵州茅台：仅用于测试，不是真实行情。",columns:["股票","价格"],rows:[["贵州茅台","1234.50"],["=1+2","-8.25"]],source:"用户提供的合成表格",chart:{kind:"bar",labels:["样本甲","样本乙"],values:[10,-5],unit:"合成值"}}' >"$tmp/export"
 "$binary" document-create "$tmp/export" "$tmp/result.$format"
 test -s "$tmp/result.$format"
 case "$format" in
  svg) grep -q '&' "$tmp/result.svg" && exit 1 || true;grep -q '<rect' "$tmp/result.svg";;
  *) "$binary" document-read "$format" "$tmp/result.$format" >"$tmp/parsed";jq -e '.text|contains("贵州茅台")' "$tmp/parsed" >/dev/null;;
 esac
done
grep -q "'=1+2" "$tmp/result.csv"
unzip -p "$tmp/result.xlsx" xl/worksheets/sheet1.xml >"$tmp/sheet"
if grep -q '<f>' "$tmp/sheet";then exit 1;fi
test "$(wc -c <"$tmp/result.pdf")" -lt 1000000
if command -v pdftoppm >/dev/null 2>&1;then pdftoppm -f 1 -singlefile -scale-to 900 -png "$tmp/result.pdf" "$tmp/pdf" >/dev/null 2>&1;test -s "$tmp/pdf.png";fi
if [ -n "${DOCUMENT_QA_DIR:-}" ];then mkdir -p "$DOCUMENT_QA_DIR";cp "$tmp"/result.* "$DOCUMENT_QA_DIR/";if [ -f "$tmp/pdf.png" ];then cp "$tmp/pdf.png" "$DOCUMENT_QA_DIR/";fi;fi
# 模型替身必须实际读取所选附件，再生成文件。跨消息猜编号不能读取。
cat >"$tmp/bin/codex" <<'MOCK'
#!/bin/sh
case "$1" in --version) echo 'codex synthetic';exit 0;;login)exit 0;;esac
dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
cat >"$dir/input";sed '1d' "$dir/input" >"$dir/messages"
text=$(jq -r '[.[]|.content|fromjson?|.current_user_message? //empty]|first' "$dir/messages")
read=$(jq '[.[]|.content|fromjson?|select(.tool=="attachment_read")]|length' "$dir/messages")
created=$(jq '[.[]|.content|fromjson?|select(.tool=="artifact_create")]|length' "$dir/messages")
case "$text" in
 合成分页) if [ "$read" = 0 ];then id=$(jq -r '[.[]|.content|fromjson?|.selected_attachments[0].id? //empty]|first' "$dir/messages");body=$(jq -nc --arg id "$id" '{action:"tool",tool:"attachment_read",arguments:{file_id:$id}}');else body='{"action":"answer","text":"已阅读当前片段。","evidence_ids":["e1"]}';fi;;
 合成加入自选) body='{"action":"tool","tool":"app_propose","arguments":{"action":"watchlist_add","target":"XSHG:601318"}}';;
 合成越界读取*) id=${text#合成越界读取 };if [ "$read" = 0 ];then body=$(jq -nc --arg id "$id" '{action:"tool",tool:"attachment_read",arguments:{file_id:$id}}');else body='{"action":"answer","text":"不能读取本次未选定的附件。","evidence_ids":[]}';fi;;
 *) if [ "$read" = 0 ];then
      id=$(jq -r '[.[]|.content|fromjson?|.selected_attachments[0].id? //empty]|first' "$dir/messages")
      body=$(jq -nc --arg id "$id" '{action:"tool",tool:"attachment_read",arguments:{file_id:$id}}')
    elif [ "$created" = 0 ];then
      body='{"action":"tool","tool":"artifact_create","arguments":{"format":"docx","title":"合成附件摘要","text":"已读取合成附件，样本价格1234.50。","source":"本次用户所选合成文件"}}'
    else body='{"action":"answer","text":"合成摘要文件已生成，请核对附件。","evidence_ids":["e1"]}';fi;;
esac
jq -nc --arg text "$body" '{type:"item.completed",item:{type:"agent_message",text:$text}},{type:"turn.completed",usage:{input_tokens:10,output_tokens:10}}'
MOCK
chmod 700 "$tmp/bin/codex"
export PATH="$tmp/bin:$PATH" APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/key" LLM_API_KEY_FILE="$tmp/no-model"
printf synthetic-workspace >"$tmp/key"
jq -n '{path:"/v1/instruments/XSHG:601318",response:{data:{instrument_id:"XSHG:601318",name:"合成保险",asset_class:"equity",exchange:"XSHG"},meta:{source:"synthetic"}}}' >"$tmp/seed"
"$binary" data-cache-fixture "$tmp/seed" >/dev/null
base=http://127.0.0.1:18844
"$binary" serve --bind 127.0.0.1:18844 >"$tmp/server.log" 2>&1 & pid=$!
i=0;until curl --noproxy '*' -fsS "$base/api/v1/agent" >/dev/null 2>&1;do i=$((i+1));test "$i" -lt 100;sleep .1;done
curl --noproxy '*' -fsS -X PUT -H 'Content-Type: application/json' -d '{"model_provider":"codex"}' "$base/api/v1/settings" >/dev/null
post(){ curl --noproxy '*' -fsS -H 'Content-Type: application/json' --data-binary "@$1" "$base$2"; }
wait_for(){ i=0;until curl --noproxy '*' -fsS "$base/api/v1/agent?details=true" >"$tmp/state" && jq -e --arg id "$1" '.items[]|select(.id==$id)|.status=="complete"' "$tmp/state" >/dev/null;do i=$((i+1));if [ "$i" -gt 200 ];then jq '.items|map({id,status,reply})' "$tmp/state";exit 1;fi;sleep .1;done; }
file=11111111111111111111111111111111
base64 <"$tmp/result.xlsx" | tr -d '\n' >"$tmp/encoded"
jq -n --arg id "$file" --rawfile b "$tmp/encoded" '{id:$id,name:"合成表格.xlsx",data_base64:$b}' >"$tmp/upload"
post "$tmp/upload" /api/v1/agent/files >"$tmp/file"
jq -e '.kind=="document" and .sheets[0].name=="研究数据"' "$tmp/file" >/dev/null
post "$tmp/upload" /api/v1/agent/files | jq -e --arg id "$file" '.id==$id' >/dev/null
# 即使知道文件编号，也不能下载其他助手身份的文件。
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE agent_files SET scope='foreign-user' WHERE id='$file';"
code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' "$base/api/v1/agent/files/$file");test "$code" = 400
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE agent_files SET scope='local' WHERE id='$file';"
id=22222222222222222222222222222222
jq -n --arg id "$id" --arg file "$file" '{id:$id,text:"合成附件生成",attachments:[$file]}' >"$tmp/message"
post "$tmp/message" /api/v1/agent/messages >/dev/null;wait_for "$id"
jq -e --arg id "$id" '.items[]|select(.id==$id)|any(.trace[];.tool=="attachment_read" and (.result.text // "" |contains("1234.50")))' "$tmp/state" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/agent/files" >"$tmp/files"
generated=$(jq -r '.items[]|select(.kind=="generated")|.id' "$tmp/files")
curl --noproxy '*' -fsS "$base/api/v1/agent/files/$generated" | jq -r '.data_base64' | base64 -d >"$tmp/download.docx"
"$binary" document-read docx "$tmp/download.docx" | jq -e '.text|contains("1234.50")' >/dev/null
# 同编号不能悄悄换附件，删除文件之后其他会话不能读。
jq '.attachments=[]' "$tmp/message" >"$tmp/conflict"
code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/conflict" "$base/api/v1/agent/messages");test "$code" = 400
id=33333333333333333333333333333333
jq -n --arg id "$id" --arg file "$file" '{id:$id,text:("合成越界读取 "+$file)}' >"$tmp/message"
post "$tmp/message" /api/v1/agent/messages >/dev/null;wait_for "$id"
jq -e --arg id "$id" '.items[]|select(.id==$id)|any(.trace[];.tool=="attachment_read" and .status=="failed" and .result.error.code=="attachment_missing")' "$tmp/state" >/dev/null
id=44444444444444444444444444444444
jq -n --arg id "$id" '{id:$id,text:"合成加入自选"}' >"$tmp/message"
post "$tmp/message" /api/v1/agent/messages >/dev/null;wait_for "$id"
code=$(jq -r '.operations[]|select(.status=="pending")|.code' "$tmp/state")
curl --noproxy '*' -fsS "$base/api/v1/watchlist" | jq -e 'all(.items[];.symbol!="XSHG:601318")' >/dev/null
id=55555555555555555555555555555555
jq -n --arg id "$id" --arg code "$code" '{id:$id,text:("执行 "+$code)}' >"$tmp/message"
post "$tmp/message" /api/v1/agent/messages >/dev/null;wait_for "$id"
curl --noproxy '*' -fsS "$base/api/v1/watchlist" | jq -e '[.items[]|select(.symbol=="XSHG:601318")]|length==1' >/dev/null
jq '.id="66666666666666666666666666666666"' "$tmp/message" >"$tmp/repeat";post "$tmp/repeat" /api/v1/agent/messages >/dev/null;wait_for 66666666666666666666666666666666
jq -e '.operations[]|.status=="complete"' "$tmp/state" >/dev/null
curl --noproxy '*' -fsS -X DELETE "$base/api/v1/agent/files/$file" | jq -e '.removed' >/dev/null
code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' "$base/api/v1/agent/files/$file");test "$code" = 400
# 非支持格式和路径名必须拒绝，不读取模型，也不执行文件内容。
for name in 'run.sh' '../x.txt' 'legacy.doc';do
 jq --arg name "$name" '.id="77777777777777777777777777777777"|.name=$name' "$tmp/upload" >"$tmp/bad"
 code=$(curl --noproxy '*' -sS -o "$tmp/error" -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @"$tmp/bad" "$base/api/v1/agent/files");test "$code" = 400
done
# 超过默认16KB请求体的中文附件可上传；分页按实际返回字数推进，不跳过被预算截断的内容。
awk 'BEGIN{for(i=0;i<4000;i++)printf "资料"}' >"$tmp/long.txt"
base64 <"$tmp/long.txt" | tr -d '\n' >"$tmp/encoded"
jq -n --rawfile b "$tmp/encoded" '{id:"88888888888888888888888888888888",name:"分页资料.txt",data_base64:$b}' >"$tmp/upload-long"
post "$tmp/upload-long" /api/v1/agent/files >/dev/null
jq -n '{id:"99999999999999999999999999999999",text:"合成分页",attachments:["88888888888888888888888888888888"]}' >"$tmp/message"
post "$tmp/message" /api/v1/agent/messages >/dev/null;wait_for 99999999999999999999999999999999
jq -e '.items[]|select(.id=="99999999999999999999999999999999")|(.reply|contains("部分内容")) and any(.trace[];.tool=="attachment_read" and .result.next_offset==(.result.text|length) and (.result.text|utf8bytelength)<=5000)' "$tmp/state" >/dev/null
printf '%s\n' 'PASS: 六种文件导出/五种文档解析、中文PDF、公式不执行、附件选择隔离、下载删除、应用动作确认与幂等。'
