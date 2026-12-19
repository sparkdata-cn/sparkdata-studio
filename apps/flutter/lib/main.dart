import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'state/nav_routes.dart';
import 'state/studio_store.dart';
import 'theme/studio_theme.dart';

void main() {
  runApp(const SparkDataStudioApp());
}

class SparkDataStudioApp extends StatefulWidget {
  final StudioStore? store;
  const SparkDataStudioApp({super.key, this.store});

  @override
  State<SparkDataStudioApp> createState() => _SparkDataStudioAppState();
}

class _SparkDataStudioAppState extends State<SparkDataStudioApp> {
  late final StudioStore _store;
  late final bool _ownsStore;
  late final StudioRouterDelegate _routerDelegate;
  late final StudioRouteInformationParser _routeParser;
  late final PlatformRouteInformationProvider _routeInfoProvider;

  @override
  void initState() {
    super.initState();
    _ownsStore = widget.store == null;
    _store = widget.store ?? StudioStore();
    _routerDelegate = StudioRouterDelegate(_store);
    _routeParser = StudioRouteInformationParser(_store);
    final defaultName = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
    final initialPath = (defaultName.isEmpty || defaultName == '/')
        ? navIndexToRoutePath(_store.activeNav)
        : defaultName;
    _routeInfoProvider = PlatformRouteInformationProvider(
      initialRouteInformation: RouteInformation(uri: Uri.parse(initialPath)),
    );
    if (_ownsStore) {
      _store.loadBootstrap();
    }
  }

  @override
  void dispose() {
    _routerDelegate.dispose();
    _routeInfoProvider.dispose();
    if (_ownsStore) {
      _store.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _store,
      builder: (context, _) {
        return MaterialApp.router(
          title: 'SparkData Studio — 策略验真 · 量化闭环',
          debugShowCheckedModeBanner: false,
          theme: buildStudioTheme(_store.isDark),
          // 屏蔽 Windows RDP / 系统减动效开关对工作台核心运行态动效（呼吸神经云、运行中策略卡流光、高闪绿灯、蛇形光缆等）的误杀
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(disableAnimations: false),
              child: child ?? const SizedBox.shrink(),
            );
          },
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          routerDelegate: _routerDelegate,
          routeInformationParser: _routeParser,
          routeInformationProvider: _routeInfoProvider,
        );
      },
    );
  }
}
