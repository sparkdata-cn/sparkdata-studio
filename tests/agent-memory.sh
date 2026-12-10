#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
if [ ! -x target/debug/sparkdata-studio ]; then
  cargo build --locked --quiet -p sparkdata-studio
fi
binary="$(pwd)/target/debug/sparkdata-studio"
tmp=$(mktemp -d);trap 'rm -r "$tmp"' EXIT HUP INT TERM
export APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model"
probe(){ "$binary" agent-memory-probe "$tmp/input" >"$tmp/out"; }
jq -n '{action:"store",scope:"person-a",text:"我每次打算持有三个月到一年，避免频繁买卖。"}' >"$tmp/input";probe
id=$(jq -r '.id' "$tmp/out")
jq -n '{action:"store",scope:"person-a",text:"我偏爱消费行业和白酒企业。"}' >"$tmp/input";probe
jq -n '{action:"store",scope:"person-b",text:"我只看一天内的短线机会。"}' >"$tmp/input";probe
# 新进程从本机库召回，语义相关而非完全关键词一致。
jq -n '{action:"recall",scope:"person-a",text:"我的投资期限通常是多久？"}' >"$tmp/input";probe
jq -e --argjson id "$id" '.method=="local_vector_keyword" and .items[0].id==$id and .items[0].score>0.45 and all(.items[];.text!="我只看一天内的短线机会。")' "$tmp/out" >/dev/null
jq -n '{action:"recall",scope:"person-b",text:"我的交易偏好是什么"}' >"$tmp/input";probe
jq -e 'all(.items[];.text=="我只看一天内的短线机会。")' "$tmp/out" >/dev/null
jq -n --argjson id "$id" '{action:"forget",scope:"person-b",id:$id}' >"$tmp/input";probe;jq -e '.removed==false' "$tmp/out" >/dev/null
jq -n --argjson id "$id" '{action:"forget",scope:"person-a",id:$id}' >"$tmp/input";probe;jq -e '.removed' "$tmp/out" >/dev/null
jq -n '{action:"list",scope:"person-a"}' >"$tmp/input";probe;jq -e '(.items|length)==1 and (.items[0].text|contains("消费"))' "$tmp/out" >/dev/null
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from agent_vectors_info;')" -ge 1
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'select count(*) from agent_memories;')" = 2
test "$(sqlite3 "$tmp/data/runtime.sqlite3" 'PRAGMA integrity_check;')" = ok
printf '%s\n' 'PASS: real local Chinese embeddings, vector recall after restart, account isolation, scoped deletion and database integrity.'
