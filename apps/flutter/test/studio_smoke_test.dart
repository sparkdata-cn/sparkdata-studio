import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparkdata_studio/api.dart';
import 'package:sparkdata_studio/main.dart';
import 'package:sparkdata_studio/state/nav_routes.dart';
import 'package:sparkdata_studio/state/studio_store.dart';
import 'package:sparkdata_studio/theme/studio_theme.dart';
import 'package:sparkdata_studio/widgets/share_card_exporter.dart';
import 'package:sparkdata_studio/widgets/strategy_lego_compiler.dart';
import 'package:sparkdata_studio/widgets/studio_charts.dart';
import 'package:sparkdata_studio/widgets/studio_fx.dart';

void main() {
  test('Dual theme palette locks Deep Space Navy (dark) and SparkData Brand Warm Paper (light)', () {
    expect(StudioPalette.dark.canvas, const Color(0xFF070D19));
    expect(StudioPalette.light.canvas, const Color(0xFFFAF8F3));
    expect(StudioPalette.light.brandAccent, const Color(0xFF2456A6));
    expect(StudioPalette.light.gold, const Color(0xFF8E6227));
    expect(StudioPalette.light.codeBg, const Color(0xFF17202D));
    // Strategy card theme stays consistently dark in both themes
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
    expect(paidRes.promptDna, contains('财报 PIT 现金流排雷'));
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

  testWidgets('SparkDataStudioApp renders 6+1 sidebar, bottom settings, and switches zones cleanly', (tester) async {
    tester.view.physicalSize = const Size(1600, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = StudioStore();
    store.loading = false;
    store.symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': 'ETF主仓', 'source': 'preset', 'price': '3.982', 'chg': '-0.35%', 'is_neg': true},
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '个股卫星', 'source': 'research', 'price': '1542.00', 'chg': '+1.42%', 'is_neg': false},
      {'symbol': 'XSHG:600900', 'name': '长江电力', 'category': '个股卫星', 'source': 'manual', 'price': '29.40', 'chg': '+0.40%', 'is_neg': false},
    ];
    store.strategies = [
      {'id': 'rot_v2', 'tier': 'SSS', 'name': '跨资产波动率轮动 v2', 'status': 'READY', 'status_label': '待启动', 'gates_label': '5/5 严苛过闸', 'prompt_dna': 'Prompt #P-018', 'cagr': 18.6, 'oos_sharpe': 1.48, 'max_dd': -8.6, 'corr': 0.24, 'quota': 35, 'params_count': 3},
      {'id': 'mr_v3', 'tier': 'SSS', 'name': '非空头低波均值回归 v3', 'status': 'ACTIVE', 'status_label': '运行中', 'gates_label': '6/6 严苛过闸', 'prompt_dna': 'Prompt #P-011', 'cagr': 15.4, 'oos_sharpe': 1.36, 'max_dd': -7.4, 'corr': 0.19, 'quota': 25, 'params_count': 4},
      {'id': 'div_v1', 'tier': 'S', 'name': '红利低波防守增强 v1', 'status': 'ACTIVE', 'status_label': '运行中', 'gates_label': '4/4 过闸', 'prompt_dna': 'Prompt #P-009', 'cagr': 11.8, 'oos_sharpe': 1.15, 'max_dd': -6.2, 'corr': 0.31, 'quota': 20, 'params_count': 3},
    ];
    store.risk = {
      'active_gear': {'id': 'balanced', 'name': '均衡标准档', 'l1_dd': 6, 'l2_dd': 10, 'l3_dd': 12, 'daily_stop': 3.0, 'max_stock_pct': 25, 'max_etf_pct': 45, 'max_cap_pct': 85},
      'modules': [
        {'id': 'rm_acc', 'name': '防线 1 · 账户回撤与日损锁', 'enabled': true, 'locked': false},
        {'id': 'rm_pos', 'name': '防线 2 · 标的仓位与整手反算', 'enabled': true, 'locked': false},
        {'id': 'rm_live_lock', 'name': '防线 3 · 实盘物理双锁', 'enabled': true, 'locked': true},
      ],
    };
    store.researchExperts = [
      {'id': 'e_tech', 'name': '量价与技术分析师', 'role_desc': '均线动量', 'model': 'DeepSeek-R1', 'enabled': true, 'required_module': 'basic', 'module_name': '基础行情', 'module_unlocked': true, 'module_enabled': true, 'awake': true},
      {'id': 'e_fin', 'name': '财报 PIT 排雷专家', 'role_desc': '三表质量', 'model': 'DeepSeek-R1', 'enabled': true, 'required_module': 'financial', 'module_name': '财务与基本面', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
    ];
    store.providers = [
      {'id': 'deepseek', 'name': 'DeepSeek-R1', 'base_url': 'https://api.deepseek.com/v1', 'model_id': 'deepseek-reasoner', 'role_hint': '策略撰稿', 'is_local': false, 'key_configured': false, 'key_mask': '未配置（点击配置 Key）', 'latency_ms': 420},
      {'id': 'ollama', 'name': 'Ollama 本地', 'base_url': 'http://127.0.0.1:11434/v1', 'model_id': 'qwen2.5-coder:14b', 'role_hint': '本机离线', 'is_local': true, 'key_configured': true, 'key_mask': '本机免 Key', 'latency_ms': 18},
    ];
    store.communityCards = [
      {
        'community_id': 'comm_ma_trend_01',
        'name': '宽基双均线趋势领航',
        'category': '动量趋势',
        'author': '@SparkData开源社区',
        'license': 'Apache-2.0',
        'reference_tier': 'S',
        'summary': '20/60 日均线斜率确认叠加滚动高点回撤减仓护栏。',
        'prompt_dna': 'Community #C-001',
        'required_modules': ['basic'],
        'required_module_names': ['基础行情'],
        'missing_modules': [],
        'all_modules_ready': true,
        'free_ready': true,
        'spark_points': [1.0, 1.04, 1.09, 1.15],
        'code': 'def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n',
        'already_imported': false,
        'imported_card_id': '',
      },
      {
        'community_id': 'comm_fin_pit_04',
        'name': '财报现金流 PIT 排雷盾',
        'category': '财报排雷',
        'author': '@基本面工坊',
        'license': 'Apache-2.0',
        'reference_tier': 'SSS',
        'summary': '叠加财务公告日 PIT 质量框架规避高波动回撤段。',
        'prompt_dna': 'Community #C-004',
        'required_modules': ['basic', 'financial'],
        'required_module_names': ['基础行情', '财务与基本面'],
        'missing_modules': [
          {'code': 'financial', 'name': '财务与基本面'},
        ],
        'all_modules_ready': false,
        'free_ready': false,
        'spark_points': [1.0, 1.05, 1.12, 1.20],
        'code': 'def generate_signals(bars, params):\n    return [0.5 for _ in bars]\n',
        'already_imported': false,
        'imported_card_id': '',
      },
    ];

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    expect(store.isDark, isFalse); // 启动默认浅色主题
    expect(find.text('SparkData Studio'), findsOneWidget);
    expect(find.text('🎯 交易标的池'), findsOneWidget);
    expect(find.text('① 投研与数据'), findsOneWidget);
    expect(find.text('② 策略与验证'), findsOneWidget);
    expect(find.text('③ 宪法与复盘'), findsOneWidget);
    expect(find.text('④ 系统配置'), findsOneWidget);
    expect(find.text('社区配方库'), findsOneWidget);
    expect(find.text('个股深度投研'), findsOneWidget);
    expect(find.text('AI 策略工坊'), findsOneWidget);
    expect(find.text('交易宪法与风控'), findsOneWidget);
    expect(find.text('影子账本与复盘'), findsOneWidget);
    expect(find.text('模型与数据源设置'), findsOneWidget);

    // 验证数据枢纽三层真态：盘中巡航或休市静默 + SparkData 数据原料卡 + 醒目标的池按钮 + 故障切换
    store.selectNav(1);
    await tester.pump();
    expect(
      find.text('休市静默').evaluate().isNotEmpty || find.text('盘中巡航').evaluate().isNotEmpty,
      isTrue,
    );
    expect(find.text('SparkData 数据原料卡'), findsOneWidget);
    expect(find.text('🎯 管理标的池 ›'), findsOneWidget);
    expect(find.text('基础行情'), findsWidgets);
    expect(find.text('财务与基本面'), findsWidgets);
    expect(find.text('未开通'), findsWidgets);
    expect(find.text('基金与 ETF'), findsWidgets);
    expect(find.text('日内分时行情'), findsWidgets);

    store.setDataHubRuntime('running');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('运行'), findsWidgets);

    store.setDataHubRuntime('fault', error: '网络不可达测试告警', failed: const ['basic']);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('故障'), findsWidgets);
    expect(find.text('⚡ 重试同步'), findsOneWidget);

    store.setDataHubRuntime('idle');
    await tester.pump();

    // 验证策略资产库：归档/删除 + 王冠筛选 + 社区配方库联动入口 + 研究证据卡门禁
    store.selectNav(3);
    await tester.pump();
    expect(find.text('📦 归档'), findsOneWidget);
    expect(find.text('🗑 删除'), findsOneWidget);
    expect(find.text('🗓 盘后结算'), findsOneWidget);
    expect(find.text('🧬 双卡融合'), findsOneWidget);
    expect(find.text('📥 导入 .sdcard'), findsOneWidget);
    expect(find.text('🌐 社区配方库 ↗'), findsOneWidget);
    expect(find.text('🔒 研究证据卡'), findsOneWidget);
    await tester.tap(find.text('▶  启动'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认启动该策略？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 验证独立侧栏「🌐 社区配方库」页面
    store.selectNav(8);
    await tester.pump();
    expect(find.text('开源策略配方图鉴'), findsOneWidget);
    expect(find.text('🌐 开源免费研究配方共享'), findsOneWidget);
    expect(find.text('宽基双均线趋势领航'), findsWidgets);
    expect(find.text('财报现金流 PIT 排雷盾'), findsWidgets);

    // 验证实盘物理隔离卡、诚实零数据与 15:15 盘后自动孵化开关
    store.selectNav(5);
    await tester.pump();
    expect(find.text('14 / 30 验收日'), findsNothing);
    expect(find.text('0 / 30 验收日'), findsOneWidget);
    expect(find.text('15:15 盘后自动孵化调度'), findsOneWidget);
    expect(find.text('🛡 实盘状态与安全锁'), findsOneWidget);
    expect(find.text('🔒 实盘物理锁死 · 空气隔离'), findsOneWidget);
    await tester.ensureVisible(find.text('🛡 实盘状态与安全锁'));
    await tester.tap(find.text('🛡 实盘状态与安全锁'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🔒 实盘隔离状态、风险提示与持牌终端衔接说明'), findsOneWidget);
    expect(find.text('⬇ 导出 QMT / Ptrade 模板'), findsOneWidget);
    await tester.tap(find.text('我已知晓，关闭'));
    await tester.pump(const Duration(milliseconds: 200));
    // 验证 OMS 4-Tab 实盘交割单 CSV 偏差复盘面板
    await tester.ensureVisible(find.text('🧾 交割单复盘'));
    await tester.tap(find.text('🧾 交割单复盘'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🔒 100% 本机离线解析 · 交割单永不上传云端'), findsOneWidget);
    expect(find.text('📋 载入示例 CSV'), findsOneWidget);
    expect(find.text('⚡ 执行影子盘偏差对账'), findsOneWidget);

    // 验证投研部多专家辩论进度条与右置数据枢纽按钮
    store.selectNav(6);
    await tester.pump();
    expect(find.text('✓ RV'), findsNothing);
    expect(find.text('✓ K+SC'), findsNothing);
    expect(find.text('✓ 基础行情'), findsWidgets);
    expect(find.text('⚡ 重采并启动辩论'), findsOneWidget);
    expect(find.text('数据枢纽 ↗'), findsOneWidget);
    expect(find.text('量价与技术分析师'), findsOneWidget);
    store.setResearchRuntime(true);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('✦ 采数辩论中'), findsOneWidget);
    expect(find.byType(AnticipationProgressBar), findsOneWidget);
    store.setResearchRuntime(false);
    await tester.pump();

    // Switch through all 8 zones cleanly in default Light theme to verify zero RenderFlex overflow
    for (int nav = 1; nav <= 7; nav++) {
      store.selectNav(nav);
      await tester.pump();
    }
    expect(find.text('个股深度投研成员'), findsOneWidget);
    expect(find.text('⚙ 配置 Key'), findsOneWidget);
    expect(find.text('↺ 恢复默认'), findsOneWidget);
    expect(find.text('＋ 添加模型 (2/8)'), findsOneWidget);
    expect(find.text('删除'), findsWidgets);
    expect(find.text('全局主题配色与视觉偏好'), findsNothing);
    // 验证删除模型网关弹出二次确认框
    await tester.tap(find.text('删除').first);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认删除 AI 模型网关？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // Switch to Dark theme via topbar pill and verify all 8 zones again
    await tester.tap(find.text('☾ 深空蓝'));
    await tester.pump();
    expect(store.isDark, isTrue);
    for (int nav = 0; nav <= 7; nav++) {
      store.selectNav(nav);
      await tester.pump();
    }
    // Verify AI Lab: 5 archetype cards, Lego 4-slot builder, 6 gates, custom Prompt DNA
    store.selectNav(2);
    await tester.pump();
    expect(find.text('AI 模型协作编排'), findsOneWidget);
    expect(find.text('选模型'), findsOneWidget);
    expect(find.text('配策略'), findsOneWidget);
    expect(find.text('沙箱实测'), findsOneWidget);
    expect(find.text('策略共创工坊'), findsOneWidget);
    expect(find.text('#P-018'), findsNothing);
    expect(find.text('#P-019'), findsNothing);
    expect(find.text('🧩 积木共创'), findsOneWidget);
    expect(find.text('⚡ 动量猎手'), findsOneWidget);
    expect(find.text('🛡 红利守卫'), findsOneWidget);
    expect(find.text('💬 对话共创与研发反馈'), findsOneWidget);
    expect(find.text('ⓘ DSR'), findsWidgets);
    expect(find.text('DSR 防过拟合 / 参数'), findsOneWidget);
    expect(find.text('策略闯关'), findsWidgets);
    expect(find.text('过闸即停'), findsOneWidget);
    expect(find.text('🔒 终极过关卡'), findsOneWidget);
    expect(find.text('↙ 反向衔接'), findsOneWidget);
    expect(find.text('↺ 恢复默认闸门'), findsOneWidget);
    expect(find.text('🏅 标准考场 · 过闸定 S · 可冲刺 SS / SSS (6/6)'), findsOneWidget);

    // 验证「大门敞开」+ 公平性封顶最高 A 级 + 「一键恢复默认闸门」
    final openGateBtn = find.text('🔓 敞开').first;
    await tester.ensureVisible(openGateBtn);
    await tester.tap(openGateBtn);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🔓 大门敞开 · 跳过'), findsOneWidget);
    expect(find.textContaining('降级考场 · 最高 A 级'), findsOneWidget);
    expect(find.textContaining('公平性规则：'), findsOneWidget);

    await tester.ensureVisible(find.text('↺ 恢复默认闸门'));
    await tester.tap(find.text('↺ 恢复默认闸门'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🏅 标准考场 · 过闸定 S · 可冲刺 SS / SSS (6/6)'), findsOneWidget);
    expect(find.text('🔓 大门敞开 · 跳过'), findsNothing);

    // 验证新增自创闸门在蛇形赛道中 0 溢出且保持加严考场 S / SS / SSS 资格
    await tester.ensureVisible(find.text('＋ 自创闸门 (6/10)'));
    await tester.tap(find.text('＋ 自创闸门 (6/10)'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('添加闸门'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🏅 加严考场 · 过闸定 S · 可冲刺 SS / SSS (7/7)'), findsOneWidget);
    expect(find.text('胜率底线校验'), findsOneWidget);
    await tester.ensureVisible(find.text('↺ 恢复默认闸门'));
    await tester.tap(find.text('↺ 恢复默认闸门'));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.ensureVisible(find.text('＋ 空白自创'));
    await tester.tap(find.text('＋ 空白自创'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('🧬 空白自创 Prompt 基因（DNA）'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '基因名称'), '低波红利轮动测试');
    await tester.tap(find.text('✦ 创建并启用基因'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('✦ 低波红利轮动测试'), findsOneWidget);
    expect(find.text('#P-020'), findsNothing);
    expect(find.text('⚗ 原料消融 A/B 对比'), findsOneWidget);
    // 验证诚实空态与频率/区间压力测试控制条
    expect(find.text('尚未运行本地沙箱实测（拒绝展示预设假曲线）'), findsOneWidget);
    expect(find.text('日线 1D'), findsOneWidget);
    expect(find.text('60分钟'), findsOneWidget);
    expect(find.text('熊市回撤段'), findsOneWidget);
    expect(find.text('高波震荡段'), findsOneWidget);
    expect(find.text('▶ 按此区间实测'), findsOneWidget);

    // 验证「🛠 手搓卡牌」与「🌐 多标的轮动」工坊切换（顶栏零跳位）
    await tester.ensureVisible(find.text('🛠 手搓卡牌'));
    await tester.tap(find.text('🛠 手搓卡牌'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🔒 本机离线沙箱鉴定 · 源码永不上传云端'), findsOneWidget);
    expect(find.text('🏅 手搓策略鉴定单 & 策略证据验印台'), findsOneWidget);
    expect(find.text('⚡ 隔离沙箱鉴定并自动铸卡入库'), findsOneWidget);

    await tester.tap(find.text('🌐 多标的轮动'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🌐 多标的横截面轮动实测台'), findsOneWidget);
    expect(find.text('全维12篮'), findsOneWidget);
    expect(find.text('⚡ 运行多标的轮动回测并自动铸卡'), findsOneWidget);

    // 验证总览页「交易标的池」放大镜搜索 + 加入标的池按钮展示
    store.clearNotices();
    store.selectNav(0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('搜股'), findsOneWidget);
    await tester.ensureVisible(find.text('搜股'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, '中证500');
    await tester.tap(find.text('搜股'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('中证500ETF'), findsOneWidget);
    expect(find.text('510500'), findsOneWidget);
    expect(find.text('加入标的池'), findsWidgets);

    // 验证右下角持久化通知卡片：不自动消失，需用户主动点击「好的」或「×」关闭
    store.clearNotices();
    await tester.pump();
    store.showToast('✓ 已完成持久化提示卡片实测校验');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsOneWidget);
    expect(find.text('好的'), findsOneWidget);
    // 等待 5 秒仍保留在屏幕，不会自动消失
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsOneWidget);
    await tester.tap(find.text('好的'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('✓ 已完成持久化提示卡片实测校验'), findsNothing);

    // 再次弹出通知，验证点击右上角 × 关闭按钮生效
    store.showToast('🔒 测试权限提示，等待点击关闭图标');
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('状态与权限提示'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🔒 测试权限提示，等待点击关闭图标'), findsNothing);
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
    expect(find.text('👑 王冠 SSS'), findsOneWidget);
    expect(find.text('✓ 财务与基本面'), findsOneWidget);
    expect(find.text('历史回测区间统计 · 不构成投资建议'), findsOneWidget);
    expect(find.text('🔒 零密钥脱敏 · 本机生成'), findsOneWidget);
    expect(find.text('A 组 · 仅基础行情'), findsOneWidget);
  });

  test('Data Hub trading-session clock, per-module cable speeds, and neutral research WeChat copy', () {
    // 2026-12-07 是周一
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 2, 0)), isTrue); // 北京 10:00 上午盘
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 4, 0)), isFalse); // 北京 12:00 午休
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 6, 30)), isTrue); // 北京 14:30 下午盘
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 7, 7, 30)), isFalse); // 北京 15:30 休市
    expect(isCnMarketTradingSession(DateTime.utc(2026, 12, 6, 2, 0)), isFalse); // 周日休市

    expect(moduleCableSpeed('intraday'), greaterThan(moduleCableSpeed('basic')));
    expect(moduleCableSpeed('basic'), greaterThan(moduleCableSpeed('fund')));
    expect(moduleCableSpeed('fund'), greaterThan(moduleCableSpeed('valuation')));
    expect(moduleCableSpeed('valuation'), greaterThan(moduleCableSpeed('financial')));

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

    // 尝试敞开或拆除 AST 锁定闸门均应被拦截
    store.toggleGateOpen('g_ast');
    expect(store.customGates.first['enabled'], isTrue);
    store.removeGate('g_ast');
    expect(store.customGates.length, 6);

    // 敞开 1 道官方基准闸门 → 失去 SSS 资格
    store.toggleGateOpen('g_dd');
    expect(store.evaluateGatesFairness().sssEligible, isFalse);

    // 一键恢复默认 → 重获 SSS 资格
    store.resetDefaultGates();
    expect(store.customGates.length, 6);
    expect(store.evaluateGatesFairness().sssEligible, isTrue);

    // 拆除至 3 道下限后不可继续拆除
    store.removeGate('g_sharpe');
    store.removeGate('g_dd');
    store.removeGate('g_slip');
    expect(store.customGates.length, 3);
    store.removeGate('g_corr');
    expect(store.customGates.length, 3); // 硬下限 3 道

    // 3 道全闭合时敞开 1 道剩下 2 道闭合（允许），再敞开第 2 道只剩 1 道闭合（禁止）
    store.toggleGateOpen('g_corr');
    expect(store.customGates.where((g) => g['enabled'] == false).length, 1);
    store.toggleGateOpen('g_dsr');
    expect(store.customGates.where((g) => g['enabled'] == false).length, 1); // 硬下限 2 道闭合

    // 恢复默认并新增 1 道闭合自创闸门 → 加严考场仍可冲刺 SSS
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

  testWidgets('1280x800 narrow desktop zero-overflow across all 9 pages incl. Dark Mode nav=8', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = StudioStore();
    store.loading = false;
    store.marketConfigured = false;
    store.isDark = true;
    store.overview = {'shadow_equity': 0.0, 'drawdown_pct': 0.0, 'events': []};
    store.symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': '核心宽基', 'source': 'default', 'price': '3.982', 'chg': '+0.40%', 'is_neg': false},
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
        {'id': 'rm2', 'name': '高波降仓守卫', 'enabled': true, 'kind': 'vol', 'summary': 'HV20 > 28% => 降权'},
      ],
      'net_exposure_pct': 0,
      'cash_buffer_pct': 100,
      'drawdown_pct': 0.0,
    };
    store.execution = {'positions': [], 'orders': [], 'attributions': [], 'cash_yuan': 0.0, 'total_equity_yuan': 0.0};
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

    // 遍历全部 9 页（含 nav=8 社区卡牌库与空库诚实态），严查零 RenderFlex 溢出与零假数据
    for (final nav in const [0, 1, 2, 3, 4, 5, 6, 7, 8]) {
      store.selectNav(nav);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'No overflow/exception on nav=$nav at 1280x800 dark mode');
      if (nav == 0) {
        expect(find.textContaining('32,480'), findsNothing);
      }
      if (nav == 3) {
        expect(find.text('✦ 策略资产库为空'), findsOneWidget);
        expect(find.text('📥 导入 .sdcard 文件'), findsOneWidget);
      }
      if (nav == 7) {
        expect(find.text('连通性体检与状态总览'), findsOneWidget);
        expect(find.text('⚡ 一键测试模型与数据源'), findsOneWidget);
        expect(find.textContaining('○ 待验收'), findsWidgets);
        expect(find.text('L1 本机 Webhook 信号推送（${store.secretStorageLabel}）'), findsOneWidget);
      }
    }
  });

  test('3-state provider/datasource truth, zero fake latency, theme-preserving sync, and skip-today boundary', () async {
    final store = StudioStore();

    // 1. 未测试模型严禁展示旧假延迟，必须为 yellow / untested / 0ms
    final untestedPr = {
      'id': 'deepseek',
      'name': 'DeepSeek-R1',
      'is_local': false,
      'key_configured': true,
      'latency_ms': 420, // 旧残留数字，未测时必须清零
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

    // 2. 数据源权威三态：免 Key 公开预览 1/8 为 yellow，故障为 red，8/8 全通为 green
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

    // 3. 投研前置弹窗今日静默安全边界：全绿可静默，一旦模型未测或配置改动立即强制恢复弹窗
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

    // 修改模型为未测网关后，哪怕勾选了今日不再弹窗也必须回落 false 强制拦截提醒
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

    // 4. syncAllStatePreservingUi 严格锁定深浅主题、红绿偏好、当前导航与在读非默认研报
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

  testWidgets('6-tier codex, promotion radar sprint-to-lab, research pre-check modal & unpooled anchor, and shutdown dialog', (tester) async {
    tester.view.physicalSize = const Size(1600, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = StudioStore();
    store.loading = false;
    store.symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': 'ETF主仓', 'source': 'preset', 'price': '3.982', 'chg': '+0.40%', 'is_neg': false},
    ];
    store.strategies = [
      {
        'id': 'card_s',
        'tier': 'S',
        'proven_30d': true,
        'incubation_days': 31,
        'name': '翡翠过闸趋势 v1',
        'status': 'READY',
        'gates_label': '6/6 严苛过闸',
        'prompt_dna': '均线突破与波动率控仓',
        'cagr': 13.5,
        'oos_sharpe': 1.18,
        'max_dd': -11.2,
        'corr': 0.35,
        'params_count': 4,
        'required_modules': ['basic', 'valuation'],
        'code': 'def generate_signals(bars, params):\n    return [0.6 for _ in bars]\n',
        'tier_report': {
          'tier': 'S',
          'next_tier': 'SS',
          'tier_score': 74,
          'is_real_data': true,
          'strict_eligible': true,
          'missing_requirements': ['样本外 OOS 夏普需 ≥ 1.35（当前 1.18，差 +0.17）'],
          'upgrade_prompt_hint': '请压缩回撤并提升 OOS 夏普至 1.35 以上以晋升 SS 史诗级',
        },
      },
      {
        'id': 'card_ss',
        'tier': 'SS',
        'name': '星云多因子轮动 v2',
        'status': 'ACTIVE',
        'quota': 25,
        'cagr': 16.8,
        'oos_sharpe': 1.42,
        'max_dd': -8.4,
      },
      {
        'id': 'card_crown',
        'tier': 'SSS',
        'crown_verified': true,
        'incubation_days': 35,
        'name': '王冠全息防守 v3',
        'status': 'ACTIVE',
        'quota': 30,
        'cagr': 21.4,
        'oos_sharpe': 1.72,
        'max_dd': -6.5,
      },
    ];
    store.providers = [
      {'id': 'deepseek', 'name': 'DeepSeek-R1', 'base_url': 'https://api.deepseek.com/v1', 'model_id': 'deepseek-reasoner', 'is_local': false, 'key_configured': true, 'test_status': 'untested', 'latency_ms': 0},
    ];
    store.researchExperts = [
      {'id': 'e_tech', 'name': '量价与技术分析师', 'model': 'DeepSeek-R1', 'enabled': true, 'required_module': 'basic', 'module_name': '基础行情', 'module_unlocked': true, 'module_enabled': true},
    ];
    // 设置一个未在标的池中的当前研究标的 + 6 章节深度研报
    store.currentResearchSymbol = 'XSHG:600036';
    store.currentReport = {
      'symbol': 'XSHG:600036',
      'name': '招商银行',
      'price': '38.65',
      'chg': '+1.85%',
      'is_neg': false,
      'market_session': 'post_close',
      'price_basis_label': '当日收盘 · 12-10',
      'word_count': 2480,
      'lab_hypothesis_prompt': '当 PB 处于近3年 30% 分位以下且站上 MA60 时分批建仓，跌破 7% 追踪止损',
      'data_modules_used': ['basic'],
      'report_sections': List.generate(
        6,
        (i) => {
          'id': 'sec_${i + 1}',
          'title': '0${i + 1}. 深度投研章节标题 ${i + 1}',
          'module_tag': '基础行情',
          'expert': '量价与技术分析师',
          'key_metrics': [
            {'label': '核心观测', 'value': '达标'},
          ],
          'paragraphs': ['章节 ${i + 1} 客观事实正文内容，严格基于真实切片不构成投资建议。'],
          'bullets': ['结构化要点 ${i + 1}'],
        },
      ),
    };
    store.researchHistory = [
      {'id': 'rep_2', 'symbol': 'XSHG:600036', 'synced_at': '2026-12-10 15:20', 'price_basis_label': '当日收盘', 'price': '38.65', 'chg': '+1.85%', 'word_count': 2480},
      {'id': 'rep_1', 'symbol': 'XSHG:600036', 'synced_at': '2026-12-09 15:18', 'price_basis_label': '当日收盘', 'price': '37.95', 'chg': '+0.62%', 'word_count': 2360},
    ];

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    // 1. 策略资产库：验证 6 阶典藏图鉴进度条、30日实证勋章、稀有度晋升雷达与「🛡 证据升阶」闭环跳转 AI 策略工坊
    store.selectNav(3);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🏆 6 阶典藏图鉴进度'), findsOneWidget);
    expect(find.text('已点亮 4 / 6 阶'), findsOneWidget);
    expect(find.text('🏅 30日实证'), findsOneWidget);
    expect(find.text('🏆 稀有度晋升雷达'), findsOneWidget);
    expect(find.textContaining('🛡 证据升阶 → 补齐研究短板'), findsOneWidget);

    await tester.ensureVisible(find.textContaining('🛡 证据升阶 → 补齐研究短板'));
    await tester.tap(find.textContaining('🛡 证据升阶 → 补齐研究短板'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(store.activeNav, 2); // 自动携源码与短板指令跳入 AI 策略工坊

    // 2. 投研部：验证未入池标的置顶强高亮锚点卡、最新采回价格优先、6 章节深度研报、历史下拉与启动前置确认弹窗
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('当前研究（未入池）'), findsOneWidget);
    expect(find.text('＋ 加入标的池'), findsOneWidget);
    expect(find.textContaining('38.65'), findsWidgets);

    // 切换到「4. 研报档案」验证 6 章节完整版与历史时间轴下拉
    await tester.tap(find.text('4. 研报档案'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('深度结构化投研档案（6 章节完整版）'), findsOneWidget);
    expect(find.text('01. 深度投研章节标题 1'), findsOneWidget);
    expect(find.text('06. 深度投研章节标题 6'), findsOneWidget);
    expect(find.text('🕒 历史档案（2 份）▾'), findsOneWidget);

    // 点击「⚡ 重采并启动辩论」触发前置连通性确认弹窗
    await tester.tap(find.text('⚡ 重采并启动辩论'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('启动投研前 · 模型与数据源连通确认'), findsOneWidget);
    expect(find.text('⚡ 就地一键测试'), findsOneWidget);
    expect(find.text('今日连通全绿时不再重复弹窗'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 3. 左下角「完全关闭系统」按钮（单一电源矢量图标，无重复符号）二次确认弹窗
    expect(find.text('完全关闭系统'), findsOneWidget);
    expect(find.text('⏻ 完全关闭系统'), findsNothing);
    await tester.tap(find.text('完全关闭系统'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认完全关闭 SparkData Studio？'), findsOneWidget);
    expect(find.text('确认完全关闭'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 4. 验证 SS 级 + 30日实证在 5:7 典藏分享海报上的渲染
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CollectibleSharePoster(
              card: {
                'name': '星云史诗实证 v5',
                'tier': 'SS',
                'proven_30d': true,
                'incubation_days': 30,
                'cagr': 17.6,
                'oos_sharpe': 1.46,
                'max_dd': -7.8,
                'gates_label': '6/6 过闸',
                'spark_points': [1.0, 1.05, 1.11, 1.18],
              },
              checksumSha256: '1234567890abcdef1234567890abcdef',
              requiredModuleNames: ['基础行情'],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('◆ SS 史诗'), findsOneWidget);
    expect(find.text('🏅 30日实证'), findsOneWidget);
  });

  test('4-stage grouped navigation routes, Hash URL mapping, evidence card export guard, and constitution DNA compilation', () {
    expect(studioNavRoutes.length, 9);
    expect(navIndexToHash(0), '#/overview');
    expect(navIndexToHash(6), '#/research');
    expect(navIndexToHash(1), '#/data-hub');
    expect(navIndexToHash(2), '#/strategy-lab');
    expect(navIndexToHash(3), '#/library');
    expect(navIndexToHash(8), '#/community');
    expect(navIndexToHash(4), '#/constitution-risk');
    expect(navIndexToHash(5), '#/ledger-review');
    expect(navIndexToHash(7), '#/settings');

    expect(hashToNavIndex('#/overview'), 0);
    expect(hashToNavIndex('#/research'), 6);
    expect(hashToNavIndex('#/data-hub'), 1);
    expect(hashToNavIndex('#/strategy-lab'), 2);
    expect(hashToNavIndex('#/library'), 3);
    expect(hashToNavIndex('#/community'), 8);
    expect(hashToNavIndex('#/constitution-risk'), 4);
    expect(hashToNavIndex('#/ledger-review'), 5);
    expect(hashToNavIndex('#/settings'), 7);
    expect(hashToNavIndex('#/unknown-route'), isNull);

    // 证据卡导出门禁：不足 4 个有效回测点或无真实过闸记录时一律拦截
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
    expect(deniedNoGates.reason, '请先完成真实历史数据回测后再导出研究证据卡');

    final allowedReal = evaluateEvidenceCardExport({
      'name': '真实回测策略',
      'spark_points': [1.0, 1.03, 1.06, 1.11],
      'gates_label': '6/6 过闸',
      'bar_count': 244,
    });
    expect(allowedReal.allowed, isTrue);

    // 个人交易宪法与市场 Profile 动态编译 DNA（零花括号占位符残留）
    final store = StudioStore();
    store.constitution = {
      'capital_yuan': 250000,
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
    expect(compiled, contains('¥250000'));
    expect(compiled, contains('账户最大回撤 ≤ 10%'));
    expect(compiled, contains('单笔止损 ≤ 6%'));
    expect(compiled, contains('禁买北交所'));
    expect(compiled, contains('大盘跌破60日线绝不追高'));
  });

  testWidgets('Research empty state has zero Moutai fallback numbers, Constitution & Risk page renders, BYOD & builtin example toggle work', (tester) async {
    tester.view.physicalSize = const Size(1440, 920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final store = StudioStore();
    store.loading = false;
    store.marketConfigured = false;
    // 确保个股深度投研处于尚未采集研报的初始空态
    store.currentReport = {};
    store.symbolPool = [
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '核心观察', 'source': 'preset', 'price': '—', 'chg': '—', 'is_neg': false},
    ];
    store.strategies = [
      {
        'id': 'seed_demo_1',
        'name': '均线红利示例配方',
        'tier': 'S',
        'status': 'READY',
        'is_builtin_example': true,
        'gates_label': '6/6 过闸',
        'cagr': 12.1,
        'oos_sharpe': 1.25,
        'max_dd': -7.5,
      },
      {
        'id': 'user_card_1',
        'name': '我的自研趋势策略 v1',
        'tier': 'A',
        'status': 'READY',
        'is_builtin_example': false,
        'gates_label': '6/6 过闸',
        'spark_points': [1.0, 1.02, 1.05, 1.09],
        'cagr': 10.4,
        'oos_sharpe': 1.12,
        'max_dd': -8.1,
      },
    ];
    store.constitution = {
      'capital_yuan': 100000,
      'max_drawdown_limit_pct': 12.0,
      'single_trade_stop_pct': 8.0,
      'single_position_cap_pct': 30.0,
      'max_holdings': 5,
      'holding_horizon': '周频波段 (5~20日)',
      'style_tags': ['红利低波', '顺势动量'],
      'forbid_st': true,
      'forbid_bse': false,
      'forbid_sub_new_60d': true,
      'blacklist': [
        {'symbol': 'XSHE:000001', 'name': '平安银行', 'reason': '人工排除观察'},
      ],
      'rules': [
        {'id': 'rule_1', 'text': '单日亏损超2%停止开新仓', 'source': 'review_import', 'enabled': true},
      ],
    };

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1. 首启 3 步极简导览条展示与可关闭，左下角单一电源图标「完全关闭系统」按钮
    expect(find.textContaining('3 步开启个人量化闭环'), findsOneWidget);
    expect(find.text('完全关闭系统'), findsOneWidget);
    expect(find.byIcon(Icons.power_settings_new_rounded), findsOneWidget);
    expect(find.text('⏻ 完全关闭系统'), findsNothing);

    // 2. 个股深度投研空态零假数校验：严禁出现任何茅台特征兜底静态数字
    store.selectNav(6);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('21.8x'), findsNothing);
    expect(find.textContaining('1,460'), findsNothing);
    expect(find.textContaining('1,620'), findsNothing);
    expect(find.textContaining('6.4x'), findsNothing);
    expect(find.textContaining('31.4%'), findsNothing);
    expect(find.textContaining('17.2%'), findsNothing);
    expect(find.textContaining('距财报 48 日'), findsNothing);
    expect(find.textContaining('距定期报告 42 天'), findsNothing);
    expect(find.text('84/100'), findsNothing);
    expect(find.text('—'), findsWidgets);

    // 3. 交易宪法与风控页：核心宪法模块、禁买黑名单、踩坑铁律库与 AI 编译预览入口
    store.selectNav(4);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('我的个人交易宪法'), findsOneWidget);
    expect(find.text('禁买 ST/*ST'), findsOneWidget);
    expect(find.text('禁买北交所'), findsOneWidget);
    expect(find.text('禁买上市不满 60 日次新'), findsOneWidget);
    expect(find.textContaining('单日亏损超2%停止开新仓'), findsOneWidget);
    expect(find.textContaining('预览注入 AI 的完整宪法上下文'), findsOneWidget);

    // 4. 数据枢纽页：BYOD 本地行情挂载卡片、SDK 0.3.0 指引且零写死人民币月费
    store.selectNav(1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('本地自有行情挂载（BYOD · CSV / Parquet）'), findsOneWidget);
    expect(find.text('pip install sparkdata>=0.3.0'), findsOneWidget);
    expect(find.textContaining('+¥15/月'), findsNothing);
    expect(find.textContaining('+¥39/月'), findsNothing);

    // 5. 策略资产库：官方示例配方角标与「隐藏示例卡」开关生效，术语升级为「🛡 影子盘模拟实证」
    store.selectNav(3);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('官方示例配方'), findsWidgets);
    expect(find.textContaining('隐藏示例卡'), findsOneWidget);
    expect(find.text('🔥 实盘淬火'), findsNothing);
    await tester.tap(find.textContaining('隐藏示例卡'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('均线红利示例配方'), findsNothing);
    expect(find.text('我的自研趋势策略 v1'), findsWidgets);
  });

  testWidgets('Trading constitution saves negative defaults (-12 / -6) and rolls back honestly on API failure', (tester) async {
    tester.view.physicalSize = const Size(1600, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockApi = _MockConstitutionApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.selectNav(4);

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump(const Duration(milliseconds: 200));

    // 1) 新用户未改动默认 -12.0 / -6.0 直接点击「✓ 保存交易宪法参数」应成功提交至 PUT /api/v2/constitution
    await tester.tap(find.text('✓ 保存交易宪法参数'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(mockApi.putCount, 1);
    expect(mockApi.lastBody?['max_drawdown_limit_pct'], -12.0);
    expect(mockApi.lastBody?['single_trade_stop_pct'], -6.0);
    expect(store.toast, contains('✓ 个人交易宪法已保存并全局生效'));

    // 2) 当后端返回失败时：必须回滚内存状态并弹错误通知，绝不谎报「✓ 已更新当前会话」
    mockApi.shouldFail = true;
    final ok = await store.saveConstitution({'capital_yuan': 888888.0});
    await tester.pump();
    expect(ok, isFalse);
    expect(store.constitution['capital_yuan'], 100000.0);
    expect(store.notices.last.tone, 'error');
    expect(store.toast, isNot(contains('✓ 已更新')));
    expect(store.toast, contains('保存个人交易宪法失败'));
  });

  testWidgets('OAuth device login modal displays user code, polls approval, and auto-resumes intercepted research', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockApi = _MockOAuthUpgradeApi();
    final store = StudioStore(api: mockApi);
    store.loading = false;
    store.selectNav(6);

    await tester.pumpWidget(SparkDataStudioApp(store: store));
    await tester.pump();

    // 未登录态顶栏展示「登录 SparkData」胶囊（RichText 渲染）
    expect(find.textContaining('登录 SparkData', findRichText: true), findsOneWidget);

    // 1) 发起非白名单标的投研，服务端返回结构化 login_required upgrade_prompt
    await store.syncAndRunResearch('XSHG:600900');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('免费登录 SparkData 账号，解锁全市场 A 股与 ETF'), findsOneWidget);
    expect(find.text('✓ 完成后自动原地续跑'), findsOneWidget);

    // 2) 点击「⚡ 用 SparkData 账号一键登录」，切入极简 OAuth 等待浮层并展示紧凑核对码、倒计时与重弹入口（无冗长 URL 墙）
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

    // 2.5) pending 响应带精确 next_poll_ms 时能安全继续等待
    final pendingSt = await store.pollOAuthLoginOnce();
    expect(pendingSt, 'pending');
    await tester.pump(const Duration(milliseconds: 100));

    // 3) 模拟官网用户点「确认授权」，单次轮询通过后关闭弹窗、更新顶栏并自动原地续跑投研
    mockApi.oauthApproved = true;
    final pollSt = await store.pollOAuthLoginOnce();
    expect(pollSt, 'approved');
    await tester.pump(const Duration(milliseconds: 250));

    expect(store.oauthDialogOpen, isFalse);
    expect(store.isOAuthAuthenticated, isTrue);
    expect(mockApi.researchCalls, 2); // 首次被拦截 + 登录后自动续跑 1 次
    expect(find.textContaining('SparkData · 1/2', findRichText: true), findsOneWidget);

    // 4) 验证打开无续跑闭包的新弹窗与取消 OAuth 均清理旧续跑回调（防止串扰）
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

  testWidgets('Locked module subscribe loop opens /plans deep link, refreshes entitlements, auto-resumes, and handles 429 countdown', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final mockApi = _MockOAuthUpgradeApi()..oauthApproved = true;
    final store = StudioStore(api: mockApi);
    store.loading = false;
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

    // 1) 已登录点击未开通模块 financial -> 弹出结构化订阅弹窗（含预选深链）
    await store.toggleDataHubModule('financial', true, moduleNameFallback: '财务与基本面');
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('开通「财务与基本面」模块后即可继续'), findsOneWidget);
    expect(find.text('🔒 需开通：财务与基本面'), findsOneWidget);
    expect(find.text('前往官网开通「财务与基本面」→'), findsOneWidget);

    // 2) 点击前往官网开通 -> 调用后端安全拉起系统浏览器并进入等待订阅态
    await tester.tap(find.text('前往官网开通「财务与基本面」→'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(mockApi.lastOpenedExternalUrl, 'https://spark-data.cn/plans?product=module:financial');
    expect(store.waitingForSubscription, isTrue);

    // 3) 支付尚未生效时点击刷新 -> 弹窗不关闭，友好展示稍候提示
    await tester.tap(find.text('✓ 我已买完，刷新并继续'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(store.activeUpgradePrompt, isNotNull);
    expect(find.textContaining('暂未检测到该模块开通生效'), findsOneWidget);

    // 4) 支付生效后再次点击刷新 -> 后端自动点亮 financial、关闭弹窗并触发原地数据同步续跑
    mockApi.financialSubscribed = true;
    await tester.tap(find.text('✓ 我已买完，刷新并继续'));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(store.activeUpgradePrompt, isNull);
    expect(mockApi.refreshEntitlementsTargets.last, 'financial');
    expect(mockApi.dataHubSyncCalls, greaterThanOrEqualTo(1));

    // 5) 429 频控弹窗展示真实倒计时，归零后可点击「▶ 立即重试原操作」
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

  testWidgets('1280x800 topbar geometric zero-clipping across all 9 pages in Light and Dark themes', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = StudioStore();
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
      for (int nav = 0; nav <= 8; nav++) {
        store.selectNav(nav);
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.takeException(), isNull, reason: 'No overflow on nav=$nav dark=$dark');

        final leftFinder = find.byKey(const Key('studio_topbar_left'));
        final rightFinder = find.byKey(const Key('studio_topbar_right'));
        final ctaFinder = find.byKey(const Key('topbar_primary_cta'));
        expect(leftFinder, findsOneWidget, reason: 'studio_topbar_left on nav=$nav dark=$dark');
        expect(rightFinder, findsOneWidget, reason: 'studio_topbar_right on nav=$nav dark=$dark');
        expect(ctaFinder, findsOneWidget, reason: 'topbar_primary_cta on nav=$nav dark=$dark');

        final leftRect = tester.getRect(leftFinder);
        final rightRect = tester.getRect(rightFinder);
        final ctaRect = tester.getRect(ctaFinder);

        expect(rightRect.right, lessThanOrEqualTo(1280.0), reason: 'Right cluster unclipped on nav=$nav dark=$dark');
        expect(ctaRect.right, lessThanOrEqualTo(1280.0), reason: 'Primary CTA unclipped on nav=$nav dark=$dark');
        expect(leftRect.right, lessThanOrEqualTo(rightRect.left + 1.0), reason: 'Left/right no overlap on nav=$nav dark=$dark');

        // 确认右操作簇未包裹在水平滚动容器内静默裁切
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

    // 1. StudioInfoTip 渲染安静图标与 Tooltip
    expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.byType(Tooltip), findsOneWidget);

    // 2. StudioDisclosure 默认折叠
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);

    // 3. 异步状态由 false -> true 时自动单向展开一次
    rebuildParent(() => autoExpand = true);
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsOneWidget);

    // 4. 用户手动折叠后，即便父组件继续以 autoExpandWhen=true 重建，也尊重用户折叠不强行弹开
    await tester.tap(find.text('高级密钥区'));
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);

    rebuildParent(() => autoExpand = true);
    await tester.pump();
    expect(find.text('DISCLOSURE_INNER_CONTENT'), findsNothing);
  });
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
          'updated_at': '2026-12-11 14:00:00',
        },
      };
    }
    return {'ok': true};
  }
}
