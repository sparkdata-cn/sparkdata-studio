#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);server_pid=
cleanup(){ if [ -n "$server_pid" ];then kill "$server_pid" 2>/dev/null||true;wait "$server_pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
mkdir -p "$tmp/bin"
cat >"$tmp/bin/codex" <<'SH'
#!/bin/sh
dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
case "$1" in --version) printf 'codex test\n';exit 0;; login) exit 0;; esac
cat >"$dir/input"
printf 'call\n' >>"$dir/calls"
sleep 1
if [ -f "$dir/fail" ];then exit 7;fi
cat "$dir/completion"
SH
chmod 700 "$tmp/bin/codex"
jq -n '{title:"合成研究",summary:"合成资料为10。",claims:[{text:"合成值为10。",kind:"fact",evidence_ids:["synthetic:one"]}],counter_view:"合成验证，不代表真实市场。",missing_data:[],editorial:"仅测试"}' >"$tmp/report"
jq -nc --slurpfile r "$tmp/report" '{type:"item.completed",item:{type:"agent_message",text:($r[0]|tojson)}},{type:"turn.completed",usage:{input_tokens:1,output_tokens:1}}' >"$tmp/bin/completion"
export PATH="$tmp/bin:$PATH" APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
base=http://127.0.0.1:18807
start(){ "$binary" serve --bind 127.0.0.1:18807 >"$tmp/server.log" 2>&1 & server_pid=$!; attempt=0;until curl --noproxy '*' -fsS "$base/api/v1/status" >"$tmp/status" 2>/dev/null;do attempt=$((attempt+1));test "$attempt" -lt 60;sleep .1;done; }
request(){ curl --noproxy '*' --silent --show-error --max-time 15 -o "$tmp/out" -w '%{http_code}' "$@"; }
post(){ request -H 'Content-Type: application/json' --data-binary "@$1" "$base$2"; }
wait_job(){ attempt=0;until curl --noproxy '*' -fsS "$base/api/v1/research-jobs/$1" >"$tmp/job" && jq -e "$2" "$tmp/job" >/dev/null;do attempt=$((attempt+1));if [ "$attempt" -ge 200 ];then cat "$tmp/job";exit 1;fi;sleep .1;done; }
seed(){
 jq -n --arg id "$1" '{id:$id,symbol:"XSHG:600519",name:"合成公司"}' >"$tmp/create"
 test "$(post "$tmp/create" /api/v1/workflows)" = 200
 jq '.stages|=map(.evidence=[{evidence_id:"synthetic:one",operation:"synthetic",source:"synthetic",as_of:"2026-10-15T07:00:00Z",data:{value:"10",unit:"元"}}])' "$tmp/data/workflows/$1.json" >"$tmp/seed"
 mv "$tmp/seed" "$tmp/data/workflows/$1.json"
}
start
printf '{"model_provider":"codex"}' >"$tmp/settings"
test "$(request -X PUT -H 'Content-Type: application/json' --data-binary @"$tmp/settings" "$base/api/v1/settings")" = 200
run=11111111111111111111111111111111;job=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
seed "$run"
jq -n --arg id "$job" --arg target "$run" '{id:$id,kind:"company",target:$target,use_model:true}' >"$tmp/submit"
test "$(post "$tmp/submit" /api/v1/research-jobs)" = 202
test "$(post "$tmp/submit" /api/v1/research-jobs)" = 202
jq -e --arg id "$job" '.id==$id and (has("config_signature")|not)' "$tmp/out" >/dev/null
wait_job "$job" '.status=="running" and .current_stage=="profile"'
printf '{"action":"pause"}' >"$tmp/action"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="paused"'
jq -e '.cursor==1 and .completed==["profile"]' "$tmp/job" >/dev/null
printf '{"action":"resume"}' >"$tmp/action"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="running" and .current_stage=="financials"'
sleep .3
if "$binary" serve --bind 127.0.0.1:18808 >"$tmp/second-server" 2>&1;then exit 1;fi
grep -q 'already has a running service' "$tmp/second-server"
kill -KILL "$server_pid";wait "$server_pid" 2>/dev/null||true;server_pid=
start
wait_job "$job" '.status=="interrupted"'
before=$(wc -l <"$tmp/bin/calls"|tr -d ' ');sleep 1.3
test "$before" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="complete"'
jq -e '.cursor==6 and (.completed|unique|length)==6' "$tmp/job" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/workflows/$run" >"$tmp/run"
jq -e '.job.status=="complete" and all(.stages[];.data_reused==true and .model_status=="completed") and .result.input_snapshot_id!=null' "$tmp/run" >/dev/null
# 同ID提交复用完成结果，不再次调用。
before=$(wc -l <"$tmp/bin/calls"|tr -d ' ')
test "$(post "$tmp/submit" /api/v1/research-jobs)" = 202;sleep .3
test "$before" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
jq '.question="不同问题"' "$tmp/submit" >"$tmp/conflict"
test "$(post "$tmp/conflict" /api/v1/research-jobs)" = 409
# 模型失败后复用已取得的资料。
run=22222222222222222222222222222222;job=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
seed "$run";touch "$tmp/bin/fail"
jq -n --arg id "$job" --arg target "$run" '{id:$id,kind:"company",target:$target,stage:"profile",use_model:true}' >"$tmp/failing"
test "$(post "$tmp/failing" /api/v1/research-jobs)" = 202
wait_job "$job" '.status=="failed"'
jq -e '.stages[0].evidence[0].data.value=="10"' "$tmp/data/workflows/$run.json" >/dev/null
rm "$tmp/bin/fail"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="complete"'
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from cache;')" = 0
curl --noproxy '*' -fsS "$base/api/v1/data-runtime" | jq -e '(.items|length)==11 and .cache.entries==0' >/dev/null
# 五阶段行业任务使用已保存的合成资料，避免任何公开RSS或市场请求。
kill "$server_pid";wait "$server_pid" 2>/dev/null||true;server_pid=
mkdir -p "$tmp/data/industry-reports"
signature=$(sqlite3 "$tmp/data/runtime.sqlite3" "SELECT json_extract(body,'$.config_signature') FROM jobs LIMIT 1;")
jq -n --arg sig "$signature" '{id:"cccccccccccccccccccccccccccccccc",kind:"industry",target:"humanoid",name:"合成行业",question:"",use_model:true,refresh_data:false,refresh_after:0,stages:["overview","chain","drivers","risks","summary"],cursor:0,completed:[],records:{overview:"00000000000000000000000000000001",chain:"00000000000000000000000000000002",drivers:"00000000000000000000000000000003",risks:"00000000000000000000000000000004",summary:"00000000000000000000000000000005"},status:"queued",current_stage:null,error:null,created_at:(now|todateiso8601),updated_at:(now|todateiso8601),config_signature:$sig}' >"$tmp/industry-job"
for stage in overview chain drivers risks summary;do
 rid=$(jq -r --arg stage "$stage" '.records[$stage]' "$tmp/industry-job")
 jq -n --arg id "$rid" --arg stage "$stage" '{id:$id,industry_id:"humanoid",stage:$stage,label:$stage,status:"failed",model_status:"failed",data_status:"available",created_at:"2026-10-15T08:00:00Z",updated_at:"2026-10-15T08:00:00Z",evidence:[{evidence_id:"synthetic:one",source:"synthetic",operation:"synthetic",as_of:"2026-10-15T07:00:00Z",data:{value:"10",unit:"元"}}],gaps:[],source_notes:[],report:null}' >"$tmp/data/industry-reports/$rid.json"
