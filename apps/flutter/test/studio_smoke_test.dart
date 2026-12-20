import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparkdata_studio/api.dart';
import 'package:sparkdata_studio/main.dart';
import 'package:sparkdata_studio/pages/journey_act2_manual_lab.dart';
import 'package:sparkdata_studio/state/nav_routes.dart';
import 'package:sparkdata_studio/state/studio_store.dart';
import 'package:sparkdata_studio/theme/studio_theme.dart';
import 'package:sparkdata_studio/widgets/ai_staff_status.dart';
import 'package:sparkdata_studio/widgets/share_card_exporter.dart';
import 'package:sparkdata_studio/widgets/strategy_lego_compiler.dart';
import 'package:sparkdata_studio/widgets/studio_charts.dart';

/// 快速创建已进入主控台态的测试 Store（默认深空蓝，走完首次引导）。
StudioStore _cockpitStore({Api? api}) {
  final store = StudioStore(api: api);
  store.loading = false;
  store.journeyActive = false;
  store.journeyCompleted = true;
  store.onboardingDismissed = true;
  store.journeyStage = 4;
  return store;
}

void main() {
  test('Dual theme palette locks Deep Space Navy (dark) and SparkData Brand Warm Paper (light)', () {
    expect(StudioPalette.dark.canvas, const Color(0xFF070D19));
    expect(StudioPalette.light.canvas, const Color(0xFFFAF8F3));
    expect(StudioPalette.light.brandAccent, const Color(0xFF2456A6));
    expect(StudioPalette.light.gold, const Color(0xFF8E6227));
    expect(StudioPalette.light.codeBg, const Color(0xFF17202D));
    expect(StrategyCardTheme.sssBgMid, const Color(0xFF121217));
  });

  test('Global P&L color toggle switches red/green without altering system health emerald', () {
    final dark = StudioPalette.dark;
    expect(dark.pnlUp(false), const Color(0xFFFB7185));
    expect(dark.pnlUp(true), const Color(0xFF34D399));
    expect(dark.emerald, const Color(0xFF10B981));

    final light = StudioPalette.light;
    expect(light.pnlUp(false), const Color(0xFFB3372C));
    expect(light.pnlUp(true), const Color(0xFF187648));
    expect(light.emerald, const Color(0xFF187648));
  });

  test('Lego compiler produces AST-clean causal Python and respects locked modules', () {
    expect(builtInArchetypes.length, 5);
    final freeRes = compileLegoStrategy(
      archetypeName: '财报排雷侦探',
      regimeFilter: 'ma60_bull',
      entrySignal: 'fin_pit_shield',
      sizingMode: 'inv_vol',
      exitRule: 'atr_trail',
      enabledModuleNames: const ['基础行情'],
      enabledModuleCodes: const {'basic'},
    );
    expect(freeRes.pythonCode, contains('def generate_signals(bars, params):'));
    expect(freeRes.pythonCode, isNot(contains('import os')));
    expect(freeRes.promptDna, contains('未开通付费模块时已自动回退免费基础行情骨架'));

    final paidRes = compileLegoStrategy(
      archetypeName: '财报排雷侦探',
      regimeFilter: 'ma60_bull',
      entrySignal: 'fin_pit_shield',
      sizingMode: 'inv_vol',
      exitRule: 'atr_trail',
      enabledModuleNames: const ['基础行情', '财务与基本面'],
      enabledModuleCodes: const {'basic', 'financial'},
    );
    expect(paidRes.promptDna, contains('看真财报避开雷股'));
    expect(paidRes.promptDna, isNot(contains('未开通付费模块')));
    expect(paidRes.pythonCode, contains('roe_pit'));
    expect(paidRes.pythonCode, contains('rev_yoy_pit'));

    final valRes = compileLegoStrategy(
      archetypeName: '低波龟派',
      regimeFilter: 'low_vol_zone',
      entrySignal: 'val_pe_quantile',
      sizingMode: 'half_kelly',
      exitRule: 'sl_5',
      enabledModuleNames: const ['基础行情', '估值与因子'],
      enabledModuleCodes: const {'basic', 'valuation'},
    );
    expect(valRes.pythonCode, contains('pe_ttm'));

    final capRes = compileLegoStrategy(
      archetypeName: '筹码资金猎手',
      regimeFilter: 'all_weather',
      entrySignal: 'cap_flow_confirm',
      sizingMode: 'step_scale',
      exitRule: 'sl_8',
      enabledModuleNames: const ['基础行情', '资金与交易'],
      enabledModuleCodes: const {'basic', 'capital'},
    );
    expect(capRes.pythonCode, contains('net_inflow'));
  });

  testWidgets('Full immersive Journey Act 0 -> Act 1 -> Act 2 -> Act 3 -> Act 4 -> Cockpit and returning splash button',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockConstitutionApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 默认启动为深空蓝主题 + 第 0 幕开屏仪式，旧副标题已删除，读条显示简洁「开始准备」
    expect(store.isDark, isTrue);
    expect(store.journeyActive, isTrue);
    expect(store.journeyStage, 0);
    expect(find.text('SparkData Studio'), findsOneWidget);
    expect(find.text('个人量化策略验真与自动风控闭环'), findsNothing);
    expect(find.text('开始准备'), findsOneWidget);

    // 等待开屏动画完成，点击「开始我的个人量化之旅 →」进入第 1 幕双模式选择
    await tester.pump(const Duration(milliseconds: 2200));
    expect(find.byKey(const Key('journey_start_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('journey_start_btn')));
    await tester.pump(const Duration(milliseconds: 500));

    expect(store.journeyStage, 1);
    expect(find.text('AI 为主'), findsOneWidget);
    expect(find.text('人工为主'), findsOneWidget);

    // 选择「AI 为主」进入第 2 幕「先安排AI分工」
    await tester.tap(find.text('AI 为主'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.journeyStage, 2);
    expect(store.collabMode, 'ai_full');
    expect(find.text('先安排AI分工'), findsOneWidget);

    // 进入第 3 幕「连接好数据」，核验最新副标题与上下枢纽标签卡
    store.setJourneyStage(3);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('连接好数据'), findsOneWidget);
    expect(find.text('按需连接数据，免费基础行情已自动接通'), findsOneWidget);
    expect(find.byKey(const Key('act3_hub_top_status_card')), findsOneWidget);
    expect(find.byKey(const Key('act3_hub_bottom_engine_card')), findsOneWidget);

    // 进入第 4 幕「交易铁律」，核验 100 万元固定只读模拟资金与签下铁律进主控台
    store.setJourneyStage(4);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('act4_locked_capital_box')), findsOneWidget);
    expect(find.text('1,000,000'), findsOneWidget);
    expect(find.text('100万元'), findsOneWidget);

    await tester.tap(find.byKey(const Key('journey_const_next_btn')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.journeyActive, isFalse);
    expect(store.journeyCompleted, isTrue);
    expect(mockApi.putCount, 1);

    // 回访态第 0 幕：显示「继续我的量化之旅 →」及「重新开启引导 · 切换协作模式」实体按钮
    store.journeyActive = true;
    store.journeyStage = 0;
    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 2200));
    expect(find.text('继续我的量化之旅 →'), findsOneWidget);
    expect(find.byKey(const Key('journey_reenter_guide_btn')), findsOneWidget);
    expect(find.textContaining('重新开启引导 · 切换协作模式'), findsOneWidget);
  });

  testWidgets('Cockpit sidebar, dual mode switch, strategy code lock, 3D data-check launch gate, and community 10-row table',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = _cockpitStore();
    store.symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': 'ETF主仓', 'source': 'preset', 'price': '3.982', 'chg': '-0.35%', 'is_neg': true, 'in_pool': true},
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '个股卫星', 'source': 'research', 'price': '1542.00', 'chg': '+1.42%', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHG:600900', 'name': '长江电力', 'category': '个股卫星', 'source': 'manual', 'price': '29.40', 'chg': '+0.40%', 'is_neg': false, 'in_pool': false},
    ];
    expect(store.stockPoolSymbols.length, 2);
    expect(store.stockPoolSymbols.any((e) => e['symbol'] == 'XSHG:600900'), isFalse);
    store.dataHub = {
      'modules': [
        {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true},
        {'code': 'financial', 'name': '财务与基本面', 'ops': 41, 'unlocked': false, 'enabled': false},
      ],
      'sync': {'state': 'idle', 'latency_ms': 18, 'rows_cached': 120},
    };
    store.strategies = [
      {
        'id': 'ready_basic',
        'tier': 'S',
        'name': '双均线趋势基线',
        'status': 'READY',
        'status_label': '待启动',
        'gates_label': '6/6 过闸',
        'prompt_dna': '20/60 双均线趋势跟随',
        'required_modules': ['basic'],
        'cagr': 15.2,
        'oos_sharpe': 1.38,
        'max_dd': -7.2,
        'corr': 0.21,
        'quota': 25,
        'params_count': 3,
        'spark_points': [1.0, 1.04, 1.09, 1.15],
      },
      {
        'id': 'active_s1',
        'tier': 'SSS',
        'name': '非空头低波均值回归 v3',
        'status': 'ACTIVE',
        'status_label': '运行中',
        'gates_label': '6/6 过闸',
        'prompt_dna': '低波防守轮动',
        'required_modules': ['basic'],
        'cagr': 18.4,
        'oos_sharpe': 1.56,
        'max_dd': -6.4,
        'corr': 0.19,
        'quota': 25,
        'params_count': 3,
        'spark_points': [1.0, 1.05, 1.11, 1.18],
      },
    ];
    store.communityCards = List.generate(
      12,
      (i) => {
        'community_id': 'comm_$i',
        'name': '开源策略示例 ${i + 1}',
        'category': '动量趋势',
        'author': '@SparkData开源社区',
        'license': 'Apache-2.0',
        'reference_tier': i == 0 ? 'SSS' : 'S',
        'cagr': 10.0 + i,
        'oos_sharpe': 1.1 + i * 0.05,
        'max_dd': -8.0,
        'summary': '趋势跟随与波动率控仓策略 ${i + 1}',
        'prompt_dna': 'Community #C-$i',
        'required_modules': i.isEven ? ['basic'] : ['basic', 'financial'],
        'required_module_names': i.isEven ? ['基础行情'] : ['基础行情', '财务与基本面'],
        'missing_modules': i.isEven ? [] : [{'code': 'financial', 'name': '财务与基本面'}],
        'all_modules_ready': i.isEven,
        'free_ready': i.isEven,
        'spark_points': [1.0, 1.04, 1.08, 1.14],
        'code': 'def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n',
        'already_imported': false,
        'imported_card_id': '',
      },
    );

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 左侧精简导航栏 + 运行中心高闪绿灯 + 总览 4 KPI 卡（含当前运行交易策略 + 声明）
    expect(find.text('总览'), findsWidgets);
    expect(find.text('投资研究'), findsWidgets);
    expect(find.text('数据采集'), findsWidgets);
    expect(find.text('策略工坊'), findsWidgets);
    expect(find.text('运行中心'), findsWidgets);
    expect(find.text('风控中心'), findsWidgets);
    expect(find.text('账本复盘'), findsWidgets);
    expect(find.text('实盘连接'), findsWidgets);
    expect(find.text('系统设置'), findsWidgets);
    expect(find.byKey(const Key('sidebar_run_center_running_beacon')), findsOneWidget);
    expect(find.text('当前运行交易策略'), findsOneWidget);
    expect(find.byKey(const Key('overview_running_count_text')), findsOneWidget);
    expect(find.text('算力运行'), findsNothing);
    expect(find.byType(ComplianceDisclaimerBar), findsOneWidget);

    // 2. 策略工坊：AI为主模式下代码块默认上锁，且无冗余声明底栏
    store.selectNav(2);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ComplianceDisclaimerBar), findsNothing);
    expect(find.text('🧩 策略模板'), findsOneWidget);
    expect(find.text('🛠 策略代码加工'), findsOneWidget);
    expect(find.text('✍️ 给AI说要求'), findsOneWidget);
    expect(find.text('🌐 多只股轮着买'), findsOneWidget);
    await tester.tap(find.text('🛠 策略代码加工'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('AI为主模式已锁定代码区'), findsWidgets);

    // 切换至「人工为主模式」：策略工坊进入手动直改态，展示「临时召唤 AI」入口
    store.switchCollabModeInCockpit('manual');
    await tester.pump(const Duration(milliseconds: 200));
    expect(store.collabMode, 'manual');
    expect(find.textContaining('临时召唤 AI'), findsWidgets);
    store.switchCollabModeInCockpit('ai_full');
    await tester.pump(const Duration(milliseconds: 200));

    // 3. 运行中心：默认选定待启动卡时需先「启动前数据检验」，未检点击启动回弹不弹窗，检验通过后可启动
    store.selectNav(3);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ComplianceDisclaimerBar), findsNothing);
    expect(find.text('卡片详细信息'), findsOneWidget);
    expect(find.text('启动此策略需要的数据'), findsOneWidget);
    expect(find.text('启动前数据检验'), findsOneWidget);

    expect(find.byKey(const Key('run_center_start_btn_locked')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('run_center_start_btn_locked')));
    await tester.tap(find.byKey(const Key('run_center_start_btn_locked')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认放进模拟盘试跑？'), findsNothing);

    await tester.tap(find.byKey(const Key('run_center_data_check_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('run_center_start_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('run_center_start_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认放进模拟盘试跑？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 4. 社区共享策略：10 栏分页表 + 右侧「卡片详细信息」与「启动此策略需要的数据」+ 禁止直接运行
    store.selectNav(8);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ComplianceDisclaimerBar), findsNothing);
    expect(find.text('卡片详细信息'), findsOneWidget);
    expect(find.text('启动此策略需要的数据'), findsOneWidget);
    expect(find.text('开源策略示例 1'), findsWidgets);
    expect(find.text('开源策略示例 11'), findsNothing); // 第 1 页严格限 10 栏

    // 5. 实盘连接：保留免责声明底栏 + 物理隔离锁弹窗
    store.selectNav(9);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ComplianceDisclaimerBar), findsOneWidget);

    // 6. 左下角「完全关闭系统」二次确认弹窗（单图标不重复）
    expect(find.text('完全关闭系统'), findsOneWidget);
    expect(find.text('⏻ 完全关闭系统'), findsNothing);
    await tester.tap(find.text('完全关闭系统'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认完全关闭 SparkData Studio？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 7. 持久化通知卡片：不自动消失，需手动点击「好的」或「×」关闭
    store.clearNotices();
    await tester.pump();
    store.showToast('✓ 已完成持久化提示卡片实测校验');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsOneWidget);
    await tester.tap(find.text('好的'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsNothing);
  });

  testWidgets('CollectibleSharePoster and AblationDualCurveChart render cleanly', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const CollectibleSharePoster(
                  card: {
                    'name': '王冠测试策略 v9',
                    'tier': 'SSS',
                    'crown_verified': true,
                    'origin_tag': '自研过闸',
                    'prompt_dna': 'Prompt #P-018',
                    'gates_label': '6/6 全过闸',
                    'cagr': 19.2,
                    'oos_sharpe': 1.62,
                    'max_dd': -7.1,
                    'corr': 0.21,
                    'incubation_days': 32,
                    'bar_count': 242,
                    'date_range': '2025-12-01 ~ 2026-12-01',
                    'server_trial_count': 3,
                    'spark_points': [1.0, 1.04, 1.09, 1.16, 1.19],
                  },
                  checksumSha256: 'abcdef1234567890abcdef1234567890',
                  requiredModuleNames: ['基础行情', '财务与基本面'],
                ),
                AblationDualCurveChart(
                  p: StudioPalette.dark,
                  baseline: const [1.0, 1.02, 0.99, 1.05],
                  enhanced: const [1.0, 1.03, 1.02, 1.09],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('SparkData Studio · 量化研究配方与证据卡'), findsOneWidget);
    expect(find.text('👑 王冠 SSS（30天实证）'), findsOneWidget);
    expect(find.text('✓ 财务与基本面'), findsOneWidget);
    expect(find.text('历史回测区间统计 · 不构成投资建议'), findsOneWidget);
    expect(find.text('🔒 零密钥脱敏 · 本机生成'), findsOneWidget);
    expect(find.text('A 组 · 仅基础行情'), findsOneWidget);
  });

  test('Data Hub trading-session clock, per-module cable speeds, strategy data support check, and neutral WeChat copy', () {
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 2, 0)), isTrue);
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 4, 0)), isFalse);
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 6, 30)), isTrue);
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 7, 30)), isFalse);
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 6, 2, 0)), isFalse);

    expect(moduleCableSpeed('intraday'), greaterThan(moduleCableSpeed('basic')));
    expect(moduleCableSpeed('basic'), greaterThan(moduleCableSpeed('fund')));
    expect(moduleCableSpeed('fund'), greaterThan(moduleCableSpeed('valuation')));
    expect(moduleCableSpeed('valuation'), greaterThan(moduleCableSpeed('financial')));

    final store = StudioStore();
    store.dataHub = {
      'modules': [
        {'code': 'basic', 'name': '基础行情', 'unlocked': true, 'enabled': true},
        {'code': 'financial', 'name': '财务与基本面', 'unlocked': false, 'enabled': false},
      ],
    };
    final okCheck = store.checkStrategyRunDataSupport({'required_modules': ['basic']});
    expect(okCheck.passed, isTrue);
    expect(okCheck.missingUnunlocked, isEmpty);

    final failCheck = store.checkStrategyRunDataSupport({'required_modules': ['basic', 'financial']});
    expect(failCheck.passed, isFalse);
    expect(failCheck.missingUnunlocked.map((e) => e.code), contains('financial'));

    final copy = buildWeChatShareCopy(
      const {'name': '红利防守 v3', 'tier': 'SSS', 'cagr': 16.2, 'oos_sharpe': 1.52, 'max_dd': -6.4, 'incubation_days': 12},
      const ['基础行情', '财务与基本面'],
    );
    expect(copy, contains('红利防守 v3'));
    expect(copy, contains('基础行情 + 财务与基本面'));
    expect(copy, contains('不构成投资建议'));
  });

  test('StudioStore gate fairness, min-3/min-2 constraints, open-gate toggle, and resetDefaultGates', () {
    final store = StudioStore();
    final gates = store.ensureGatesInitialized();
    expect(gates.length, 6);
    expect(store.evaluateGatesFairness().sssEligible, isTrue);

    store.toggleGateOpen('g_ast');
    expect(store.customGates.first['enabled'], isTrue);
    store.removeGate('g_ast');
    expect(store.customGates.length, 6);

    store.toggleGateOpen('g_dd');
    expect(store.evaluateGatesFairness().sssEligible, isFalse);

    store.resetDefaultGates();
    expect(store.customGates.length, 6);
    expect(store.evaluateGatesFairness().sssEligible, isTrue);

    store.removeGate('g_sharpe');
    store.removeGate('g_dd');
    store.removeGate('g_slip');
    expect(store.customGates.length, 3);
    store.removeGate('g_corr');
    expect(store.customGates.length, 3);

    store.toggleGateOpen('g_corr');
    expect(store.customGates.where((g) => g['enabled'] == false).length, 1);
    store.toggleGateOpen('g_dsr');
    expect(store.customGates.where((g) => g['enabled'] == false).length, 1);

    store.resetDefaultGates();
    store.customGates.add({
      'id': 'diy_win',
      'name': '胜率底线',
      'metric': 'win_rate',
      'op': '>=',
      'threshold': 55.0,
      'enabled': true,
      'locked': false,
      'diy': true,
    });
    expect(store.evaluateGatesFairness().sssEligible, isTrue);
  });

  testWidgets('1280x800 narrow desktop zero-overflow across all 10 pages incl. Dark Mode nav=8 and nav=9', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = _cockpitStore();
    store.marketConfigured = false;
    store.isDark = true;
    store.overview = {'shadow_equity': 1000000.0, 'drawdown_pct': 0.0, 'events': []};
    store.symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': '核心宽基', 'source': 'default', 'price': '3.982', 'chg': '+0.40%', 'is_neg': false, 'in_stock_pool': true},
    ];
    store.dataHub = {
      'modules': [
        {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true, 'desc': '日线行情'},
        {'code': 'financial', 'name': '财务与基本面', 'ops': 41, 'unlocked': false, 'enabled': false, 'desc': '三大报表'},
      ],
      'sync': {'state': 'idle', 'latency_ms': 0, 'rows_cached': 0, 'db_size_label': '0 KB'},
    };
    store.strategies = [];
    store.risk = {
      'active_gear': {'id': 'balanced', 'name': '均衡标准档', 'l1_dd_pct': -5, 'l2_dd_pct': -8, 'l3_dd_pct': -12, 'max_exposure_pct': 85},
      'modules': [
        {'id': 'rm1', 'name': '三级回撤熔断', 'enabled': true, 'kind': 'circuit', 'summary': 'L1 -5% / L2 -8% / L3 -12%'},
      ],
      'net_exposure_pct': 0,
      'cash_buffer_pct': 100,
      'drawdown_pct': 0.0,
    };
    store.execution = {'positions': [], 'orders': [], 'attributions': [], 'cash_yuan': 1000000.0, 'total_equity_yuan': 1000000.0};
    store.providers = [
      {'id': 'deepseek', 'name': 'DeepSeek-R1', 'base_url': 'https://api.deepseek.com/v1', 'model_id': 'deepseek-reasoner', 'is_local': false, 'key_configured': false},
    ];
    store.marketProfiles = [
      {'id': 'cn', 'name': '中国市场 · ETF与股票', 'active': true, 'summary': 'T+1 · 100股/手 · 涨跌停10%'},
    ];
    store.communityCards = [
      {
        'community_id': 'comm_1',
        'name': '宽基动量轮动',
        'tier': 'SSS',
        'summary': '纯基础行情轮动',
        'cagr': 14.2,
        'oos_sharpe': 1.41,
        'max_dd': -7.2,
        'required_modules': ['basic'],
        'missing_modules': [],
        'already_imported': false,
        'spark_points': [1.0, 1.05, 1.12, 1.18],
      },
    ];

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 250));

    for (final nav in const [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]) {
      store.selectNav(nav);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'No overflow/exception on nav=$nav at 1280x800 dark mode');
      if (nav == 0) {
        expect(find.textContaining('32,480'), findsNothing);
      }
      if (nav == 3) {
        expect(find.text('✦ 我的交易策略库还没有策略'), findsOneWidget);
      }
      if (nav == 7) {
        expect(find.text('AI员工'), findsOneWidget);
        expect(find.text('SparkData 官方账号'), findsOneWidget);
        expect(find.text('市场交易规则'), findsOneWidget);
        expect(find.text('消息推送配置'), findsOneWidget);
      }
    }
  });

  test('3-state provider/datasource truth, zero fake latency, theme-preserving sync, and skip-today boundary', () async {
    final store = StudioStore();

    final untestedPr = {
      'id': 'deepseek',
      'name': 'DeepSeek-R1',
      'is_local': false,
      'key_configured': true,
      'latency_ms': 420,
    };
    final stUntested = store.resolveProviderStatus(untestedPr);
    expect(stUntested.status, 'untested');
    expect(stUntested.tone, 'amber');
    expect(stUntested.latencyMs, 0);

    final failedPr = {
      'id': 'gemini',
      'name': 'Gemini 2.5 Pro',
      'is_local': false,
      'key_configured': false,
      'test_status': 'failed',
      'last_test_message': '未配置 API Key',
    };
    final stFailed = store.resolveProviderStatus(failedPr);
    expect(stFailed.status, 'failed');
    expect(stFailed.tone, 'red');
    expect(stFailed.message, contains('未配置 API Key'));

    final passedPr = {
      'id': 'qwen',
      'name': 'Qwen-Max',
      'is_local': false,
      'key_configured': true,
      'test_status': 'passed',
      'latency_ms': 64,
    };
    final stPassed = store.resolveProviderStatus(passedPr);
    expect(stPassed.status, 'passed');
    expect(stPassed.tone, 'green');
    expect(stPassed.latencyMs, 64);

    store.marketConfigured = false;
    store.dataHub = {
      'modules': [
        {'code': 'basic', 'name': '基础行情', 'unlocked': true, 'enabled': true},
        {'code': 'financial', 'name': '财务与基本面', 'unlocked': false, 'enabled': false},
      ],
    };
    expect(store.datasourceStatus, 'yellow');
    expect(store.datasourceTone, 'amber');

    store.setDataHubRuntime('fault', error: '401 鉴权失败');
    expect(store.datasourceStatus, 'red');
    expect(store.datasourceTone, 'red');

    store.setDataHubRuntime('idle');
    store.marketConfigured = true;
    store.dataHub = {
      'datasource_health': {
        'status': 'green',
        'tested': true,
        'mode': 'authenticated',
        'unlocked_count': 8,
        'total_modules': 8,
        'label': '✓ 全量 8/8 权限已开通',
        'detail': '鉴权核验通过',
      },
      'modules': List.generate(
        8,
        (i) => {'code': 'm$i', 'name': '模块$i', 'unlocked': true, 'enabled': true},
      ),
    };
    expect(store.datasourceStatus, 'green');
    expect(store.datasourceTone, 'green');

    store.providers = [passedPr];
    store.researchExperts = [
      {
        'id': 'e_tech',
        'name': '量价分析师',
        'model': 'Qwen-Max',
        'enabled': true,
        'module_unlocked': true,
        'module_enabled': true,
      },
    ];
    store.setSkipResearchConfirmToday(true);
    expect(store.canSilentSkipResearchConfirm(), isTrue);

    store.providers = [untestedPr];
    store.researchExperts = [
      {
        'id': 'e_tech',
        'name': '量价分析师',
        'model': 'DeepSeek-R1',
        'enabled': true,
        'module_unlocked': true,
        'module_enabled': true,
      },
    ];
    expect(store.canSilentSkipResearchConfirm(), isFalse);

    store.isDark = true;
    store.pnlIntl = true;
    store.activeNav = 6;
    store.currentResearchSymbol = 'XSHE:300750';
    store.currentReport = {
      'symbol': 'XSHE:300750',
      'name': '宁德时代',
      'price': '265.80',
      'chg': '+2.15%',
    };
    await store.syncAllStatePreservingUi(preserveActiveReport: true);
    expect(store.isDark, isTrue);
    expect(store.pnlIntl, isTrue);
    expect(store.activeNav, 6);
    expect(store.currentResearchSymbol, 'XSHE:300750');
    expect(store.currentReport['symbol'], 'XSHE:300750');
    expect(store.currentReport['price'], '265.80');
  });

  test('10-route navigation mapping, Hash URL mapping, evidence card export guard, and constitution DNA compilation', () {
    expect(studioNavRoutes.length, 10);
    expect(navIndexToHash(0), '#/overview');
    expect(navIndexToHash(6), '#/research');
    expect(navIndexToHash(1), '#/data-hub');
    expect(navIndexToHash(2), '#/strategy-lab');
    expect(navIndexToHash(3), '#/library');
    expect(navIndexToHash(8), '#/community');
    expect(navIndexToHash(4), '#/constitution-risk');
    expect(navIndexToHash(5), '#/ledger-review');
    expect(navIndexToHash(9), '#/live-bridge');
    expect(navIndexToHash(7), '#/settings');

    expect(hashToNavIndex('#/overview'), 0);
    expect(hashToNavIndex('#/research'), 6);
    expect(hashToNavIndex('#/data-hub'), 1);
    expect(hashToNavIndex('#/strategy-lab'), 2);
    expect(hashToNavIndex('#/library'), 3);
    expect(hashToNavIndex('#/community'), 8);
    expect(hashToNavIndex('#/constitution-risk'), 4);
    expect(hashToNavIndex('#/ledger-review'), 5);
    expect(hashToNavIndex('#/live-bridge'), 9);
    expect(hashToNavIndex('#/settings'), 7);
    expect(hashToNavIndex('#/unknown-route'), isNull);

    final deniedShort = evaluateEvidenceCardExport({
      'name': '空曲线草稿',
      'spark_points': [1.0, 1.02],
      'gates_label': '6/6 过闸',
    });
    expect(deniedShort.allowed, isFalse);
    expect(deniedShort.reason, '请先完成真实历史数据回测后再导出研究证据卡');

    final deniedNoGates = evaluateEvidenceCardExport({
      'name': '无过闸记录草稿',
      'spark_points': [1.0, 1.02, 1.05, 1.08],
    });
    expect(deniedNoGates.allowed, isFalse);

    final allowedReal = evaluateEvidenceCardExport({
      'name': '真实回测策略',
      'spark_points': [1.0, 1.03, 1.06, 1.11],
      'gates_label': '6/6 过闸',
      'bar_count': 244,
    });
    expect(allowedReal.allowed, isTrue);

    final store = StudioStore();
    store.constitution = {
      'capital_yuan': 1000000,
      'max_drawdown_limit_pct': 10.0,
      'single_trade_stop_pct': 6.0,
      'single_position_cap_pct': 25.0,
      'max_holdings': 4,
      'forbid_st': true,
      'forbid_bse': true,
      'forbid_sub_new_60d': true,
      'blacklist': [
        {'symbol': 'XSHG:600000', 'name': '示例黑名单标的'},
      ],
      'rules': [
        {'id': 'r1', 'text': '大盘跌破60日线绝不追高', 'enabled': true},
      ],
    };
    final compiled = store.compilePromptDna(
      '遵循 {{市场规则}}，数据源 {{SparkData:基础行情}}，严格执行 {{交易宪法}} 与 {{风控红线}}。',
    );
    expect(compiled, isNot(contains('{{')));
    expect(compiled, isNot(contains('}}')));
    expect(compiled, contains('¥1000000'));
    expect(compiled, contains('账户最大回撤 ≤ 10%'));
    expect(compiled, contains('单笔止损 ≤ 6%'));
    expect(compiled, contains('禁买北交所'));
    expect(compiled, contains('大盘跌破60日线绝不追高'));
  });

  testWidgets('Research empty state has zero Moutai fallback numbers, Risk Center renders aligned summary bar, Data Hub has BYOD & SDK 0.3.0',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = _cockpitStore();
    store.marketConfigured = false;
    store.currentReport = {};
    store.symbolPool = [
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '核心观察', 'source': 'preset', 'price': '—', 'chg': '—', 'is_neg': false, 'in_stock_pool': true},
    ];
    store.constitution = {
      'capital_yuan': 1000000,
      'max_drawdown_limit_pct': -12.0,
      'single_trade_stop_pct': -6.0,
      'single_position_cap_pct': 25.0,
      'forbid_st': true,
      'forbid_bse': false,
      'forbid_sub_new_60d': true,
      'blacklist': [
        {'symbol': 'XSHE:000001', 'name': '平安银行', 'reason': '人工排除观察'},
      ],
    };

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 投资研究空态零假数校验
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('21.8x'), findsNothing);
    expect(find.textContaining('1,460'), findsNothing);
    expect(find.textContaining('1,620'), findsNothing);
    expect(find.textContaining('6.4x'), findsNothing);
    expect(find.textContaining('31.4%'), findsNothing);
    expect(find.text('84/100'), findsNothing);
    expect(find.textContaining('开始研究'), findsWidgets);

    // 2. 风控中心：顶部横向只读「我的交易铁律」与 100 万元锁定金额拉齐
    store.selectNav(4);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('risk_constitution_bar')), findsOneWidget);
    expect(find.text('我的交易铁律'), findsOneWidget);
    expect(find.text('¥1,000,000'), findsWidgets);

    // 3. 数据采集页：BYOD 本地行情表格 + SDK 0.3.0 指引且零写死人民币月费
    store.selectNav(1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('本地行情表格（CSV / Parquet）'), findsOneWidget);
    expect(find.textContaining('pip install sparkdata>=0.3.0'), findsOneWidget);
    expect(find.textContaining('+¥15/月'), findsNothing);
    expect(find.textContaining('+¥39/月'), findsNothing);
  });

  testWidgets('Trading constitution Act 4 saves fixed 1M capital & negative defaults (-12 / -6) and rolls back honestly on API failure',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockConstitutionApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.journeyActive = true;
    store.journeyStage = 4;

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.byKey(const Key('journey_const_next_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mockApi.putCount, 1);
    expect(mockApi.lastBody?['capital_yuan'], 1000000.0);
    expect(mockApi.lastBody?['max_drawdown_limit_pct'], -12.0);
    expect(mockApi.lastBody?['single_trade_stop_pct'], -6.0);

    // 后端失败时回滚内存状态并弹错误通知，绝不谎报成功
    mockApi.shouldFail = true;
    final ok = await store.saveConstitution({'max_drawdown_limit_pct': -25.0});
    await tester.pump();
    expect(ok, isFalse);
    expect(store.constitution['max_drawdown_limit_pct'], -12.0);
    expect(store.notices.last.tone, 'error');
    expect(store.toast, isNot(contains('✓ 已更新')));
    expect(store.toast, contains('保存个人交易宪法失败'));
  });

  testWidgets('OAuth device login modal displays user code, polls approval, and auto-resumes intercepted research', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockOAuthUpgradeApi();
    final store = _cockpitStore(api: mockApi);
    store.selectNav(6);

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    expect(find.textContaining('登录 SparkData', findRichText: true), findsOneWidget);

    await store.syncAndRunResearch('XSHG:600900');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('免费登录 SparkData 账号，解锁全市场 A 股与 ETF'), findsOneWidget);
    expect(find.text('✓ 完成后自动原地续跑'), findsOneWidget);

    await tester.tap(find.text('⚡ 用 SparkData 账号一键登录'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(mockApi.oauthStartCount, 1);
    expect(find.text('使用 SparkData 账号一键登录'), findsOneWidget);
    expect(find.text('安全核对码'), findsOneWidget);
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    expect(find.textContaining('⏱ 有效 10:00'), findsOneWidget);
    expect(find.text('🌐 重新弹出授权小窗'), findsOneWidget);
    expect(find.text('📋 复制链接'), findsOneWidget);
    expect(find.text('https://spark-data.cn/oauth/studio?user_code=ABCD-EFGH'), findsNothing);

    final pendingSt = await store.pollOAuthLoginOnce();
    expect(pendingSt, 'pending');
    await tester.pump(const Duration(milliseconds: 100));

    mockApi.oauthApproved = true;
    final pollSt = await store.pollOAuthLoginOnce();
    expect(pollSt, 'approved');
    await tester.pump(const Duration(milliseconds: 250));

    expect(store.oauthDialogOpen, isFalse);
    expect(store.isOAuthAuthenticated, isTrue);
    expect(mockApi.researchCalls, 2);
    expect(find.textContaining('SparkData · 1/2', findRichText: true), findsOneWidget);

    store.presentUpgradePrompt(
      const {'kind': 'login_required', 'title': '有续跑', 'detail': 'd'},
      onResume: () async {},
    );
    expect(store.hasPendingUpgradeResume, isTrue);
    store.presentUpgradePrompt(
      const {'kind': 'login_required', 'title': '无续跑', 'detail': 'd'},
    );
    expect(store.hasPendingUpgradeResume, isFalse);
    store.presentUpgradePrompt(
      const {'kind': 'login_required', 'title': '有续跑2', 'detail': 'd'},
      onResume: () async {},
    );
    await store.cancelOAuthLogin();
    expect(store.hasPendingUpgradeResume, isFalse);
  });

  testWidgets('Locked module subscribe loop opens /plans deep link, refreshes entitlements, auto-resumes, and handles 429 countdown',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockOAuthUpgradeApi()..oauthApproved = true;
    final store = _cockpitStore(api: mockApi);
    store.authInfo = {
      'mode': 'oauth',
      'authenticated': true,
      'key_source': 'oauth',
      'oauth_connected': true,
      'tenant_id_short': 'tena…8888',
    };
    store.marketConfigured = true;
    store.selectNav(1);

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    await store.toggleDataHubModule('financial', true, moduleNameFallback: '财务与基本面');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('开通「财务与基本面」模块后即可继续'), findsOneWidget);
    expect(find.text('🔒 需开通：财务与基本面'), findsOneWidget);
    expect(find.text('前往官网开通「财务与基本面」→'), findsOneWidget);

    await tester.tap(find.text('前往官网开通「财务与基本面」→'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(mockApi.lastOpenedExternalUrl, 'https://spark-data.cn/plans?product=module:financial');
    expect(store.waitingForSubscription, isTrue);

    await tester.tap(find.text('✓ 我已买完，刷新并继续'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(store.activeUpgradePrompt, isNotNull);
    expect(find.textContaining('暂未检测到该模块开通生效'), findsOneWidget);

    mockApi.financialSubscribed = true;
    await tester.tap(find.text('✓ 我已买完，刷新并继续'));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(store.activeUpgradePrompt, isNull);
    expect(mockApi.refreshEntitlementsTargets.last, 'financial');
    expect(mockApi.dataHubSyncCalls, greaterThanOrEqualTo(1));

    int retried = 0;
    store.presentUpgradePrompt(
      const {
        'kind': 'upgrade_quota',
        'reason': 'rate_limited',
        'title': '当前档位请求速率已达上限',
        'detail': '触发频控保护，等待倒计时后重试或升级配额档。',
        'primary_action': 'open_plans',
        'primary_label': '前往官网升级配额档 →',
        'upgrade_url': 'https://spark-data.cn/plans',
        'retry_after_secs': 2,
      },
      onResume: () async {
        retried += 1;
      },
    );
    await tester.pump();
    expect(find.text('⏱ 2s 后重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('▶ 立即重试原操作'), findsOneWidget);
    await tester.tap(find.text('▶ 立即重试原操作'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(retried, 1);
    expect(store.activeUpgradePrompt, isNull);
  });

  test('P1-5/P1-7/P2-4 regression: word-boundary module detection, 1M constitution prompt compiler, and 8 avoidance flags',
      () {
    final store = _cockpitStore();
    // 含 Sharpe / Open / Paper / Type / Slope / Super 绝不误判为 valuation 付费模块
    final cleanCard = <String, dynamic>{
      'name': 'Sharpe Open Paper Strategy',
      'summary': 'Type Slope Super momentum',
      'data_deps': 'SparkData (基础行情) · Sharpe Paper Open',
    };
    expect(store.resolveStrategyRequiredModules(cleanCard), ['basic']);

    // 独立 pe_ttm / PE / 估值 词边界正确识别 valuation
    final valCard = <String, dynamic>{
      'name': '低估红利',
      'data_deps': 'SparkData (基础行情 · PE / PB 估值)',
    };
    expect(store.resolveStrategyRequiredModules(valCard), containsAll(['basic', 'valuation']));

    // P1-R2-3: CSV 文件名代码推断（北交所 92/8/4 优先于上交所 9）
    expect(inferSymbolFromCsvFilename('920001.csv'), 'XBSE:920001');
    expect(inferSymbolFromCsvFilename('832566_daily.csv'), 'XBSE:832566');
    expect(inferSymbolFromCsvFilename('430047.csv'), 'XBSE:430047');
    expect(inferSymbolFromCsvFilename('600519_maotai.csv'), 'XSHG:600519');
    expect(inferSymbolFromCsvFilename('900901.csv'), 'XSHG:900901');
    expect(inferSymbolFromCsvFilename('300750.csv'), 'XSHE:300750');

    // 编译 8 项硬避雷 + 100 万默认本金
    final compiled = store.compilePromptDna('策略基线 {{交易宪法}}');
    expect(compiled, contains('¥1000000'));
    store.constitution = {
      'capital_yuan': 1000000.0,
      'max_drawdown_limit_pct': -8.0,
      'single_trade_stop_pct': -5.0,
      'single_position_cap_pct': 20.0,
      'ban_st': true,
      'ban_bse': true,
      'ban_star': true,
      'ban_chinext': true,
      'ban_new_ipo_days': 60,
      'ban_penny_stock': true,
      'ban_low_liquidity': true,
      'ban_limit_chase': true,
    };
    final strictPrompt = store.compilePromptDna('{{交易宪法}}');
    expect(strictPrompt, contains('禁买ST/*ST'));
    expect(strictPrompt, contains('禁买北交所'));
    expect(strictPrompt, contains('禁买科创板(688)'));
    expect(strictPrompt, contains('禁买创业板(300)'));
    expect(strictPrompt, contains('禁买2元以下低价股'));
    expect(strictPrompt, contains('禁买日均成交低于5000万冷门股'));
    expect(strictPrompt, contains('涨停不追买/跌停不买'));
    expect(strictPrompt, contains('禁买上市不满60日次新股'));
  });

  testWidgets('P0-1/P1-2/P1-4/P2-2/P2-3 regression: manual verify_only, skip_llm, persistent reset, quick return nav, and ledger incubate button',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockAuditRegressionApi();
    final store = _cockpitStore(api: mockApi);
    store.collabMode = 'manual';

    // 1) 人工模式 syncAndRunResearch(skipLlm: true) 显式发送 skip_llm: true
    await store.syncAndRunResearch('XSHG:600519', skipLlm: true);
    expect(mockApi.lastResearchBody?['skip_llm'], isTrue);

    // 2) 人工模式 startBoundedJob(verifyOnly: true) 显式发送 verify_only: true 且 resetBoundedArena 调后端持久化重置
    await store.startBoundedJob(
      symbol: 'XSHG:600519',
      strategyName: '手工原样策略',
      promptDna: '手工',
      userInstruction: '',
      currentCode: 'def generate_signals(bars, params):\n    return [0.5]*len(bars)',
      strategyKind: 'custom',
      dataModules: const ['basic'],
      orchMode: 'single',
      writerModel: '',
      reviewerModel: '',
      modelsLabel: '人工为主',
      dataDeps: 'SparkData (基础行情)',
      maxRounds: 1,
      stopOnPass: true,
      lookback: 20,
      stopLoss: 0.08,
      verifyOnly: true,
    );
    expect(mockApi.lastBoundedJobBody?['verify_only'], isTrue);
    expect(mockApi.lastBoundedJobBody?['writer_model'], '');

    await store.resetBoundedArena();
    expect(mockApi.boundedResetCalls, 1);
    expect(store.activeBoundedJob, isNull);

    // 3) 账本复盘页（nav=5）直接包含「🗓 跑今天收盘」按钮
    store.selectNav(5);
    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('ledger_incubate_today_btn')), findsOneWidget);

    // 4) 主控台单点快改态右上角按钮应显示「返回原页面 ›」并跳回原 journeyReturnNav(4)
    store.selectNav(4);
    store.reopenJourney(stage: 4);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('journey_top_exit_btn')), findsOneWidget);
    expect(find.text('返回原页面 ›'), findsOneWidget);
    await tester.tap(find.byKey(const Key('journey_top_exit_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(store.journeyActive, isFalse);
    expect(store.activeNav, 4);
  });

  testWidgets('AI station explicit status badges and 60s silent preflight on Start Research & Start Strategy Generate',
      (tester) async {
    tester.view.physicalSize = const Size(1500, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockAiPreflightApi();
    final store = _cockpitStore(api: mockApi);
    store.collabMode = 'ai_full';
    store.providers = [
      {
        'id': 'prov_ds',
        'name': 'deepseek-reasoner',
        'model_id': 'deepseek-reasoner',
        'base_url': 'https://api.deepseek.com/v1',
        'enabled': true,
        'key_configured': true,
        'test_status': 'untested',
        'latency_ms': 0,
        'last_test_message': '',
      },
      {
        'id': 'prov_qw',
        'name': 'qwen-max',
        'model_id': 'qwen-max',
        'base_url': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        'enabled': true,
        'key_configured': false,
        'test_status': 'failed',
        'latency_ms': 0,
        'last_test_message': 'API-KEY 无效',
      },
    ];
    store.researchExperts = [
      {'id': 'exp_1', 'name': '走势看盘员', 'model': 'deepseek-reasoner', 'enabled': true, 'required_module': 'basic'},
      {'id': 'exp_2', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
    ];
    store.roleRoutes = {
      'orch_mode': 'dual',
      'writer': 'deepseek-reasoner',
      'reviewer': 'qwen-max',
      'optimizer': '',
    };

    // 1) 投资研究顶部工位条清晰展示「未测」与「待安排」状态标签
    store.selectNav(6);
    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('research_staff_bar')), findsOneWidget);
    expect(find.text('未测'), findsWidgets);
    expect(find.text('待安排'), findsWidgets);

    // 2) 点击「▶ 开始研究」静默自动快测 -> deepseek-reasoner 测通后翻绿「已通」且零弹窗直接启动研究
    await tester.tap(find.byKey(const Key('research_start_hero_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mockApi.pingCountById['prov_ds'], 1);
    expect(mockApi.researchCalls, 1);
    expect(mockApi.lastResearchSkipLlm, isFalse);
    expect(find.byKey(const Key('ai_preflight_blocked_dialog')), findsNothing);
    expect(find.text('已通'), findsWidgets);

    // 3) 60 秒保鲜缓存内再次点击「▶ 开始研究」零重测直接放行（pingCount 仍为 1）
    await tester.tap(find.byKey(const Key('research_start_hero_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mockApi.pingCountById['prov_ds'], 1);
    expect(mockApi.researchCalls, 2);

    // 4) 切到策略工坊：2 号工位 qwen-max 显示「断开」，点「🚀 启动策略生成」立刻被拦并弹极简提示窗
    store.selectNav(2);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('lab_staff_bar')), findsOneWidget);
    expect(find.text('已通'), findsWidgets);
    expect(find.text('断开'), findsWidgets);

    await tester.ensureVisible(find.byKey(const Key('lab_start_generate_hero_btn')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('lab_start_generate_hero_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mockApi.pingCountById['prov_qw'], 1);
    expect(find.byKey(const Key('ai_preflight_blocked_dialog')), findsOneWidget);
    expect(find.text('AI 员工连通测试未通过'), findsOneWidget);
    expect(find.text('去配置 AI 员工'), findsOneWidget);
    expect(find.text('仅用本机数据先跑'), findsOneWidget);

    // 点击「仅用本机数据先跑」以 verify_only=true 启动本机 6 关检验
    await tester.tap(find.byKey(const Key('ai_preflight_fallback_local_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mockApi.boundedJobCalls, 1);
    expect(mockApi.lastBoundedVerifyOnly, isTrue);
    await store.resetBoundedArena();
    await tester.pump();
  });

  testWidgets('1280x800 topbar geometric zero-clipping across all 10 pages in Light and Dark themes', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = _cockpitStore();
    store.strategies = [
      {
        'id': 'geom_s1',
        'name': '低波红利轮动',
        'tier': 'SS',
        'status': 'READY',
        'quota': 0,
        'cagr': 14.2,
        'oos_sharpe': 1.55,
        'max_dd': -7.2,
        'gates_label': '6/6 硬闸通过',
        'spark_points': const [1.0, 1.03, 1.06, 1.09],
      },
    ];
    store.communityCards = [
      {
        'community_id': 'comm_1',
        'name': '宽基双均线趋势领航',
        'category': '动量趋势',
        'reference_tier': 'S',
        'free_ready': true,
        'required_modules': const ['basic'],
        'required_module_names': const ['基础行情'],
        'missing_modules': const [],
        'summary': '趋势跟随与波动率控仓。',
        'spark_points': const [1.0, 1.02, 1.05],
      },
    ];
    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    for (final dark in [false, true]) {
      if (store.isDark != dark) {
        store.setTheme(dark);
        await tester.pump(const Duration(milliseconds: 120));
      }
      for (int nav = 0; nav <= 9; nav++) {
        store.selectNav(nav);
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull, reason: 'No overflow on nav=$nav dark=$dark');

        final leftFinder = find.byKey(const Key('studio_topbar_left'));
        final rightFinder = find.byKey(const Key('studio_topbar_right'));
        expect(leftFinder, findsOneWidget, reason: 'studio_topbar_left on nav=$nav dark=$dark');
        expect(rightFinder, findsOneWidget, reason: 'studio_topbar_right on nav=$nav dark=$dark');

        final leftRect = tester.getRect(leftFinder);
        final rightRect = tester.getRect(rightFinder);

        expect(rightRect.right, lessThanOrEqualTo(1280.0), reason: 'Right cluster unclipped on nav=$nav dark=$dark');
        expect(leftRect.right, lessThanOrEqualTo(rightRect.left + 1.0), reason: 'Left/right no overlap on nav=$nav dark=$dark');

        if (nav == 0) {
          final ctaFinder = find.byKey(const Key('topbar_primary_cta'));
          expect(ctaFinder, findsOneWidget, reason: 'Overview topbar_primary_cta on dark=$dark');
          expect(tester.getRect(ctaFinder).right, lessThanOrEqualTo(1280.0));
        } else {
          // 非总览页顶栏精简仅保留模式切换与登录 SparkData
          expect(find.byKey(const Key('topbar_primary_cta')), findsNothing, reason: 'Non-overview page keeps clean topbar on nav=$nav');
        }

        expect(
          find.descendant(of: rightFinder, matching: find.byType(SingleChildScrollView)),
          findsNothing,
          reason: 'No silent scroll clipping inside topbar right cluster on nav=$nav',
        );
      }
    }
  });

  testWidgets('StudioInfoTip and StudioDisclosure autoExpandWhen async sync respect user toggle', (tester) async {
    final p = StudioPalette.of(false);
    bool autoExpand = false;
    late StateSetter rebuildParent;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuildParent = setState;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StudioInfoTip(p: p, message: '按需悬停查看详细说明', label: '说明'),
                  StudioDisclosure(
                    p: p,
                    title: '高级密钥区',
                    summary: autoExpand ? '已保存' : '可选',
                    autoExpandWhen: autoExpand,
                    child: const Text('DISCLOSURE_INNER_CONTENT'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.byType(Tooltip), findsOneWidget);

    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);

    rebuildParent(() => autoExpand = true);
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsOneWidget);

    await tester.tap(find.text('高级密钥区'));
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);

    rebuildParent(() => autoExpand = true);
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);
  });

  testWidgets('UX batch: Act2 subtitles, >5 research staff horizontal scrollbar, 12-per-page library & rename, community 4-button pagination, ledger dedup',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockLibraryRenameApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.journeyActive = true;
    store.journeyStage = 2;
    store.collabMode = 'ai_full';
    store.providers = [
      {'id': 'p1', 'name': 'deepseek-reasoner', 'model_id': 'deepseek-reasoner', 'enabled': true, 'key_configured': true, 'test_status': 'passed'},
    ];
    store.researchExperts = List.generate(
      7,
      (i) => {
        'id': 'exp_$i',
        'name': '投研专家 ${i + 1}',
        'role_desc': '专项研究 ${i + 1}',
        'model': i.isEven ? 'deepseek-reasoner' : '',
        'enabled': true,
        'required_module': 'basic',
      },
    );
    store.strategies = List.generate(
      15,
      (i) => {
        'id': 'strat_${i + 1}',
        'tier': i == 0 ? 'SSS' : 'S',
        'name': '我的策略卡 ${i + 1}',
        'status': 'READY',
        'status_label': '待启动',
        'gates_label': '6/6 过闸',
        'required_modules': ['basic'],
        'cagr': 12.0 + i,
        'oos_sharpe': 1.25,
        'max_dd': -7.5,
        'corr': 0.2,
        'quota': 20,
        'params_count': 3,
        'spark_points': [1.0, 1.04, 1.09, 1.14],
      },
    );
    store.communityCards = List.generate(
      14,
      (i) => {
        'community_id': 'comm_${i + 1}',
        'name': '共享范例 ${i + 1}',
        'category': '动量趋势',
        'author': '@社区',
        'reference_tier': 'S',
        'summary': '说明 ${i + 1}',
        'required_modules': ['basic'],
        'required_module_names': ['基础行情'],
        'missing_modules': const [],
        'all_modules_ready': true,
        'spark_points': [1.0, 1.03, 1.08],
        'already_imported': false,
      },
    );
    mockApi.strategies = List<JsonMap>.from(store.strategies);

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 第 2 幕「先安排AI分工」副标题更新
    expect(find.text('AI编辑自动交易规则并反复找漏洞'), findsOneWidget);
    expect(find.text('个股研究，决定是否加入交易'), findsOneWidget);

    // 进入主控台
    store.journeyCompleted = true;
    store.journeyActive = false;
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 200));

    // 2. 投资研究 > 5 位员工展示可见横向滚动条并支持滚动查看第 7 位员工
    expect(find.byKey(const Key('research_staff_h_scrollbar')), findsOneWidget);
    expect(find.byKey(const Key('research_staff_h_scrollview')), findsOneWidget);
    expect(find.byKey(const Key('research_subtabs_bar')), findsOneWidget);
    await tester.drag(find.byKey(const Key('research_staff_h_scrollview')), const Offset(-500, 0));
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.descendant(
        of: find.byKey(const Key('research_staff_h_scrollview')),
        matching: find.text('投研专家 7'),
      ),
      findsOneWidget,
    );

    // 3. 运行中心：Tab 改名 + 每页 12 张 + 首页/上一页/下一页/尾页 + 重命名弹窗持久化
    store.selectNav(3);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('✦ 我的交易策略库 (15)'), findsOneWidget);
    expect(find.text('🌐 社区共享交易策略 (14)'), findsOneWidget);
    expect(find.text('我的策略卡 1'), findsWidgets);
    expect(find.text('我的策略卡 13'), findsNothing);
    expect(find.byKey(const Key('library_page_first')), findsOneWidget);
    expect(find.byKey(const Key('library_page_prev')), findsOneWidget);
    expect(find.byKey(const Key('library_page_next')), findsOneWidget);
    expect(find.byKey(const Key('library_page_last')), findsOneWidget);

    // 翻至下一页看到第 13~15 张，再点首页回到第 1 页
    await tester.ensureVisible(find.byKey(const Key('library_page_next')));
    await tester.tap(find.byKey(const Key('library_page_next')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('我的策略卡 13'), findsOneWidget);
    expect(find.text('我的策略卡 15'), findsOneWidget);
    await tester.tap(find.byKey(const Key('library_page_first')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('我的策略卡 1'), findsWidgets);

    // 重命名按钮位于归档与删除之间，改名落盘并实时刷新
    await tester.ensureVisible(find.byKey(const Key('strategy_rename_btn')));
    await tester.tap(find.byKey(const Key('strategy_rename_btn')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byKey(const Key('strategy_rename_input')), '重命名后的核心蓝筹策略');
    await tester.tap(find.byKey(const Key('strategy_rename_confirm_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(mockApi.renameCalls, 1);
    expect(find.text('重命名后的核心蓝筹策略'), findsWidgets);

    // 4. 社区共享交易策略：标题与 4 按钮分页（首页/上一页/下一页/尾页）
    await tester.ensureVisible(find.text('🌐 社区共享交易策略 (14)'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('🌐 社区共享交易策略 (14)'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('社区共享交易策略'), findsWidgets);
    expect(find.byKey(const Key('community_page_first')), findsOneWidget);
    expect(find.byKey(const Key('community_page_last')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('community_page_last')));
    await tester.tap(find.byKey(const Key('community_page_last')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('共享范例 14'), findsOneWidget);

    // 5. 账本复盘：已移除与实盘连接重复的「安全说明 ↗」
    store.selectNav(5);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('安全说明 ↗'), findsNothing);
    expect(find.textContaining('不存券商密码 · 默认人工确认'), findsNothing);

    // 6. 投资研究进度完成态常驻回执条（彻底解决一闪而过看不见）与可关闭性校验
    store.selectNav(6);
    store.currentResearchSymbol = 'XSHG:600519';
    store.lastResearchRunReceipt = {
      'symbol': 'XSHG:600519',
      'synced_at': '2026-12-19 16:48:12',
      'latency_ms': 380,
      'modules': ['基础行情', '财报基本面'],
      'debate_mode': 'live_llm',
    };
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const Key('research_completed_receipt_bar')), findsOneWidget);
    expect(find.textContaining('① 已同步最新数据（基础行情 · 财报基本面）'), findsOneWidget);
    expect(find.textContaining('② AI 研究报告已更新'), findsOneWidget);
    await tester.tap(find.byKey(const Key('research_receipt_close_btn')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const Key('research_completed_receipt_bar')), findsNothing);
  });

  testWidgets('Act2 Kimi+GLM horizontal dock drag, Act4 risk preset active highlight, and workstation desk+chair cards across Research & Lab',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockConstitutionApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.journeyActive = true;
    store.journeyStage = 2;
    store.collabMode = 'ai_full';
    store.providers = [
      {'id': 'deepseek', 'name': 'deepseek-reasoner', 'model_id': 'deepseek-reasoner', 'base_url': 'https://api.deepseek.com/v1', 'enabled': true, 'test_status': 'untested'},
      {'id': 'qwen', 'name': 'qwen-max', 'model_id': 'qwen-max', 'base_url': 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'enabled': true, 'test_status': 'passed'},
      {'id': 'kimi', 'name': 'moonshot-v1-128k', 'model_id': 'moonshot-v1-128k', 'base_url': 'https://api.moonshot.cn/v1', 'enabled': true, 'test_status': 'untested'},
      {'id': 'glm', 'name': 'glm-4-plus', 'model_id': 'glm-4-plus', 'base_url': 'https://open.bigmodel.cn/api/paas/v4', 'enabled': true, 'test_status': 'untested'},
      {'id': 'extra1', 'name': 'gemini-2.5-pro', 'model_id': 'gemini-2.5-pro', 'base_url': 'https://generativelanguage.googleapis.com/v1beta/openai', 'enabled': true, 'test_status': 'untested'},
      {'id': 'extra2', 'name': 'qwen2.5-coder:14b', 'model_id': 'qwen2.5-coder:14b', 'base_url': 'http://127.0.0.1:11434/v1', 'enabled': true, 'test_status': 'untested'},
    ];
    store.roleRoutes = {'orch_mode': 'dual', 'writer': 'qwen-max', 'reviewer': '', 'optimizer': ''};
    store.researchExperts = [
      {'id': 'e_tech', 'name': '走势看盘员', 'model': 'qwen-max', 'enabled': true, 'required_module': 'basic'},
      {'id': 'e_fin', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
    ];

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 第 2 幕包含 Kimi 与 GLM 卡片，且顶部模型卡池带可见横向滚动条并支持鼠标横向拖拽
    expect(find.byKey(const Key('act2_model_dock_scrollbar')), findsOneWidget);
    expect(find.byKey(const Key('act2_model_dock_scrollview')), findsOneWidget);
    expect(find.text('moonshot-v1-128k'), findsOneWidget);
    expect(find.text('glm-4-plus'), findsOneWidget);
    await tester.drag(find.byKey(const Key('act2_model_dock_scrollview')), const Offset(-420, 0));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('qwen2.5-coder:14b'), findsOneWidget);

    // 2. 第 4 幕 3 个风险偏好预设点击后立即呈现明确高亮（选中带 check_circle 图标）
    store.setJourneyStage(4);
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.descendant(of: find.byKey(const Key('act4_preset_balanced')), matching: find.byIcon(Icons.check_circle_rounded)),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('act4_preset_conservative')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: find.byKey(const Key('act4_preset_conservative')), matching: find.byIcon(Icons.check_circle_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(const Key('act4_preset_balanced')), matching: find.byIcon(Icons.check_circle_rounded)),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('act4_preset_aggressive')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(of: find.byKey(const Key('act4_preset_aggressive')), matching: find.byIcon(Icons.check_circle_rounded)),
      findsOneWidget,
    );

    // 3. 投资研究与策略工坊均采用电脑桌椅工位图示，且清晰区分有 AI 员工入座 vs 空工位
    store.roleRoutes = {'orch_mode': 'dual', 'writer': 'qwen-max', 'reviewer': '', 'optimizer': ''};
    store.researchExperts = [
      {'id': 'e_tech', 'name': '走势看盘员', 'model': 'qwen-max', 'enabled': true, 'required_module': 'basic'},
      {'id': 'e_fin', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
    ];
    store.journeyCompleted = true;
    store.journeyActive = false;
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 500));
    final researchDesks = tester.widgetList<AiWorkstationDeskIcon>(find.byType(AiWorkstationDeskIcon)).toList();
    expect(researchDesks.length, 2);
    expect(researchDesks[0].occupied, isTrue);
    expect(researchDesks[1].occupied, isFalse);

    store.selectNav(2);
    await tester.pump(const Duration(milliseconds: 500));
    final labDesks = tester.widgetList<AiWorkstationDeskIcon>(find.byType(AiWorkstationDeskIcon)).toList();
    expect(labDesks.length, 2);
    expect(labDesks[0].occupied, isTrue);
    expect(labDesks[1].occupied, isFalse);
  });

  testWidgets('v0.21.1 regression: RDP disableAnimations bypass, native window mode, and 8/8 Data Hub auto-light', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final mockApi = _MockWindowAndHubApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.journeyActive = false;
    store.journeyCompleted = true;
    store.activeNav = 0;
    store.isNativeWindow = true;
    store.isFullscreen = true;
    store.marketConfigured = true;
    store.authInfo = {
      'mode': 'oauth',
      'authenticated': true,
      'oauth_connected': true,
    };
    store.strategies = [
      {
        'id': 'run_1',
        'name': '沪深300 超卖均值回踩',
        'status': 'ACTIVE',
        'tier': 'S',
        'quota': 15,
      },
    ];
    store.dataHub = {
      'total_ops': 197,
      'sync': {'tested': true, 'latency_ms': 42, 'state': 'idle', 'live_online': true},
      'datasource_health': {
        'status': 'green',
        'tested': true,
        'unlocked_count': 8,
        'total_modules': 8,
        'label': '全部权限已开通 (8/8)',
      },
      'modules': [
        {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true},
        {'code': 'financial', 'name': '财务与基本面', 'ops': 41, 'unlocked': true, 'enabled': true},
        {'code': 'index_sector', 'name': '指数与板块', 'ops': 35, 'unlocked': true, 'enabled': true},
        {'code': 'capital', 'name': '资金与交易', 'ops': 14, 'unlocked': true, 'enabled': true},
        {'code': 'valuation', 'name': '估值与因子', 'ops': 12, 'unlocked': true, 'enabled': true},
        {'code': 'fund', 'name': '基金与 ETF', 'ops': 50, 'unlocked': true, 'enabled': true},
        {'code': 'research', 'name': '一致预期与评级', 'ops': 10, 'unlocked': true, 'enabled': true},
        {'code': 'intraday', 'name': '日内分时行情', 'ops': 8, 'unlocked': true, 'enabled': true},
      ],
    };

    // 1) 模拟 Windows RDP 注入系统级 disableAnimations=true，验证 SparkDataStudioApp 内强制恢复动效
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1440, 960), disableAnimations: true),
        child: SparkDataStudioApp(store: store),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    final overviewCardElem = tester.element(find.byKey(const Key('overview_running_engine_card')));
    expect(MediaQuery.maybeDisableAnimationsOf(overviewCardElem), isFalse);

    // 2) 原生窗体下切换窗口化会调用 /api/v2/system/window-mode 并保持 isNativeWindow = true
    await store.toggleWindowMode();
    expect(store.isFullscreen, isFalse);
    expect(mockApi.windowModeCalls, 1);
    expect(mockApi.lastWindowFullscreen, isFalse);

    // 3) 数据采集数据枢纽：8/8 全通时立即展示「✦ 全维权限已激活」「全部 8/8 路实时畅通」与「通道就绪 · 按需采集」
    store.selectNav(1);
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.textContaining('✦ 全维权限已激活'), findsOneWidget);
    expect(find.textContaining('全部 8/8 路实时畅通'), findsOneWidget);
    expect(find.text('通道就绪 · 按需采集'), findsOneWidget);

    // 4) 若用户手动暂停某个已开通模块（unlocked=true, enabled=false），卡片显示「开启」而非「接通」
    final pausedMods = List<JsonMap>.from(store.dataHub['modules'] as List);
    pausedMods[7] = {...pausedMods[7], 'enabled': false};
    store.dataHub = {...store.dataHub, 'modules': pausedMods};
    store.notifyListeners();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.descendant(of: find.byKey(const Key('act3_connect_btn_intraday')), matching: find.text('开启')), findsOneWidget);
  });

  testWidgets('Station persona 4-entrypoint dialog, manual zero-clutter, review_trace & station_briefs at 1280x800',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final mockApi = _MockPersonaWorkflowApi();
    final store = _cockpitStore(api: mockApi);
    store.collabMode = 'ai_full';
    store.providers = [
      {
        'id': 'prov_ds',
        'name': 'deepseek-reasoner',
        'model_id': 'deepseek-reasoner',
        'base_url': 'https://api.deepseek.com/v1',
        'enabled': true,
        'key_configured': true,
        'test_status': 'passed',
        'latency_ms': 120,
      },
    ];
    store.roleRoutes = {
      'orch_mode': 'dual',
      'writer': 'deepseek-reasoner',
      'reviewer': 'deepseek-reasoner',
      'optimizer': '',
    };
    store.researchExperts = [
      {
        'id': 'e_tech',
        'name': '走势看盘员',
        'role_desc': '看近期涨跌趋势',
        'model': 'deepseek-reasoner',
        'enabled': true,
        'required_module': 'basic',
        'persona_preset': 'default_role',
        'custom_instruction': '',
        'has_custom_persona': false,
      },
    ];
    store.currentReport = {
      'symbol': 'XSHG:600519',
      'name': '贵州茅台',
      'price': '¥1500.00',
      'chg': '+1.20%',
      'debate_mode': 'multi_station_llm',
      'bulls': [
        {
          'title': '均线多头 [基础行情]',
          'body': '近20日走势平稳',
          'expert': '走势看盘员',
          'model_name': 'deepseek-reasoner',
        },
      ],
      'bears': [
        {
          'title': '回撤约束 [风险审计]',
          'body': '严守止损线',
          'expert': '走势看盘员',
          'model_name': 'deepseek-reasoner',
        },
      ],
      'station_briefs': [
        {
          'expert_id': 'e_tech',
          'expert_name': '走势看盘员',
          'persona_label': '价值护城河派',
          'model_name': 'deepseek-reasoner',
          'stance': 'bullish_bias',
          'headline': '量价温和上行，回撤受控',
          'key_points': ['MA20 位于 MA60 上方'],
          'risk_flags': ['短线乖离略高'],
          'watch_level': 'MA60',
          'latency_ms': 860,
          'status': 'ok',
        },
      ],
    };
    store.activeBoundedJob = {
      'id': 'job_persona_ui',
      'status': 'completed',
      'phase': 'hard_blocked',
      'current_round': 2,
      'max_rounds': 3,
      'status_line': '🛑 第 2/3 轮连续触发安全/风控硬拦截（2 轮），已自动中止防止空烧额度',
      'hard_block_card': {
        'round': 2,
        'review_outcome': 'hard_blocked',
        'reason': '红队发现未来函数风险，已保留原安全源码',
        'issues': ['禁止引用 bars[i+1] 未来收盘价'],
        'consecutive_hard_blocks': 2,
      },
      'review_trace': [
        {
          'step': 'red_review_1',
          'role': 'reviewer',
          'model': 'qwen-max',
          'persona_label': '铁面风控官',
          'approved': false,
          'severity': 'blocker',
          'issues': ['禁止引用未来数据'],
          'notes': '一审拦截未来函数',
        },
      ],
      'events': const [],
    };

    // 1) 入口 1：策略工坊（nav=2）展示工位 ⚙ 按钮、硬拦截卡、默认折叠 review_trace 并可打开弹窗保存
    store.selectNav(2);
    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('lab_persona_btn_writer')), findsOneWidget);
    expect(find.byKey(const Key('lab_hard_block_card')), findsOneWidget);
    expect(find.byKey(const Key('lab_review_trace_box')), findsOneWidget);
    expect(find.text('一审拦截未来函数'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('lab_review_trace_toggle')));
    await tester.tap(find.byKey(const Key('lab_review_trace_toggle')));
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('一审拦截未来函数'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('lab_persona_btn_writer')));
    await tester.tap(find.byKey(const Key('lab_persona_btn_writer')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('station_persona_dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('persona_preset_chip_minimal')));
    await tester.enterText(find.byKey(const Key('persona_instruction_input')), '优先大盘低换手');
    await tester.tap(find.byKey(const Key('persona_kernel_toggle')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const Key('persona_privacy_notice')), findsOneWidget);
    await tester.tap(find.byKey(const Key('persona_save_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(mockApi.workshopSaveCalls, 1);
    expect(mockApi.lastWorkshopBody?['persona_preset'], 'minimal');
    expect(store.workshopSlotHasCustomPersona('writer'), isTrue);

    // 2) 入口 2：投资研究（nav=6）展示 ⚙ 按钮并打开弹窗保存；切到「2. 看涨 vs 看跌」与「4. 完整报告」渲染真实署名与 station_briefs
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('research_persona_btn_e_tech')), findsOneWidget);
    await tester.tap(find.byKey(const Key('research_persona_btn_e_tech')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('station_persona_dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('persona_preset_chip_forensic_audit')));
    await tester.tap(find.byKey(const Key('persona_save_btn')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(mockApi.expertSaveCalls, 1);
    expect(mockApi.lastExpertBody?['persona_preset'], 'forensic_audit');

    await tester.tap(find.text('2. 看涨 vs 看跌'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('research_station_briefs_section')), findsOneWidget);
    expect(find.textContaining('走势看盘员 · deepseek-reasoner'), findsWidgets);

    await tester.tap(find.text('4. 完整报告'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('research_station_briefs_section')), findsOneWidget);

    // 老历史研报缺失 station_briefs 时安全不渲染空白卡片
    store.currentReport = {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'debate_mode': 'grounded_offline'};
    store.notifyListeners();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byKey(const Key('research_station_briefs_section')), findsNothing);

    // 3) 入口 3：系统设置（nav=7）展示策略工坊与投研 ⚙ 按钮
    store.selectNav(7);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('settings_persona_btn_writer')), findsOneWidget);
    expect(find.byKey(const Key('settings_persona_btn_exp_e_tech')), findsOneWidget);

    // 4) 入口 4：第 2 幕「先安排AI分工」展示策略工坊与投研 ⚙ 按钮
    store.reopenJourney(stage: 2);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('act2_persona_btn_writer')), findsOneWidget);
    expect(find.byKey(const Key('act2_persona_btn_exp_e_tech')), findsOneWidget);

    // 5) 纯人工模式（collabMode = 'manual'）在系统设置、投资研究、策略工坊均零渲染 ⚙ 按钮
    store.journeyActive = false;
    store.collabMode = 'manual';
    store.selectNav(7);
    store.notifyListeners();
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const Key('settings_persona_btn_writer')), findsNothing);
    expect(find.byKey(const Key('settings_persona_btn_exp_e_tech')), findsNothing);

    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const Key('research_persona_btn_e_tech')), findsNothing);

    store.selectNav(2);
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byKey(const Key('lab_persona_btn_writer')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _MockWindowAndHubApi extends Api {
  int windowModeCalls = 0;
  bool? lastWindowFullscreen;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/api/v2/system/window-mode' && method == 'POST') {
      windowModeCalls += 1;
      lastWindowFullscreen = body is JsonMap ? body['fullscreen'] == true : null;
      return {'ok': true, 'fullscreen': lastWindowFullscreen ?? true, 'applied_native': true};
    }
    return {'ok': true};
  }
}

