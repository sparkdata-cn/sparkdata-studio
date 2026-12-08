import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'state/studio_store.dart';
import 'theme/studio_theme.dart';
import 'widgets/studio_shell.dart';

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

  @override
  void initState() {
    super.initState();
    _ownsStore = widget.store == null;
    _store = widget.store ?? StudioStore();
    if (_ownsStore) {
      _store.loadBootstrap();
    }
  }

  @override
  void dispose() {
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
        return MaterialApp(
          title: 'SparkData Studio — 个人开源 AI 量化与投研工作台',
          debugShowCheckedModeBanner: false,
          theme: buildStudioTheme(_store.isDark),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          home: StudioShell(store: _store),
        );
      },
    );
  }
}
