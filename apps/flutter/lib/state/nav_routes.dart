/// 工作台四阶段分组导航与 Flutter 原生 `RouterConfig`（Hash URL 双向持久化）实现。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../widgets/studio_shell.dart';
import 'studio_store.dart';

class NavRouteSpec {
  final int navIndex;
  final String routePath;
  final String hashPath;
  final String title;
  final String stageGroup;

  const NavRouteSpec({
    required this.navIndex,
    required this.routePath,
    required this.hashPath,
    required this.title,
    required this.stageGroup,
  });
}

const List<NavRouteSpec> studioNavRoutes = [
  NavRouteSpec(
    navIndex: 0,
    routePath: '/overview',
    hashPath: '#/overview',
    title: '总控台',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 6,
    routePath: '/research',
    hashPath: '#/research',
    title: '个股深度投研',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 1,
    routePath: '/data-hub',
    hashPath: '#/data-hub',
    title: '数据枢纽',
    stageGroup: '① 投研与数据',
  ),
  NavRouteSpec(
    navIndex: 2,
    routePath: '/strategy-lab',
    hashPath: '#/strategy-lab',
    title: 'AI 策略工坊',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 3,
    routePath: '/library',
    hashPath: '#/library',
    title: '策略资产库',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 8,
    routePath: '/community',
    hashPath: '#/community',
    title: '社区配方库',
    stageGroup: '② 策略与验证',
  ),
  NavRouteSpec(
    navIndex: 4,
    routePath: '/constitution-risk',
    hashPath: '#/constitution-risk',
    title: '交易宪法与风控',
    stageGroup: '③ 宪法与复盘',
  ),
  NavRouteSpec(
    navIndex: 5,
    routePath: '/ledger-review',
    hashPath: '#/ledger-review',
    title: '影子账本与复盘',
    stageGroup: '③ 宪法与复盘',
  ),
  NavRouteSpec(
    navIndex: 7,
    routePath: '/settings',
    hashPath: '#/settings',
    title: '模型与数据源设置',
    stageGroup: '④ 系统配置',
  ),
];

String navIndexToRoutePath(int index) {
  for (final item in studioNavRoutes) {
    if (item.navIndex == index) return item.routePath;
  }
  return '/overview';
}

String navIndexToHash(int index) {
  for (final item in studioNavRoutes) {
    if (item.navIndex == index) return item.hashPath;
  }
  return '#/overview';
}

int? hashToNavIndex(String rawHash) {
  final trimmed = rawHash.trim();
  if (trimmed.isEmpty || trimmed == '/' || trimmed == '#' || trimmed == '#/') {
    return null;
  }
  var normalized = trimmed;
  if (normalized.startsWith('#')) {
    normalized = normalized.substring(1);
  }
  if (!normalized.startsWith('/')) {
    normalized = '/$normalized';
  }
  final qIdx = normalized.indexOf('?');
  if (qIdx > 0) {
    normalized = normalized.substring(0, qIdx);
  }
  if (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  final lower = normalized.toLowerCase();
  for (final item in studioNavRoutes) {
    if (item.routePath == lower) return item.navIndex;
  }
  return null;
}

/// Flutter 原生 `RouteInformationParser`：配合 Flutter Web 默认 `HashUrlStrategy`，
/// 原生维护 `#/overview`、`#/research` 等地址栏 Hash，杜绝 `Navigator` 未知路由空指针与刷新跳回首页。
class StudioRouteInformationParser extends RouteInformationParser<int> {
  final StudioStore store;
  const StudioRouteInformationParser(this.store);

  @override
  Future<int> parseRouteInformation(RouteInformation routeInformation) {
    final uri = routeInformation.uri;
    final candidate = uri.fragment.isNotEmpty ? uri.fragment : uri.path;
    final parsed = hashToNavIndex(candidate);
    return SynchronousFuture<int>(parsed ?? store.activeNav);
  }

  @override
  RouteInformation? restoreRouteInformation(int configuration) {
    return RouteInformation(uri: Uri.parse(navIndexToRoutePath(configuration)));
  }
}

class StudioRouterDelegate extends RouterDelegate<int>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<int> {
  final StudioStore store;
  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  StudioRouterDelegate(this.store) {
    store.addListener(notifyListeners);
  }

  @override
  void dispose() {
    store.removeListener(notifyListeners);
    super.dispose();
  }

  @override
  int? get currentConfiguration => store.activeNav;

  @override
  Future<void> setNewRoutePath(int configuration) {
    store.setNavFromRouter(configuration);
    return SynchronousFuture<void>(null);
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      pages: [
        MaterialPage<void>(
          key: const ValueKey('studio_workbench_shell'),
          child: StudioShell(store: store),
        ),
      ],
      onDidRemovePage: (_) {},
    );
  }
}