class _MockLibraryRenameApi extends Api {
  List<JsonMap> strategies = [];
  int renameCalls = 0;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path.startsWith('/api/v2/strategies/') && path.endsWith('/rename') && method == 'POST') {
      renameCalls += 1;
      final id = path.split('/')[4];
      final newName = '${(body is JsonMap ? body['name'] : '') ?? ''}'.trim();
      strategies = strategies
          .map((c) => '${c['id']}' == id ? {...c, 'name': newName} : c)
          .toList();
      return {'ok': true, 'strategies': strategies};
    }
    if (path == '/api/v2/bootstrap') {
      return {'strategies': strategies};
    }
    return {'ok': true};
  }
}

class _MockOAuthUpgradeApi extends Api {
  bool oauthApproved = false;
  bool financialSubscribed = false;
  int oauthStartCount = 0;
  int researchCalls = 0;
  int dataHubSyncCalls = 0;
  String? lastOpenedExternalUrl;
  final List<String> refreshEntitlementsTargets = [];

  JsonMap _hubSnapshot() => {
        'catalog_source': 'live_catalog',
        'total_ops': 197,
        'enabled_modules': financialSubscribed ? ['basic', 'financial'] : ['basic'],
        'datasource_health': {
          'status': 'yellow',
          'tested': true,
          'mode': oauthApproved ? 'authenticated' : 'public_preview',
          'unlocked_count': financialSubscribed ? 2 : 1,
          'total_modules': 2,
          'label': financialSubscribed ? '权限局部开通 2/8' : '权限局部开通 1/8',
          'detail': '测试数据枢纽快照',
        },
        'modules': [
          {'code': 'basic', 'name': '基础行情', 'ops': 27, 'free_included': true, 'unlocked': true, 'enabled': true},
          {
            'code': 'financial',
            'name': '财务与基本面',
            'ops': 41,
            'free_included': false,
            'unlocked': financialSubscribed,
            'enabled': financialSubscribed,
          },
        ],
        'sync': {
          'state': 'idle',
          'status': 'idle',
          'latency_ms': 18,
          'live_online': true,
          'live_rows': 120,
          'rows_cached': 120,
          'last_sync': '2026-12-16 15:30:00',
        },
      };

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/api/v2/bootstrap') {
      return {
        'market_configured': oauthApproved,
        'auth': {
          'mode': oauthApproved ? 'oauth' : 'public_preview',
          'authenticated': oauthApproved,
          'key_source': oauthApproved ? 'oauth' : 'none',
          'oauth_connected': oauthApproved,
          'tenant_id_short': oauthApproved ? 'tena…8888' : '',
        },
        'data_hub': _hubSnapshot(),
        'symbol_pool': const [],
        'strategies': const [],
        'risk': const {},
        'execution': const {},
        'research': const {'experts': [], 'default_report': {}},
        'settings': const {'providers': [], 'role_routes': {}, 'market_profiles': []},
      };
    }
    if (path == '/api/v2/auth/oauth/start' && method == 'POST') {
      oauthStartCount += 1;
      return {
        'session_id': 'sess_demo_1',
        'user_code': 'ABCD-EFGH',
        'verification_uri_complete': 'https://spark-data.cn/oauth/studio?user_code=ABCD-EFGH',
        'expires_in': 600,
        'interval': 5,
        'browser_opened': true,
      };
    }
    if (path.startsWith('/api/v2/auth/oauth/poll')) {
      if (!oauthApproved) {
        return {'status': 'pending', 'expires_in': 590, 'interval': 5, 'next_poll_ms': 2400};
      }
      return {
        'status': 'approved',
        'auth': {
          'mode': 'oauth',
          'authenticated': true,
          'key_source': 'oauth',
          'oauth_connected': true,
          'tenant_id_short': 'tena…8888',
        },
        'data_hub': _hubSnapshot(),
        'message': 'SparkData 账号授权成功，已自动同步已开通模块权限',
      };
    }
    if (path == '/api/v2/system/open-external-url' && method == 'POST') {
      lastOpenedExternalUrl = '${(body as JsonMap?)?['url'] ?? ''}';
      return {'ok': true, 'opened_url': lastOpenedExternalUrl};
    }
    if (path == '/api/v2/data-hub/modules/toggle' && method == 'POST') {
      final code = '${(body as JsonMap?)?['code'] ?? ''}';
      if (code == 'financial' && !financialSubscribed) {
        throw ApiFailure(
          '当前账号尚未开通「财务与基本面」模块',
          code: 'module_not_unlocked',
          upgradePrompt: const {
            'kind': 'subscribe_module',
            'reason': 'module_not_subscribed',
            'title': '开通「财务与基本面」模块后即可继续',
            'detail': '当前账号尚未开通「财务与基本面」模块，前往官网订阅后回来刷新即可继续。',
            'primary_action': 'open_plans',
            'primary_label': '前往官网开通「财务与基本面」→',
            'upgrade_url': 'https://spark-data.cn/plans?product=module:financial',
            'missing_module': 'financial',
            'missing_module_name': '财务与基本面',
          },
        );
      }
      return _hubSnapshot();
    }
    if (path == '/api/v2/auth/refresh-entitlements' && method == 'POST') {
      final target = '${(body as JsonMap?)?['target_module'] ?? ''}';
      refreshEntitlementsTargets.add(target);
      return {
        'ok': true,
        'authenticated': oauthApproved,
        'target_module': target,
        'target_unlocked': financialSubscribed,
        'auto_enabled': financialSubscribed,
        'ready_to_resume': financialSubscribed,
        'auth': {
          'mode': 'oauth',
          'authenticated': true,
          'key_source': 'oauth',
          'oauth_connected': true,
          'tenant_id_short': 'tena…8888',
        },
        'data_hub': _hubSnapshot(),
        'message': financialSubscribed
            ? '✓ 已检测到「财务与基本面」模块开通并自动点亮，正在继续原操作'
            : '暂未检测到该模块开通生效；如刚完成支付，请稍等 3~5 秒后再次点击刷新',
      };
    }
    if (path == '/api/v2/data-hub/sync' && method == 'POST') {
      dataHubSyncCalls += 1;
      return _hubSnapshot();
    }
    if (path.contains('/sync-and-run') && method == 'POST') {
      researchCalls += 1;
      if (!oauthApproved) {
        throw ApiFailure(
          '免登公开预览仅支持白名单标的',
          code: 'not_in_free_pool',
          upgradePrompt: const {
            'kind': 'login_required',
            'reason': 'not_in_free_pool',
            'title': '免费登录 SparkData 账号，解锁全市场 A 股与 ETF',
            'detail': '当前为免登公开预览模式，一键登录免费账号即刻直查全市场。',
            'primary_action': 'oauth_login',
            'primary_label': '⚡ 用 SparkData 账号一键登录',
            'upgrade_url': 'https://spark-data.cn/auth?mode=signup',
          },
        );
      }
      return {
        'report': {'symbol': 'XSHG:600900', 'name': '长江电力'},
        'synced_at': '刚刚',
        'in_pool': false,
        'experts': const [],
        'latency_ms': 42,
        'debate_mode': 'structured_quant',
      };
    }
    return {'ok': true};
  }
}