done
sql_path=$(printf '%s' "$tmp/industry-job" | sed "s/'/''/g")
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO jobs SELECT json_extract(body,'$.id'),'industry','humanoid','queued',body,json_extract(body,'$.created_at'),json_extract(body,'$.updated_at') FROM (SELECT CAST(readfile('$sql_path') AS TEXT) body);"
start
job=cccccccccccccccccccccccccccccccc
wait_job "$job" '.status=="running" and .current_stage=="risks"'
touch "$tmp/bin/fail"
wait_job "$job" '.status=="failed" and .cursor==3'
jq '.records|{overview,chain,drivers}' "$tmp/job" >"$tmp/completed-records"
before_retry=$(wc -l <"$tmp/bin/calls"|tr -d ' ')
printf '{"action":"resume","expected_stage":"drivers"}' >"$tmp/action"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 409
jq -e '.error.code=="job_stage_changed"' "$tmp/out" >/dev/null
rm "$tmp/bin/fail"
printf '{"action":"resume","expected_stage":"risks"}' >"$tmp/action"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="complete"'
# 两个阶段各执行初稿和提交两次模型调用；已完成三阶段没有重跑。
test "$(wc -l <"$tmp/bin/calls"|tr -d ' ')" = "$((before_retry+4))"
jq -e --slurpfile old "$tmp/completed-records" '(.records|{overview,chain,drivers})==$old[0]' "$tmp/job" >/dev/null
printf '{"action":"resume"}' >"$tmp/action"
jq -e '.cursor==5 and (.completed|length)==5' "$tmp/job" >/dev/null
curl --noproxy '*' -fsS "$base/api/v1/industries/humanoid/reports" >"$tmp/industry"
jq -e '.job.status=="complete" and .latest_result.data_receipt.input_retained==true' "$tmp/industry" >/dev/null
# 模拟报告已保存、任务游标尚未提交时中断；恢复复用同一执行版本的有效结果。
before=$(wc -l <"$tmp/bin/calls"|tr -d ' ')
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE jobs SET status='interrupted',body=json_set(body,'$.status','interrupted','$.cursor',4,'$.completed',json('[\"overview\",\"chain\",\"drivers\",\"risks\"]'),'$.current_stage','summary') WHERE id='$job';"
test "$(post "$tmp/action" "/api/v1/research-jobs/$job")" = 200
wait_job "$job" '.status=="complete"'
test "$before" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
# 运行数据库备份可单独读取，清理缓存不删除任务。
printf '{}' >"$tmp/empty-request"
test "$(post "$tmp/empty-request" /api/v1/data-runtime/backup)" = 200
backup=$(jq -r '.path' "$tmp/out")
test "$(sqlite3 "$backup" 'PRAGMA integrity_check;')" = ok
test "$(sqlite3 "$backup" 'select count(*) from jobs;')" = 3
test "$(post "$tmp/empty-request" /api/v1/data-runtime/cache/clear)" = 200
curl --noproxy '*' -fsS "$base/api/v1/research-jobs" | jq -e '(.items|length)==3' >/dev/null
# 连接配置变更的排队任务停止执行，不悄悄改用新的模型或凭据。
before=$(wc -l <"$tmp/bin/calls"|tr -d ' ')
jq '.id="dddddddddddddddddddddddddddddddd"|.config_signature="changed"' "$tmp/industry-job" >"$tmp/changed-job"
sql_path=$(printf '%s' "$tmp/changed-job" | sed "s/'/''/g")
sqlite3 "$tmp/data/runtime.sqlite3" "INSERT INTO jobs SELECT json_extract(body,'$.id'),'industry','humanoid','queued',body,json_extract(body,'$.created_at'),json_extract(body,'$.updated_at') FROM (SELECT CAST(readfile('$sql_path') AS TEXT) body);"
job=dddddddddddddddddddddddddddddddd
wait_job "$job" '.status=="failed" and .error.code=="job_config_changed"'
test "$before" = "$(wc -l <"$tmp/bin/calls"|tr -d ' ')"
printf '{"action":"cancel"}' >"$tmp/cancel"
test "$(post "$tmp/cancel" "/api/v1/research-jobs/$job")" = 200
jq -e '.status=="cancelled"' "$tmp/out" >/dev/null
# 损坏任务明确拒绝读取和修改；服务仍存活，不伪造已完成任务。
sqlite3 "$tmp/data/runtime.sqlite3" "UPDATE jobs SET body='null' WHERE id='$job';"
test "$(request "$base/api/v1/research-jobs/$job")" = 503
test "$(post "$tmp/cancel" "/api/v1/research-jobs/$job")" = 503
curl --noproxy '*' -fsS "$base/api/v1/status" >/dev/null
printf '%s\n' 'PASS: background stages, durable pause/resume, restart without automatic paid retry, single worker, idempotent submission, model-only retry and retained input receipts.'
