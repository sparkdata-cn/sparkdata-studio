import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparkdata_studio/main.dart';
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
    expect(find.text('开源生态与研究'), findsOneWidget);
    expect(find.text('社区卡牌库'), findsOneWidget);
    expect(find.text('投研部'), findsOneWidget);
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

    // 验证策略资产库：归档/删除 + 王冠筛选 + 社区卡牌库联动入口
    store.selectNav(3);
    await tester.pump();
    expect(find.text('📦 归档'), findsOneWidget);
    expect(find.text('🗑 删除'), findsOneWidget);
    expect(find.text('🗓 盘后结算'), findsOneWidget);
    expect(find.text('🧬 双卡融合'), findsOneWidget);
    expect(find.text('📥 导入 .sdcard'), findsOneWidget);
    expect(find.text('🌐 社区卡牌库 ↗'), findsOneWidget);
    expect(find.text('📤 分享卡'), findsOneWidget);
    await tester.tap(find.text('▶  启动'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('确认启动该策略？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 200));

    // 验证独立侧栏「🌐 社区卡牌库」页面
    store.selectNav(8);
    await tester.pump();
    expect(find.text('开源策略卡牌图鉴'), findsOneWidget);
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
    expect(find.text('📋 载入标准交割单示例'), findsOneWidget);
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
    expect(find.text('投研部成员'), findsOneWidget);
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
    expect(find.text('DSR 防过拟合'), findsOneWidget);
    expect(find.text('策略闯关'), findsWidgets);
    expect(find.text('过闸即停'), findsOneWidget);
    expect(find.text('🔒 终极过关卡'), findsOneWidget);
    expect(find.text('↙ 反向衔接'), findsOneWidget);
    expect(find.text('↺ 恢复默认闸门'), findsOneWidget);
    expect(find.text('🏅 标准考场 · 可冲刺 SSS (6/6)'), findsOneWidget);

    // 验证「大门敞开」+ SSS 公平性封顶 S 级 + 「一键恢复默认闸门」
    final openGateBtn = find.text('🔓 敞开').first;
    await tester.ensureVisible(openGateBtn);
    await tester.tap(openGateBtn);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🔓 大门敞开 · 跳过'), findsOneWidget);
    expect(find.textContaining('降级考场 · 最高 S 级'), findsOneWidget);
    expect(find.textContaining('公平性规则：'), findsOneWidget);

    await tester.ensureVisible(find.text('↺ 恢复默认闸门'));
    await tester.tap(find.text('↺ 恢复默认闸门'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🏅 标准考场 · 可冲刺 SSS (6/6)'), findsOneWidget);
    expect(find.text('🔓 大门敞开 · 跳过'), findsNothing);

    // 验证新增自创闸门在蛇形赛道中 0 溢出且保持加严考场 SSS 资格
    await tester.ensureVisible(find.text('＋ 自创闸门 (6/10)'));
    await tester.tap(find.text('＋ 自创闸门 (6/10)'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('添加闸门'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('🏅 加严考场 · 可冲刺 SSS (7/7)'), findsOneWidget);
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
    expect(find.text('🏅 手搓策略鉴定单 & 3D 抽卡台'), findsOneWidget);
    expect(find.text('⚡ 隔离沙箱鉴定并自动铸卡入库'), findsOneWidget);

    await tester.tap(find.text('🌐 多标的轮动'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('🌐 多标的横截面轮动实测台'), findsOneWidget);
    expect(find.text('全维12篮'), findsOneWidget);
    expect(find.text('⚡ 运行多标的轮动回测并自动铸卡'), findsOneWidget);

    // 验证总览页「交易标的池」放大镜搜索 + 加入标的池按钮展示
    store.selectNav(0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('搜股'), findsOneWidget);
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
    expect(find.text('👑 王冠 SSS'), findsOneWidget);
    expect(find.text('✓ 财务与基本面'), findsOneWidget);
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
        expect(find.textContaining('○ 待验收'), findsWidgets);
        expect(find.text('L1 本机 Webhook 信号推送（0o600 隔离存储）'), findsOneWidget);
      }
    }
  });
}