class _MockConstitutionApi extends Api {
  bool shouldFail = false;
  int putCount = 0;
  JsonMap? lastBody;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/api/v2/constitution' && method == 'PUT') {
      if (shouldFail) {
        throw ApiFailure('模拟落盘拒绝');
      }
      putCount += 1;
      lastBody = body is JsonMap ? Map<String, dynamic>.from(body) : null;
      return {
        'ok': true,
        'constitution': {
          ...?lastBody,
          'updated_at': '2026-12-19 03:00:00',
        },
      };
    }
    return {'ok': true};
  }
}

class _MockAuditRegressionApi extends Api {
  JsonMap? lastResearchBody;
  JsonMap? lastBoundedJobBody;
  int boundedResetCalls = 0;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path.contains('/sync-and-run') && method == 'POST') {
      lastResearchBody = body is JsonMap ? Map<String, dynamic>.from(body) : null;
      return {
        'report': {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'debate_mode': 'manual_objective'},
        'synced_at': '刚刚',
        'in_pool': true,
        'experts': const [
          {'id': 'exp_1', 'name': '走势看盘员', 'model': 'deepseek-reasoner', 'enabled': true, 'required_module': 'basic'},
          {'id': 'exp_2', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
        ],
      };
    }
    if (path == '/api/v2/lab/bounded-jobs' && method == 'POST') {
      lastBoundedJobBody = body is JsonMap ? Map<String, dynamic>.from(body) : null;
      return {
        'job': {
          'id': 'bjob_test_01',
          'status': 'completed',
          'verify_only': lastBoundedJobBody?['verify_only'] == true,
          'current_code': lastBoundedJobBody?['current_code'] ?? '',
          'events': const [],
        },
      };
    }
    if (path == '/api/v2/lab/bounded-jobs/reset' && method == 'POST') {
      boundedResetCalls += 1;
      return {'ok': true, 'job': null};
    }
    return {'ok': true};
  }
}

