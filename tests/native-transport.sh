#!/bin/sh
set -eu
umask 077
cd "$(dirname "$0")/.."
root=$(pwd)
dart="$root/target/tests/toolchains/flutter/bin/dart"
if [ ! -x "$dart" ];then printf '%s\n' 'SKIP: Dart SDK unavailable for native transport.';exit 0;fi
cargo build --offline --locked --quiet -p sparkdata-studio
tmp=$(mktemp -d);pid=
cleanup(){ if [ -n "$pid" ];then kill "$pid" 2>/dev/null||true;wait "$pid" 2>/dev/null||true;fi;rm -rf "$tmp"; }
trap cleanup EXIT HUP INT TERM
APP_DATA_DIR="$tmp/data" SPARKDATA_API_KEY_FILE="$tmp/missing" LLM_API_KEY_FILE="$tmp/missing" target/debug/sparkdata-studio serve --bind 127.0.0.1:18833 >"$tmp/server.log" 2>&1 & pid=$!
n=0;until curl --noproxy '*' -fsS http://127.0.0.1:18833/api/v1/status >/dev/null 2>&1;do n=$((n+1));test "$n" -lt 100;sleep .1;done
cat >"$tmp/probe.dart" <<DART
import 'dart:convert';
import '$root/apps/flutter/lib/api_transport_io.dart';
Future<void> main() async {
  final client=createApiClient();
  try {final response=await client.get(Uri.parse('http://127.0.0.1:18833/api/v1/status'));print(jsonEncode({'status':response.statusCode,'version':jsonDecode(response.body)['version']}));} finally {client.close();}
}
DART
http_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= "$dart" --packages="$root/apps/flutter/.dart_tool/package_config.json" "$tmp/probe.dart" >"$tmp/result"
jq -e '.status==200 and (.version|type=="string")' "$tmp/result" >/dev/null
printf '%s\n' 'PASS: native localhost requests bypass unusable system proxy, without external requests.'
