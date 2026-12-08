#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)

# 直接运行项目Dart SDK，不安装依赖、不联网，也不读取个人行情或账本。
if [ -n "${DART_BIN:-}" ]; then
  sorting_dart=$DART_BIN
elif [ -x "$root/target/tests/toolchains/flutter/bin/cache/dart-sdk/bin/dart" ]; then
  sorting_dart="$root/target/tests/toolchains/flutter/bin/cache/dart-sdk/bin/dart"
elif [ -n "${FLUTTER_BIN:-}" ]; then
  sorting_dart="$(dirname "$FLUTTER_BIN")/cache/dart-sdk/bin/dart"
elif command -v dart >/dev/null 2>&1; then
  sorting_dart=$(command -v dart)
else
  printf '%s\n' 'SKIP: 未找到Dart SDK，排序行为尚未验证。请配置DART_BIN或安装项目Flutter SDK。'
  exit 0
fi
if [ ! -x "$sorting_dart" ]; then
  printf '%s\n' 'SKIP: 配置的Dart SDK不可执行，排序行为尚未验证。'
  exit 0
fi
if ! command -v jq >/dev/null 2>&1; then
  printf '%s\n' 'FAIL: 排序验收需要jq。' >&2
  exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
printf '%s\n' "import 'dart:convert';" 'typedef JsonMap = Map<String, dynamic>;' >"$tmp/sorting.dart"
# 提取实际实现，不能在测试里另写一份排序算法。边界变化时显式失败。
awk '
  /^enum MarketOrder / { copying = 1; found_start = 1 }
  /^String stockCode\(/ { found_end = 1; exit }
  copying { print }
  END { if (!found_start || !found_end) exit 1 }
' apps/flutter/lib/visual_cards.dart >>"$tmp/sorting.dart"
cat >>"$tmp/sorting.dart" <<'DART'

void main() {
  final rows = <JsonMap>[
    {'symbol': '4', 'name': 'D', 'change_percent': null},
    {'symbol': '2', 'name': 'B', 'change_percent': '-4.2'},
    {'symbol': '1', 'name': 'A', 'change_percent': '8', 'event_time': '2026-01-05T07:00:00Z'},
    {'symbol': '3', 'name': 'C', 'change_percent': '0'},
    {'symbol': '6', 'name': 'F', 'change_percent': 'NaN'},
    {'symbol': '7', 'name': 'G', 'change_percent': 'Infinity'},
    {'symbol': '5', 'name': 'E', 'change_percent': '8'},
  ];
  final tied = <JsonMap>[
    {'id': 'acct-b', 'symbol': 'XSHG:600519', 'name': '同名', 'account': 'B', 'change_percent': '2'},
    {'id': 'second-symbol', 'symbol': 'XSHE:000001', 'name': '同名', 'account': 'A', 'change_percent': '2'},
    {'id': 'acct-a', 'symbol': 'XSHG:600519', 'name': '同名', 'account': 'A', 'change_percent': '2'},
  ];
  final boards = <JsonMap>[
    {'id': 'board-b', 'name': '同名板块', 'change_percent': '-1.25'},
    {'id': 'board-a', 'name': '同名板块', 'change_percent': '-1.25'},
  ];
  final before = jsonDecode(jsonEncode(rows));
  final results = <String, dynamic>{
    for (final order in MarketOrder.values)
      order.name: sortMarketRows(rows, order).map((r) => r['symbol']).toList(),
    'ties': {
      for (final order in MarketOrder.values)
        order.name: sortMarketRows(tied, order).map((r) => r['id']).toList(),
    },
    'boards': sortMarketRows(boards, MarketOrder.gain).map((r) => r['id']).toList(),
    'empty': {
      for (final order in MarketOrder.values)
        order.name: sortMarketRows([], order),
    },
    'single': sortMarketRows([rows.first], MarketOrder.loss),
    'before': before,
    'after': rows,
  };
  print(jsonEncode(results));
}
DART
"$sorting_dart" --disable-dart-dev "$tmp/sorting.dart" >"$tmp/result.json"
# 断言留在Shell/jq；0是真实平盘，缺失和非有限数在所有顺序下均排最后。
jq -e '
  .gain == ["1","5","3","2","4","6","7"] and
  .loss == ["2","3","1","5","4","6","7"] and
  .name == ["1","2","3","5","4","6","7"] and
  all(.ties[]; . == ["second-symbol","acct-a","acct-b"]) and
  .boards == ["board-a","board-b"] and
  all(.empty[]; . == []) and
  .single == [{"symbol":"4","name":"D","change_percent":null}] and
  .before == .after and
  [.after[].symbol] == ["4","2","1","3","6","7","5"]
' "$tmp/result.json" >/dev/null
printf '%s\n' 'PASS: 排序涨跌方向、名称、缺失与非有限数、同值代码/账户次序、板块ID、空列表及原始数据不变。'