class _MockAiPreflightApi extends Api {
  final Map<String, int> pingCountById = {};
  int researchCalls = 0;
  bool lastResearchSkipLlm = false;
  int boundedJobCalls = 0;
  bool lastBoundedVerifyOnly = false;
  bool dsPassed = false;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    if (path == '/api/v2/bootstrap') {
      return {
        'settings': {
          'providers': [
            {
              'id': 'prov_ds',
              'name': 'deepseek-reasoner',
              'model_id': 'deepseek-reasoner',
              'base_url': 'https://api.deepseek.com/v1',
              'enabled': true,
              'key_configured': true,
              'test_status': dsPassed ? 'passed' : 'untested',
              'latency_ms': dsPassed ? 142 : 0,
              'last_test_message': dsPassed ? '连通成功' : '',
            },
            {
              'id': 'prov_qw',
              'name': 'qwen-max',
              'model_id': 'qwen-max',
              'base_url': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
              'enabled': true,
              'key_configured': false,
              'test_status': 'failed',
              'latency_ms': 0,
              'last_test_message': 'API-KEY 无效或已过期',
            },
          ],
          'role_routes': {
            'orch_mode': 'dual',
            'writer': 'deepseek-reasoner',
            'reviewer': 'qwen-max',
            'optimizer': '',
          },
        },
        'research': {
          'experts': [
            {'id': 'exp_1', 'name': '走势看盘员', 'model': 'deepseek-reasoner', 'enabled': true, 'required_module': 'basic'},
            {'id': 'exp_2', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
          ],
        },
      };
    }
    if (path.startsWith('/api/v2/settings/providers/') && path.endsWith('/ping') && method == 'POST') {
      final pid = path.split('/')[5];
      pingCountById[pid] = (pingCountById[pid] ?? 0) + 1;
      if (pid == 'prov_ds') {
        dsPassed = true;
        return {
          'reachable': true,
          'test_status': 'passed',
          'latency_ms': 142,
          'message': '连通成功',
        };
      }
      return {
        'reachable': false,
        'test_status': 'failed',
        'latency_ms': 0,
        'message': 'API-KEY 无效或已过期',
      };
    }
    if (path.contains('/sync-and-run') && method == 'POST') {
      researchCalls += 1;
      final b = body is JsonMap ? body : null;
      lastResearchSkipLlm = b?['skip_llm'] == true;
      return {
        'report': {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'debate_mode': 'live_llm'},
        'synced_at': '刚刚',
        'in_pool': true,
        'experts': const [
          {'id': 'exp_1', 'name': '走势看盘员', 'model': 'deepseek-reasoner', 'enabled': true, 'required_module': 'basic'},
          {'id': 'exp_2', 'name': '财报体检排雷员', 'model': '', 'enabled': true, 'required_module': 'financial'},
        ],
      };
    }
    if (path == '/api/v2/lab/bounded-jobs' && method == 'POST') {
      boundedJobCalls += 1;
      final b = body is JsonMap ? body : null;
      lastBoundedVerifyOnly = b?['verify_only'] == true;
      return {
        'job': {
          'id': 'bjob_preflight_01',
          'status': 'completed',
          'verify_only': lastBoundedVerifyOnly,
          'current_code': b?['current_code'] ?? '',
          'events': const [],
        },
      };
    }
    return {'ok': true};
  }
}

