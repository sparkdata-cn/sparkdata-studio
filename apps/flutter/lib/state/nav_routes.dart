/// 工作台四阶段分组导航与 Hash URL 双向映射表。
library;

class NavRouteSpec {
  final int navIndex;
  final String hashPath;
  final String title;
  final String stageGroup;

  const NavRouteSpec({
    required this.navIndex,
    required this.hashPath,
    required this.title,
    required this.stageGroup,
  });
}

const List<NavRouteSpec> studioNavRoutes = [
  NavRouteSpec(
    navIndex: 0,
    hashPath: '#/overview',
    title: '总控台',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 6,
    hashPath: '#/research',
    title: '个股深度投研',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 1,
    hashPath: '#/data-hub',
    title: '数据枢纽',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 2,
    hashPath: '#/strategy-lab',
    title: 'AI 策略工坊',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 3,
    hashPath: '#/library',
    title: '策略资产库',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 8,
    hashPath: '#/community',
    title: '社区配方库',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 4,
    hashPath: '#/constitution-risk',
    title: '交易宪法与风控',
    stageGroup: '③ 宪法与复盘',
  ),
  NavRouteSpec(
    navIndex: 5,
    hashPath: '#/ledger-review',
    title: '影子账本与复盘',
    stageGroup: '③ 宪法与复盘',
  ),
  NavRouteSpec(
    navIndex: 7,
    hashPath: '#/settings',
    title: '模型与数据源设置',
    stageGroup: '④ 系统配置',
  ),
];

String navIndexToHash(int index) {
  for (final item in studioNavRoutes) {
    if (item.navIndex == index) return item.hashPath;
  }
  return '#/overview';
}

int? hashToNavIndex(String rawHash) {
  final trimmed = rawHash.trim();
  if (trimmed.isEmpty || trimmed == '#' || trimmed == '#/') return null;
  var normalized = trimmed;
  if (!normalized.startsWith('#')) {
    normalized = '#$normalized';
  }
  if (!normalized.startsWith('#/')) {
    normalized = '#/${normalized.substring(1)}';
  }
  final qIdx = normalized.indexOf('?');
  if (qIdx > 0) {
    normalized = normalized.substring(0, qIdx);
  }
  if (normalized.length > 2 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  final lower = normalized.toLowerCase();
  for (final item in studioNavRoutes) {
    if (item.hashPath == lower) return item.navIndex;
  }
  return null;
}
