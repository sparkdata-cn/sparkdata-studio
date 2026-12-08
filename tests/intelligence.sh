#!/bin/sh
# 固定合成公开资料；不抓RSS、不调用市场或模型。
set -eu
cd "$(dirname "$0")/.."
cargo build --offline --locked --quiet -p sparkdata-studio
root=$(pwd)
binary="$root/target/debug/sparkdata-studio"
test "$("$binary" news-match 英伟达 'Nvidia quarterly results')" = true
test "$("$binary" news-match ai 'Retail sales news')" = false
test "$("$binary" news-match ai 'AI chips market')" = true
tmp=$(mktemp -d)
server_pid=
cleanup(){ if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
# 分类下的关键词只匹配标题与摘要，保留顺序；空关键词不筛选。
printf '%s' '[{"id":"a","title":"NVIDIA芯片"},{"id":"b","title":"零售","summary":"Retail"},{"id":"c","title":null,"summary":"AI GPU"},{"id":"d","body":"GPU"}]' >"$tmp/filter.json"
"$binary" news-filter GPU "$tmp/filter.json" | jq -e 'map(.id)==["c"]' >/dev/null
"$binary" news-filter 英伟达 "$tmp/filter.json" | jq -e 'map(.id)==["a"]' >/dev/null
"$binary" news-filter ai "$tmp/filter.json" | jq -e 'map(.id)==["c"]' >/dev/null
"$binary" news-filter '  ' "$tmp/filter.json" | jq -e 'length==4' >/dev/null
"$binary" news-filter 不存在 "$tmp/filter.json" | jq -e 'length==0' >/dev/null
printf '%s' null >"$tmp/invalid-filter.json"
if "$binary" news-filter GPU "$tmp/invalid-filter.json" >/dev/null 2>&1; then exit 1; fi
cat >"$tmp/rss.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel><title>合成资讯</title>
<item><title>A &amp; B</title><link>https://example.com/story?id=1&amp;source=alpha&amp;utm_source=x</link><pubDate>Thu, 15 Oct 2026 07:00:00 GMT</pubDate><description><![CDATA[<p>第一条 <b>公开</b>摘要</p>]]></description></item>
<item><title>重复链接</title><link>https://example.com/story?id=1&amp;source=alpha&amp;utm_source=y</link><pubDate>Thu, 15 Oct 2026 07:00:00 GMT</pubDate></item>
<item><title>A &amp; B</title><link>https://example.com/story?id=2&amp;source=alpha</link><pubDate>Thu, 15 Oct 2026 07:01:00 GMT</pubDate></item>
<item><title>A &amp; B</title><link>https://example.com/story?id=1&amp;source=beta</link><pubDate>Thu, 15 Oct 2026 07:02:00 GMT</pubDate></item>
<item><title>旧报道</title><link>https://example.com/old</link><pubDate>Thu, 01 Oct 2026 07:00:00 GMT</pubDate></item>
<item><title>时间未知</title><link>https://example.com/unknown</link><description>没有发布时间</description></item>
<item><title>未来报道</title><link>https://example.com/future</link><pubDate>Fri, 16 Oct 2026 07:00:00 GMT</pubDate></item>
<item><title>仅日期</title><link>https://example.com/date</link><pubDate>2026-10-15</pubDate></item>
<item><title>不安全链接不打开</title><link>javascript:alert(1)</link><pubDate>2026-10-15</pubDate></item>
</channel></rss>
XML
"$binary" news-parse rss-1 "$tmp/rss.xml" 2026-10-15T08:00:00Z >"$tmp/feed.json"
jq -e '(.items|length)==6 and .discarded==3 and .items[0].title=="A & B" and .items[0].summary=="第一条 公开 摘要" and all(.items[];.body==null and .source=="investment_news")' "$tmp/feed.json" >/dev/null
jq -e '[.items[]|select(.title=="时间未知")][0]|.published_at==null and .published_date==null' "$tmp/feed.json" >/dev/null
jq -e '[.items[]|select(.title=="仅日期")][0]|.published_at==null and .published_date=="2026-10-15"' "$tmp/feed.json" >/dev/null
jq -e '[.items[]|select(.title=="不安全链接不打开")][0].source_url==null' "$tmp/feed.json" >/dev/null
cat >"$tmp/entities.xml" <<'XML'
<rss><channel><item><title><![CDATA[A&rsquo;s &unknown; &#x2019;]]></title><description><![CDATA[数字&#xA0;空白&#160;折叠 &unknown; 不影响 &#x2019; &hellip; &amp; &#169; Plain & prose &amp;]]></description></item></channel></rss>
XML
"$binary" news-parse rss-1 "$tmp/entities.xml" 2026-10-15T08:00:00Z >"$tmp/entities.json"
jq -e '.items[0].title=="A’s &unknown; ’" and .items[0].summary=="数字 空白 折叠 &unknown; 不影响 ’ … & © Plain & prose &"' "$tmp/entities.json" >/dev/null
cat >"$tmp/atom.xml" <<'XML'
<feed xmlns="http://www.w3.org/2005/Atom"><title>合成Atom</title><entry><title type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">原始标题</div></title><link rel="self" href="https://example.com/feed/item"/><link rel="alternate" href="https://example.com/article?p=12&amp;ref=legal"/><updated>2026-10-15T07:00:00Z</updated><published>2026-10-14T12:00:00+08:00</published><summary><![CDATA[<p>公开摘要</p>]]></summary></entry></feed>
XML
"$binary" news-parse rss-58 "$tmp/atom.xml" 2026-10-15T08:00:00Z >"$tmp/atom.json"
jq -e '(.items|length)==1 and .items[0].title=="原始标题" and .items[0].published_at=="2026-10-14T04:00:00+00:00" and .items[0].source_url=="https://example.com/article?p=12&ref=legal"' "$tmp/atom.json" >/dev/null
for source in rss-96 not-a-source '../../secret'; do
 if "$binary" news-parse "$source" "$tmp/rss.xml" 2026-10-15T08:00:00Z >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
for xml in '<html><body>not feed</body></html>' '<rss><channel>' '<!DOCTYPE rss [<!ENTITY x SYSTEM "file:///etc/passwd">]><rss><channel><item><title>&x;</title></item></channel></rss>'; do
 printf '%s' "$xml" >"$tmp/bad.xml"
 if "$binary" news-parse rss-1 "$tmp/bad.xml" 2026-10-15T08:00:00Z >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
jq -nr '"x"*2100000' >"$tmp/huge.xml"
if "$binary" news-parse rss-1 "$tmp/huge.xml" 2026-10-15T08:00:00Z >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
jq '{bundle_id:"11111111111111111111111111111111",items:(.items[:2]+[{id:"private",title:"许可未确认外部资料",summary:"LICENSED_SENTINEL",source:"sparkdata",rights_scope:"unknown"}]),journal:{note:"PRIVATE_JOURNAL_SENTINEL"},holdings:{quantity:123456}}|.items[0].body="FULL_BODY_SENTINEL"' "$tmp/feed.json" >"$tmp/bundle.json"
"$binary" news-context "$tmp/bundle.json" >"$tmp/context.json"
jq -e '(.items|length)==2 and all(.items[];has("body")|not)' "$tmp/context.json" >/dev/null
if grep -Eq 'PRIVATE_JOURNAL_SENTINEL|LICENSED_SENTINEL|FULL_BODY_SENTINEL|123456' "$tmp/context.json"; then exit 1; fi
jq '{points:[{text:"合成公开报道要点",evidence_ids:[.items[0].id]}],translations:[.items[]|{id,title_zh:"合成中文题译"}]}' "$tmp/context.json" >"$tmp/report.json"
"$binary" news-validate "$tmp/report.json" "$tmp/bundle.json"
jq '.translations[0].title_zh=("中"*200)' "$tmp/report.json" >"$tmp/characters.json"
"$binary" news-validate "$tmp/characters.json" "$tmp/bundle.json"
jq '.translations[0].title_zh+="中"' "$tmp/characters.json" >"$tmp/too-long.json"
if "$binary" news-validate "$tmp/too-long.json" "$tmp/bundle.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
grep -q 'digest_translation_too_long' "$tmp/err"
for patch in '.points=[]' '.points[0].evidence_ids=[]' '.points[0].evidence_ids=["private"]' '.points[0].evidence_ids=["missing"]' '.translations|=.[0:1]' '.translations[1].id=.translations[0].id' '.translations[0].title_zh=""' '.buy=["600519"]' '.points[0].order="buy"'; do
 jq "$patch" "$tmp/report.json" >"$tmp/bad.json"
 if "$binary" news-validate "$tmp/bad.json" "$tmp/bundle.json" >"$tmp/out" 2>"$tmp/err"; then printf 'FAIL accepted %s\n' "$patch" >&2; exit 1; fi
done
jq '.points[0].evidence_ids=["N01"]|.translations[0].id="N01"|.translations[1].id="N02"' "$tmp/report.json" >"$tmp/aliased-report.json"
jq -n --slurpfile r "$tmp/aliased-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/completion.json"
"$binary" news-completion "$tmp/completion.json" "$tmp/bundle.json" >"$tmp/out"
jq -e --slurpfile context "$tmp/context.json" '.points[0].evidence_ids[0]==$context[0].items[0].id and .translations[1].id==$context[0].items[1].id' "$tmp/out" >/dev/null
# 模型多给要点时，先校验所有内容与引用，再只展示6条；标题翻译必须完整。
jq '.points=(.points[0] as $point|[range(8)|$point])' "$tmp/aliased-report.json" >"$tmp/extra-points"
jq -n --rawfile content "$tmp/extra-points" '{choices:[{finish_reason:"stop",message:{content:$content}}]}' >"$tmp/extra-completion"
"$binary" news-completion "$tmp/extra-completion" "$tmp/bundle.json" >"$tmp/out"
jq -e '(.points|length)==6 and (.translations|length)==2' "$tmp/out" >/dev/null
jq '.points[7].evidence_ids=["N99"]' "$tmp/extra-points" >"$tmp/invalid-tail"
jq -n --rawfile content "$tmp/invalid-tail" '{choices:[{finish_reason:"stop",message:{content:$content}}]}' >"$tmp/extra-completion"
if "$binary" news-completion "$tmp/extra-completion" "$tmp/bundle.json" >/dev/null 2>&1; then exit 1; fi
for patch in '.translations[0].id="N99"' '.translations[1].id="N01"' '.points[0].evidence_ids=["N99"]'; do
 jq "$patch" "$tmp/aliased-report.json" >"$tmp/bad-report.json"
 jq -n --slurpfile r "$tmp/bad-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/bad.json"
 if "$binary" news-completion "$tmp/bad.json" "$tmp/bundle.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
for reason in length tool_calls content_filter unknown; do
 jq --arg r "$reason" '.choices[0].finish_reason=$r' "$tmp/completion.json" >"$tmp/bad.json"
 if "$binary" news-completion "$tmp/bad.json" "$tmp/bundle.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
done
# 关键词总结必须覆盖每条可分析资讯；不得沿用普通浏览的6条截断。
jq '.query={q:"  光伏  ",private_note:"QUERY_PRIVATE_SENTINEL"}' "$tmp/bundle.json" >"$tmp/search-bundle.json"
"$binary" news-context "$tmp/search-bundle.json" >"$tmp/search-context.json"
jq -e '.keyword=="光伏" and (has("query")|not)' "$tmp/search-context.json" >/dev/null
if grep -q 'QUERY_PRIVATE_SENTINEL' "$tmp/search-context.json"; then exit 1; fi
jq '{summary:{text:"合成整体总结，影响仍需核对。",evidence_ids:[.items[].id]},points:[.items[]|{text:"这是一条合成摘要，影响尚不明确。",evidence_ids:[.id],sentiment:"neutral"}],translations:[.items[]|{id,title_zh:"合成中文标题"}]}' "$tmp/search-context.json" >"$tmp/search-report.json"
"$binary" news-validate "$tmp/search-report.json" "$tmp/search-bundle.json"
for sentiment in positive negative neutral; do
 jq --arg s "$sentiment" '.points[0].sentiment=$s' "$tmp/search-report.json" >"$tmp/change.json"
 "$binary" news-validate "$tmp/change.json" "$tmp/search-bundle.json"
done
for patch in 'del(.summary)' '.summary.text=" "' '.summary.text=("中"*601)' '.summary.evidence_ids=[]' '.summary.evidence_ids=["missing"]' '.summary.evidence_ids=[.summary.evidence_ids[0],.summary.evidence_ids[0]]' '.summary.order="buy"' 'del(.points[0].sentiment)' '.points[0].sentiment="bullish"' '.points[0].sentiment=null' '.points|=.[0:1]' '.points[1].evidence_ids=.points[0].evidence_ids' '.points[0].evidence_ids=["missing"]' '.points[0].evidence_ids=.summary.evidence_ids'; do
 jq "$patch" "$tmp/search-report.json" >"$tmp/bad.json"
 if "$binary" news-validate "$tmp/bad.json" "$tmp/search-bundle.json" >"$tmp/out" 2>"$tmp/err"; then printf 'FAIL search accepted %s\n' "$patch" >&2; exit 1; fi
done
jq '.items=[range(8) as $i|.items[0]+{id:("article-"+($i|tostring))}]' "$tmp/search-bundle.json" >"$tmp/eight-bundle.json"
jq -n '{summary:{text:"八条整体总结",evidence_ids:["N01","N08"]},points:[range(8;0;-1) as $i|{text:"逐条保留的摘要",evidence_ids:[("N0"+($i|tostring))],sentiment:(["positive","negative","neutral"][($i%3)])}],translations:[range(1;9) as $i|{id:("N0"+($i|tostring)),title_zh:"中文标题"}]}' >"$tmp/eight-report.json"
jq -n --slurpfile r "$tmp/eight-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/eight-completion.json"
"$binary" news-completion "$tmp/eight-completion.json" "$tmp/eight-bundle.json" >"$tmp/out"
jq -e '(.points|length)==8 and .summary.evidence_ids==["article-0","article-7"] and [.points[].evidence_ids[0]]==[range(8)|"article-"+tostring] and ([.points[].sentiment]|unique|length)==3' "$tmp/out" >/dev/null
# 模型将单个引用写为字符串时只规范成数组，未知ID、重复覆盖和其他类型仍拒绝。
jq '.points[].evidence_ids |= .[0]' "$tmp/eight-report.json" >"$tmp/scalar-report.json"
jq -n --slurpfile r "$tmp/scalar-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/scalar-completion.json"
"$binary" news-completion "$tmp/scalar-completion.json" "$tmp/eight-bundle.json" >"$tmp/out"
jq -e '(.points|length)==8 and all(.points[];(.evidence_ids|type)=="array" and (.evidence_ids|length)==1)' "$tmp/out" >/dev/null
for patch in '.points[0].evidence_ids="N99"' '.points[0].evidence_ids="N01,N02"' '.points[0].evidence_ids=1' '.points[0].evidence_ids={id:"N01"}' '.points[0].evidence_ids="N01"|.points[1].evidence_ids="N01"'; do
 jq "$patch" "$tmp/scalar-report.json" >"$tmp/bad-report.json"
 jq -n --slurpfile r "$tmp/bad-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/bad.json"
 if "$binary" news-completion "$tmp/bad.json" "$tmp/eight-bundle.json" >/dev/null 2>&1; then exit 1; fi
done
for content in 'null' '[]' '"invalid"' '{"points":["invalid"]}'; do
 jq -n --arg content "$content" '{choices:[{finish_reason:"stop",message:{content:$content}}]}' >"$tmp/bad.json"
 if "$binary" news-completion "$tmp/bad.json" "$tmp/eight-bundle.json" >"$tmp/out" 2>"$tmp/err"; then exit 1; fi
 grep -q '^digest_schema_invalid$' "$tmp/err"
done
jq '.summary.evidence_ids=["N99"]' "$tmp/eight-report.json" >"$tmp/bad-report.json"
jq -n --slurpfile r "$tmp/bad-report.json" '{choices:[{finish_reason:"stop",message:{content:($r[0]|tojson)}}]}' >"$tmp/bad.json"
if "$binary" news-completion "$tmp/bad.json" "$tmp/eight-bundle.json" >/dev/null 2>&1; then exit 1; fi
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/no-market" LLM_API_KEY_FILE="$tmp/no-model" "$binary" serve --bind 127.0.0.1:18794 >"$tmp/server.log" 2>&1 &
server_pid=$!
base=http://127.0.0.1:18794
attempt=0
until curl --noproxy '*' --silent "$base/api/v1/status" >"$tmp/status"; do attempt=$((attempt+1)); test "$attempt" -lt 50; sleep 0.1; done
request(){ curl --noproxy '*' --silent --show-error --max-time 8 -o "$tmp/response" -w '%{http_code}' "$@"; }
test "$(request "$base/api/v1/intelligence/sources")" = 200
jq -e '(.industries|length)==12 and (.items|length)==106 and ([.items[]|select(.enabled==false)]|length)==3' "$tmp/response" >/dev/null
jq -e '[.industries[].id]==["ai","semi","robot","auto","energy","bio","space","security","tech","consumer","macro","science"] and all(.items[];.industry_name!=null)' "$tmp/response" >/dev/null
for query in 'page=0' 'page=51' 'kind=orders' 'source=http://127.0.0.1' 'industry=unknown' 'symbol=600519'; do
 test "$(request "$base/api/v1/intelligence/news?$query")" = 400
done
test "$(request "$base/api/v1/intelligence/news?source=sparkdata")" = 200
jq -e '(.items|length)==0 and .source_status[0].code=="market_key_missing" and (.warnings|length)>0 and (.bundle_id|length)==32' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/intelligence/news?source=sparkdata&industry=robot")" = 200
jq -e '.source_status[0].applied_keyword=="机器人"' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/intelligence/news?source=sparkdata&industry=semi")" = 200
jq -e '.source_status[0].applied_keyword=="半导体"' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/intelligence/news?source=sparkdata&industry=semi&q=GPU")" = 200
jq -e '.source_status[0].applied_keyword=="半导体" and .query.q=="GPU" and .query.industry=="semi" and (.warnings|length)>=3' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/intelligence/news?source=sparkdata&q=GPU&page=2")" = 200
jq -e '.source_status[0].applied_keyword=="GPU" and .page==2 and .query.industry==""' "$tmp/response" >/dev/null
test "$(request "$base/api/v1/intelligence/news?source=investment_news&kind=policy")" = 200
jq -e '(.items|length)==0 and (.warnings|length)>0' "$tmp/response" >/dev/null
cp "$tmp/bundle.json" "$tmp/data/news-bundles/11111111111111111111111111111111.json"
test "$(request -X POST -H 'Content-Type: application/json' --data '{"bundle_id":"11111111111111111111111111111111"}' "$base/api/v1/intelligence/digest")" = 503
jq -e '.error.code=="model_key_missing"' "$tmp/response" >/dev/null
test "$(request -X POST -H 'Content-Type: application/json' --data '{"bundle_id":"../../secret"}' "$base/api/v1/intelligence/digest")" = 400
printf '%s\n' 'PASS: RSS/Atom, time precision, dedup, XML boundaries, keyword summary, article coverage, impact labels, model citation/privacy and intelligence API.'