class _MockPersonaWorkflowApi extends Api {
  int workshopSaveCalls = 0;
  int expertSaveCalls = 0;
  JsonMap? lastWorkshopBody;
  JsonMap? lastExpertBody;

  @override
  Future<JsonMap> request(String path, {String method = 'GET', Object? body}) async {
    final b = body is JsonMap ? Map<String, dynamic>.from(body) : <String, dynamic>{};
    if (path.startsWith('/api/v2/settings/workshop-personas/') && method == 'POST') {
      workshopSaveCalls += 1;
      lastWorkshopBody = b;
      final slot = path.split('/').last;
      final reset = b['reset_default'] == true;
      final preset = reset ? 'balanced' : '${b['persona_preset'] ?? 'balanced'}';
      final instr = reset ? '' : '${b['custom_instruction'] ?? ''}';
      return {
        'workshop_personas': {
          'writer': {
            'slot': 'writer',
            'persona_preset': slot == 'writer' ? preset : 'balanced',
            'persona_label': preset == 'minimal' ? '极简少参派' : '稳健平衡',
            'custom_instruction': slot == 'writer' ? instr : '',
            'has_custom_persona': slot == 'writer' && (preset != 'balanced' || instr.isNotEmpty),
          },
          'reviewer': {
            'slot': 'reviewer',
            'persona_preset': 'strict_risk',
            'persona_label': '铁面风控官',
            'custom_instruction': '',
            'has_custom_persona': false,
          },
          'optimizer': {
            'slot': 'optimizer',
            'persona_preset': 'prune_params',
            'persona_label': '极简压参派',
            'custom_instruction': '',
            'has_custom_persona': false,
          },
        },
      };
    }
    if (path.startsWith('/api/v2/settings/research-experts/') && method == 'POST') {
      expertSaveCalls += 1;
      lastExpertBody = b;
      final reset = b['reset_default'] == true;
      final preset = reset ? 'default_role' : '${b['persona_preset'] ?? 'default_role'}';
      final instr = reset ? '' : '${b['custom_instruction'] ?? ''}';
      return {
        'experts': [
          {
            'id': 'e_tech',
            'name': '走势看盘员',
            'role_desc': '看近期涨跌趋势',
            'model': 'deepseek-reasoner',
            'enabled': true,
            'required_module': 'basic',
            'persona_preset': preset,
            'persona_label': preset == 'forensic_audit' ? '财报排雷鹰眼' : '按岗位默认职责（推荐）',
            'custom_instruction': instr,
            'has_custom_persona': preset != 'default_role' || instr.isNotEmpty,
          },
        ],
      };
    }
    return {'ok': true};
  }
}

