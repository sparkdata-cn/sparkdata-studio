import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api.dart';

/// 右下角持久化交互通知条目（不自动消失，需用户阅读后主动点击「好的」或「×」关闭）。
class StudioNotice {
  final int id;
  final String title;
  final String message;
  final String tone; // 'success' | 'warning' | 'error' | 'info'
  final String timeLabel;

  const StudioNotice({
    required this.id,
    required this.title,
    required this.message,
    required this.tone,
    required this.timeLabel,
  });
}

/// 全局状态管理器：对接 Rust `/api/v2/*` 后端，实现 8 大页面状态与双向联动。
class StudioStore extends ChangeNotifier {
  final Api api;
  StudioStore({Api? api}) : api = api ?? Api();

  int activeNav = 0; // 0..6 对应 6+1 功能区；7 对应底部「⚙ 模型与数据源设置」
  bool isDark = false; // 默认浅色：false = SparkData 品牌暖纸浅色；true = 深空暗夜深蓝
  bool pnlIntl = false; // false = 红涨绿跌；true = 绿涨红跌
  bool loading = true;
  bool busy = false;
  bool researchRunning = false;
  String dataHubState = 'idle'; // 'idle' 静默(绿) | 'running' 运行(绿) | 'fault' 故障(红)
  String dataHubError = '';
  List<String> failedHubModules = [];
  bool hubTransferring = false;
  int _nextNoticeId = 1;
  final List<StudioNotice> notices = [];

  /// 兼容读取最近一条未关闭提示正文。
  String? get toast => notices.isEmpty ? null : notices.last.message;

  bool marketConfigured = false;
  String dataDir = './studio_data';
  JsonMap overview = {};
  List<JsonMap> symbolPool = [];
  JsonMap dataHub = {};
  List<JsonMap> strategies = [];
  List<JsonMap> customGates = [];
  List<JsonMap> promptTemplates = [];
  List<JsonMap> failureMemories = [];
  JsonMap webhookConfig = {};
  JsonMap? lastBacktest;
  JsonMap? activeBoundedJob;
  JsonMap? latestBrokerReconcile;
  Timer? _boundedPollTimer;
  bool _boundedPollInFlight = false;
  int _boundedSeenPromoted = 0;
  String? _boundedFinishedNotifiedId;

  bool get isBoundedJobRunning => activeBoundedJob?['status'] == 'running';
  JsonMap risk = {};
  JsonMap execution = {};
  List<JsonMap> researchExperts = [];
  JsonMap currentReport = {};
  String currentResearchSymbol = 'XSHG:600519';
  String researchSyncedAt = '刚刚';
  bool researchInPool = true;
  List<JsonMap> providers = [];
  JsonMap roleRoutes = {};
  List<JsonMap> marketProfiles = [];
  List<JsonMap> communityCards = [];
  JsonMap communityMeta = {};
  String? pendingLabHint;
  String? pendingLabCode;
  String? pendingLabMode;
  String? focusStrategyId;

  /// 风控中心底层硬守卫灯条状态（非核心底线项可点击开关）。
  List<JsonMap> hardGuards = [
    {'id': 'g1', 'name': '零融资硬锁', 'on': true, 'locked': true, 'warn': false, 'tag': '🔒'},
    {'id': 'g2', 'name': '涨跌停/停牌', 'on': true, 'locked': false, 'warn': false, 'tag': '✓'},
    {'id': 'g3', 'name': 'ST/退市排雷', 'on': true, 'locked': false, 'warn': false, 'tag': '✓'},
    {'id': 'g4', 'name': '财报静默锁', 'on': true, 'locked': false, 'warn': true, 'tag': '1只'},
    {'id': 'g5', 'name': '单日损停机', 'on': true, 'locked': false, 'warn': false, 'tag': '✓'},
    {'id': 'g6', 'name': '实盘物理隔离', 'on': true, 'locked': true, 'warn': true, 'tag': '🔒'},
  ];

  /// 顶栏全局动作桥接回调（让各页顶栏按钮直接唤起页面弹窗或动作）。
  VoidCallback? onOpenRiskGearModal;
  VoidCallback? onOpenRiskDiyModal;
  VoidCallback? onOpenExportModal;
  VoidCallback? onTriggerLabForge;
  VoidCallback? onStartBoundedResearch;
  VoidCallback? onSavePromptTemplate;
  VoidCallback? onOpenCommunitySubmitModal;
  VoidCallback? onSaveSettings;

  /// 全站统一动态模型列表（自动合并设置页已配置的全部模型网关与自定义接口）。
  List<String> get availableModelNames {
    final set = <String>{};
    for (final pr in providers) {
      final n = '${pr['name'] ?? ''}'.trim();
      if (n.isNotEmpty) set.add(n);
    }
    if (set.isEmpty) {
      set.addAll(const ['DeepSeek-R1', 'Gemini 2.5 Pro', 'Qwen-Max', 'Ollama 本地']);
    }
    return set.toList();
  }

  void toggleHardGuard(String id) {
    for (final g in hardGuards) {
      if (g['id'] == id) {
        if (g['locked'] == true) {
          showToast('🔒「${g['name']}」为底层安全底线，不可关闭');
          return;
        }
        final next = !(g['on'] == true);
        g['on'] = next;
        notifyListeners();
        unawaited(_persistHardGuards());
        showToast(next ? '✓ 已开启并保存守卫「${g['name']}」' : '已暂停并保存守卫「${g['name']}」');
        return;
      }
    }
  }

  Future<void> _persistHardGuards() async {
    try {
      await api.request('/api/v2/risk/hard-guards', method: 'POST', body: {'hard_guards': hardGuards});
    } catch (_) {}
  }

  static String _inferNoticeTone(String msg) {
    final m = msg.toLowerCase();
    if (msg.contains('失败') ||
        msg.contains('错误') ||
        msg.contains('异常') ||
        msg.contains('拦截') ||
        msg.contains('超时') ||
        msg.contains('未通过') ||
        msg.contains('报错') ||
        m.contains('exception') ||
        m.contains('error') ||
        m.contains('401') ||
        m.contains('403') ||
        m.contains('500')) {
      return 'error';
    }
    if (msg.contains('🔒') ||
        msg.contains('未开通') ||
        msg.contains('停用') ||
        msg.contains('暂停') ||
        msg.contains('尚缺') ||
        msg.contains('至少') ||
        msg.contains('最多') ||
        msg.contains('请先') ||
        msg.contains('提示') ||
        msg.contains('不可关闭') ||
        msg.contains('未配置')) {
      return 'warning';
    }
    if (msg.contains('✓') ||
        msg.contains('🏆') ||
        msg.contains('✦') ||
        msg.contains('✨') ||
        msg.contains('🧬') ||
        msg.contains('🌐') ||
        msg.contains('🛠') ||
        msg.contains('成功') ||
        msg.contains('完成') ||
        msg.contains('通过') ||
        msg.contains('入库') ||
        msg.contains('已开启') ||
        msg.contains('已保存') ||
        msg.contains('已复制')) {
      return 'success';
    }
    return 'info';
  }

  static String _titleForTone(String tone) => switch (tone) {
        'success' => '操作完成',
        'warning' => '状态与权限提示',
        'error' => '异常与拦截提示',
        _ => '系统提示',
      };

  static String _nowHms() {
    final now = DateTime.now();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(now.hour)}:${p2(now.minute)}:${p2(now.second)}';
  }

  /// 展示右下角常驻提示卡片（严禁自动倒计时消失，留存至用户主动点击「好的」或「×」关闭）。
  void showToast(String msg, {String? tone, String? title}) {
    final clean = msg.trim();
    if (clean.isEmpty) return;
    final resolvedTone = tone ?? _inferNoticeTone(clean);
    final resolvedTitle = title ?? _titleForTone(resolvedTone);
    // 若连续触发完全相同的消息，刷新至最新时间避免重复刷屏
    notices.removeWhere((n) => n.message == clean);
    notices.add(
      StudioNotice(
        id: _nextNoticeId++,
        title: resolvedTitle,
        message: clean,
        tone: resolvedTone,
        timeLabel: _nowHms(),
      ),
    );
    // 最多同屏保留最近 3 条未读通知，避免向上堆叠遮挡主工作台中部操作区
    if (notices.length > 3) {
      notices.removeRange(0, notices.length - 3);
    }
    notifyListeners();
  }

  /// 关闭单条右下角提示卡片。
  void dismissNotice(int id) {
    final before = notices.length;
    notices.removeWhere((n) => n.id == id);
    if (notices.length != before) {
      notifyListeners();
    }
  }

  /// 一键清空全部右下角提示卡片。
  void clearNotices() {
    if (notices.isEmpty) return;
    notices.clear();
    notifyListeners();
  }

  void selectNav(int index) {
    activeNav = index;
    notifyListeners();
  }

  /// 跳转至「策略资产库」并精准高亮定位指定策略卡（供社区卡牌库与手搓卡牌联动使用）。
  void jumpToStrategyCard(String id) {
    focusStrategyId = id;
    activeNav = 3;
    notifyListeners();
  }

  /// 携带源码/思路跳转至「AI 策略研究室」指定模式（lego / prompt / handcraft）。
  void jumpToLabWithCode({String? code, String? hint, String? mode}) {
    if (code != null && code.isNotEmpty) pendingLabCode = code;
    if (hint != null && hint.isNotEmpty) pendingLabHint = hint;
    if (mode != null && mode.isNotEmpty) pendingLabMode = mode;
    activeNav = 2;
    notifyListeners();
  }

  /// 更新数据枢纽真实运行态并通知视图刷新（供传输生命周期与单测使用）。
  void setDataHubRuntime(String state, {String error = '', List<String> failed = const []}) {
    dataHubState = state;
    dataHubError = error;
    failedHubModules = List<String>.from(failed);
    notifyListeners();
  }

  /// 更新投研辩论运行态并通知视图刷新（供投研生命周期与单测使用）。
  void setResearchRuntime(bool active) {
    researchRunning = active;
    notifyListeners();
  }

  Future<void> loadBootstrap() async {
    loading = true;
    notifyListeners();
    try {
      final data = await api.request('/api/v2/bootstrap');
      _applyBootstrap(data);
      unawaited(refreshLatestBoundedJob(silent: true));
    } catch (_) {
      _applyOfflineFallback();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _applyBootstrap(JsonMap data) {
    marketConfigured = data['market_configured'] == true;
    dataDir = '${data['data_dir'] ?? './studio_data'}';
    final prefs = data['preferences'] is JsonMap ? data['preferences'] as JsonMap : <String, dynamic>{};
    // 1B 规则：每次开启/刷新页面强制默认以「暖纸浅」主题启动（当前会话内仍可随时切换深空蓝）
    pnlIntl = prefs['pnl_scheme'] == 'intl';
    overview = data['overview'] is JsonMap ? Map<String, dynamic>.from(data['overview']) : {};
    symbolPool = objects(data['symbol_pool']);
    dataHub = data['data_hub'] is JsonMap ? Map<String, dynamic>.from(data['data_hub']) : {};
    if (!hubTransferring) {
      final sync = dataHub['sync'] is JsonMap ? dataHub['sync'] as JsonMap : <String, dynamic>{};
      final rawState = '${sync['state'] ?? sync['status'] ?? 'idle'}';
      dataHubState = rawState == 'fault' ? 'fault' : 'idle';
      dataHubError = '${sync['error_message'] ?? ''}';
      failedHubModules = (sync['failed_modules'] as List?)?.map((e) => '$e').toList() ?? [];
    }
    strategies = objects(data['strategies']);
    final incomingGates = objects(data['default_gates']);
    if (incomingGates.isNotEmpty) {
      customGates = incomingGates;
    }
    if (data['prompt_templates'] is List) {
      promptTemplates = objects(data['prompt_templates']);
    }
    risk = data['risk'] is JsonMap ? Map<String, dynamic>.from(data['risk']) : {};
    final incomingGuards = objects(risk['hard_guards']);
    if (incomingGuards.isNotEmpty) {
      hardGuards = incomingGuards;
    }
    execution = data['execution'] is JsonMap ? Map<String, dynamic>.from(data['execution']) : {};
    if (execution['failure_memories'] is List) {
      failureMemories = objects(execution['failure_memories']);
    }
    final res = data['research'] is JsonMap ? data['research'] as JsonMap : <String, dynamic>{};
    researchExperts = objects(res['experts']);
    currentReport = res['default_report'] is JsonMap ? Map<String, dynamic>.from(res['default_report']) : {};
    researchInPool = symbolPool.any((s) => s['symbol'] == currentResearchSymbol);
    final set = data['settings'] is JsonMap ? data['settings'] as JsonMap : <String, dynamic>{};
    providers = objects(set['providers']);
    roleRoutes = set['role_routes'] is JsonMap ? Map<String, dynamic>.from(set['role_routes']) : {};
    marketProfiles = objects(set['market_profiles']);
    if (set['webhook'] is JsonMap) {
      webhookConfig = Map<String, dynamic>.from(set['webhook'] as JsonMap);
    }
    if (data['community'] is JsonMap) {
      final comm = data['community'] as JsonMap;
      communityMeta = Map<String, dynamic>.from(comm);
      communityCards = objects(comm['items']);
    }
  }

  void _applyOfflineFallback() {
    dataHubState = 'idle';
    dataHubError = '';
    failedHubModules = [];
    dataHub = {
      'catalog_source': 'fallback_public_summary',
      'total_ops': 197,
      'enabled_modules': ['basic'],
      'sync': {
        'last_sync': '待首次同步',
        'state': 'idle',
        'status': 'idle',
        'latency_ms': 0,
        'live_online': true,
        'live_rows': 0,
        'rows_cached': 0,
        'db_size_label': '0 KB',
        'intake_schema_kb': '1.2',
        'failed_modules': <String>[],
        'error_code': '',
        'error_message': '',
        'mode': 'public_preview',
      },
      'modules': [
        {'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'free_included': true, 'tier_label': '免费版含', 'price_hint': '免费版含 · 公开示例免 Key', 'unlocked': true, 'enabled': true, 'desc': '显式前/后/不复权日线、证券基础资料、停复牌与交易日历'},
        {'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '+¥15/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '资产负债/利润/现金流三表与公告披露日 PIT 无前视对齐'},
        {'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '+¥15/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '宽基指数历史成分权重、申万 SW2021 行业与概念板块'},
        {'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '+¥15/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码'},
        {'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '+¥15/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': 'PE-TTM / PB / PS / 股息率历史分位与波动率风格因子'},
        {'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '+¥15/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '公募基金与场内 ETF 净值、份额、折溢价及重仓明细'},
        {'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '+¥29/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '卖方一致预期、盈利预测与机构调研纪要'},
        {'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '+¥39/月 · 填 Key 解锁', 'unlocked': false, 'enabled': false, 'desc': '分钟级价格快照与日内成交量额，支持日内风控监控'},
      ],
      'channels': [
        {'id': 'c_basic', 'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'rate': '27 接口', 'status': 'idle', 'unlocked': true, 'enabled': true, 'free_included': true, 'sub': '免费版已接通 · 待命'},
        {'id': 'c_financial', 'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'rate': '41 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥15/月 · 填 Key 解锁'},
        {'id': 'c_index_sector', 'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'rate': '35 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥15/月 · 填 Key 解锁'},
        {'id': 'c_capital', 'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'rate': '14 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥15/月 · 填 Key 解锁'},
        {'id': 'c_valuation', 'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'rate': '12 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥15/月 · 填 Key 解锁'},
        {'id': 'c_fund', 'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'rate': '50 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥15/月 · 填 Key 解锁'},
        {'id': 'c_research', 'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'rate': '10 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥29/月 · 填 Key 解锁'},
        {'id': 'c_intraday', 'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'rate': '8 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · +¥39/月 · 填 Key 解锁'},
      ],
    };
    symbolPool = [
      {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'category': '宽基主仓', 'source': 'manual', 'price': '3.982', 'chg': '-0.35%', 'is_neg': true},
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '核心个股', 'source': 'research', 'price': '1542.00', 'chg': '+1.42%', 'is_neg': false},
      {'symbol': 'XSHE:300750', 'name': '宁德时代', 'category': '核心个股', 'source': 'research', 'price': '258.40', 'chg': '+2.15%', 'is_neg': false},
    ];
    researchExperts = [
      {'id': 'e_tech', 'name': '量价与技术分析师', 'role_desc': '均线动量 · 波动率与支撑压力', 'model': 'DeepSeek-R1', 'enabled': true, 'required_module': 'basic', 'module_name': '基础行情', 'module_unlocked': true, 'module_enabled': true, 'awake': true},
      {'id': 'e_fin', 'name': '财报 PIT 排雷专家', 'role_desc': '三表质量 · 公告日无前视排雷', 'model': 'DeepSeek-R1', 'enabled': true, 'required_module': 'financial', 'module_name': '财务与基本面', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_val', 'name': '估值分位分析师', 'role_desc': 'PE/PB 历史温度 · 风格因子', 'model': 'Gemini 2.5 Pro', 'enabled': true, 'required_module': 'valuation', 'module_name': '估值与因子', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_cap', 'name': '资金与筹码追踪官', 'role_desc': '主力资金流 · 融资融券与量价', 'model': 'Qwen-Max', 'enabled': true, 'required_module': 'capital', 'module_name': '资金与交易', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_res', 'name': '机构预期辩论官', 'role_desc': '一致预期修正 · 多空异构交锋', 'model': 'Gemini 2.5 Pro', 'enabled': true, 'required_module': 'research', 'module_name': '一致预期与评级', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
    ];
    customGates = [
      {'id': 'g_ast', 'name': 'AST 安全沙箱', 'metric': 'ast', 'op': 'pass', 'threshold': 0.0, 'enabled': true, 'locked': true},
      {'id': 'g_sharpe', 'name': '样本外 OOS 夏普', 'metric': 'oos_sharpe', 'op': '>=', 'threshold': 1.1, 'enabled': true, 'locked': false},
      {'id': 'g_dd', 'name': '最大回撤红线', 'metric': 'max_dd', 'op': '<=', 'threshold': 12.0, 'enabled': true, 'locked': false},
      {'id': 'g_slip', 'name': '偏严滑点压测收益', 'metric': 'slippage_cagr', 'op': '>=', 'threshold': 8.0, 'enabled': true, 'locked': false},
      {'id': 'g_corr', 'name': '库内低相关性', 'metric': 'corr', 'op': '<=', 'threshold': 0.45, 'enabled': true, 'locked': false},
      {'id': 'g_dsr', 'name': 'DSR 防过拟合', 'metric': 'dsr_prob', 'op': '>=', 'threshold': 0.55, 'enabled': true, 'locked': false},
    ];
  }

  Future<void> setTheme(bool dark) async {
    isDark = dark;
    notifyListeners();
    try {
      await api.request('/api/v2/settings/preferences', method: 'POST', body: {
        'theme': isDark ? 'dark' : 'light',
        'pnl_scheme': pnlIntl ? 'intl' : 'cn',
      });
    } catch (_) {}
  }

  Future<void> setPnlScheme(bool intl) async {
    pnlIntl = intl;
    notifyListeners();
    try {
      await api.request('/api/v2/settings/preferences', method: 'POST', body: {
        'theme': isDark ? 'dark' : 'light',
        'pnl_scheme': pnlIntl ? 'intl' : 'cn',
      });
    } catch (_) {}
  }

  static const List<JsonMap> _offlineSymbolDirectory = [
    {'symbol': 'XSHG:510300', 'code': '510300', 'name': '沪深300ETF', 'category': 'ETF主仓'},
    {'symbol': 'XSHG:510500', 'code': '510500', 'name': '中证500ETF', 'category': 'ETF主仓'},
    {'symbol': 'XSHG:510880', 'code': '510880', 'name': '红利ETF', 'category': '红利防守'},
    {'symbol': 'XSHG:518880', 'code': '518880', 'name': '黄金ETF', 'category': '避险港'},
    {'symbol': 'XSHE:159915', 'code': '159915', 'name': '创业板ETF', 'category': 'ETF主仓'},
    {'symbol': 'XSHG:600519', 'code': '600519', 'name': '贵州茅台', 'category': '核心个股'},
    {'symbol': 'XSHE:300750', 'code': '300750', 'name': '宁德时代', 'category': '核心个股'},
    {'symbol': 'XSHG:600036', 'code': '600036', 'name': '招商银行', 'category': '金融蓝筹'},
    {'symbol': 'XSHG:600900', 'code': '600900', 'name': '长江电力', 'category': '红利个股'},
    {'symbol': 'XSHE:002594', 'code': '002594', 'name': '比亚迪', 'category': '核心个股'},
  ];

  /// 交易标的池放大镜搜索：支持按 6 位代码、中文名称或拼音首字母搜索，并标注是否已在标的池。
  Future<List<JsonMap>> searchSymbols(String query) async {
    final q = query.trim();
    try {
      final res = await api.request('/api/v2/symbol-pool/search?q=${Uri.encodeQueryComponent(q)}');
      final list = objects(res['items']);
      if (list.isNotEmpty || q.isEmpty) return list;
    } catch (_) {
      // 离线/单测兜底本地目录匹配
    }
    final qLow = q.toLowerCase();
    return _offlineSymbolDirectory
        .where((item) {
          if (q.isEmpty) return true;
          final code = '${item['code'] ?? ''}'.toLowerCase();
          final name = '${item['name'] ?? ''}'.toLowerCase();
          final sym = '${item['symbol'] ?? ''}'.toLowerCase();
          return code.contains(qLow) || name.contains(qLow) || sym.contains(qLow);
        })
        .map((item) => {
              ...item,
              'in_pool': symbolPool.any((p) => p['symbol'] == item['symbol']),
            })
        .toList();
  }

  /// 官方 6 道基准闸门标准副本（供一键恢复默认与 SSS 公平性核验使用）。
  static List<JsonMap> defaultBaselineGates() => [
        {'id': 'g_ast', 'name': 'AST 安全沙箱', 'metric': 'ast', 'op': 'pass', 'threshold': 0.0, 'enabled': true, 'locked': true},
        {'id': 'g_sharpe', 'name': '样本外 OOS 夏普', 'metric': 'oos_sharpe', 'op': '>=', 'threshold': 1.1, 'enabled': true, 'locked': false},
        {'id': 'g_dd', 'name': '最大回撤红线', 'metric': 'max_dd', 'op': '<=', 'threshold': 12.0, 'enabled': true, 'locked': false},
        {'id': 'g_slip', 'name': '偏严滑点压测收益', 'metric': 'slippage_cagr', 'op': '>=', 'threshold': 8.0, 'enabled': true, 'locked': false},
        {'id': 'g_corr', 'name': '库内低相关性', 'metric': 'corr', 'op': '<=', 'threshold': 0.45, 'enabled': true, 'locked': false},
        {'id': 'g_dsr', 'name': 'DSR 防过拟合', 'metric': 'dsr_prob', 'op': '>=', 'threshold': 0.55, 'enabled': true, 'locked': false},
      ];

  /// 确保 customGates 已初始化，避免空表导致边界判断失效。
  List<JsonMap> ensureGatesInitialized() {
    if (customGates.isEmpty) {
      customGates = defaultBaselineGates();
    }
    return customGates;
  }

  /// 实时判定当前闸门配置是否具备冲刺 SSS 级卡牌的公平性资格（与 Rust 后端完全一致）。
  ({bool sssEligible, String reason, bool isModifiedFromDefault}) evaluateGatesFairness() {
    final gates = customGates.isEmpty ? defaultBaselineGates() : customGates;
    final baseline = defaultBaselineGates();
    bool modified = gates.length != baseline.length;

    for (final base in baseline) {
      final baseMetric = '${base['metric']}';
      final matched = gates.where((g) {
        final m = '${g['metric'] ?? ''}';
        return m == baseMetric || (baseMetric == 'slippage_cagr' && m == 'cagr');
      }).firstOrNull;
      if (matched == null) {
        return (
          sssEligible: false,
          reason: '已拆除官方基准闸门「${base['name']}」，最高仅可评定 S 级（恢复默认可重开 SSS）',
          isModifiedFromDefault: true,
        );
      }
      final isLocked = base['locked'] == true;
      final isEnabled = matched['enabled'] != false;
      if (!isLocked && !isEnabled) {
        return (
          sssEligible: false,
          reason: '已将官方基准闸门「${base['name']}」设为大门敞开，最高仅可评定 S 级（恢复默认可重开 SSS）',
          isModifiedFromDefault: true,
        );
      }
      final baseTh = (base['threshold'] as num).toDouble();
      final curTh = (matched['threshold'] as num? ?? baseTh).toDouble();
      if ((curTh - baseTh).abs() > 1e-6) modified = true;
      final op = '${base['op']}';
      if (op == '>=' && curTh + 1e-6 < baseTh) {
        return (
          sssEligible: false,
          reason: '放宽了官方基准闸门「${base['name']}」阈值，最高仅可评定 S 级（恢复默认可重开 SSS）',
          isModifiedFromDefault: true,
        );
      }
      if (op == '<=' && curTh - 1e-6 > baseTh) {
        return (
          sssEligible: false,
          reason: '放宽了官方基准闸门「${base['name']}」阈值，最高仅可评定 S 级（恢复默认可重开 SSS）',
          isModifiedFromDefault: true,
        );
      }
    }
    if (gates.any((g) => g['enabled'] == false)) modified = true;
    return (sssEligible: true, reason: '', isModifiedFromDefault: modified);
  }

  Future<void> persistCustomGates() async {
    try {
      final res = await api.request('/api/v2/lab/gates', method: 'POST', body: {'gates': ensureGatesInitialized()});
      final saved = objects(res['gates']);
      if (saved.isNotEmpty) {
        customGates = saved;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// 新增一道自创考场闸门并持久化至本机 SQLite。
  void addCustomGate(JsonMap gate) {
    final cur = ensureGatesInitialized();
    if (cur.length >= 10) {
      showToast('考场已达 10 道闸门上限');
      return;
    }
    cur.add(gate);
    notifyListeners();
    unawaited(persistCustomGates());
    showToast('✓ 已添加并保存自创闸门「${gate['name']}」（当前 ${cur.length}/10 道 · 蛇形赛道已自动衔接）');
  }

  /// 切换指定闸门的「大门敞开（跳过）」与「闭合验真」状态（同步持久化至 SQLite）。
  void toggleGateOpen(String gateId) {
    final gates = ensureGatesInitialized();
    final idx = gates.indexWhere((g) => '${g['id']}' == gateId);
    if (idx < 0) return;
    final g = gates[idx];
    if (g['locked'] == true || g['metric'] == 'ast') {
      showToast('🔒「AST 安全沙箱」为底层安全底线，不可设为大门敞开');
      return;
    }
    final currentlyClosed = g['enabled'] != false;
    if (currentlyClosed) {
      final closedCnt = gates.where((x) => x['enabled'] != false || x['locked'] == true).length;
      if (closedCnt <= 2) {
        showToast('至少须保持 2 道闭合闸门（含 AST 安全沙箱），无法继续敞开更多闸门');
        return;
      }
      g['enabled'] = false;
      notifyListeners();
      unawaited(persistCustomGates());
      final fair = evaluateGatesFairness();
      showToast(
        fair.sssEligible
            ? '🔓 已将自创闸门「${g['name']}」设为大门敞开并落盘（闯关时自动跳过）'
            : '🔓 已将「${g['name']}」设为大门敞开并落盘 · 公平性规则生效：当前考场最高仅可评定 S 级',
      );
    } else {
      g['enabled'] = true;
      notifyListeners();
      unawaited(persistCustomGates());
      showToast('✓ 已重新闭合闸门「${g['name']}」并落盘，恢复参与策略闯关校验');
    }
  }

  /// 拆除指定非锁定闸门（受总闸门数 >= 3 且闭合数 >= 2 硬约束保护，并落盘 SQLite）。
  void removeGate(String gateId) {
    final gates = ensureGatesInitialized();
    final idx = gates.indexWhere((g) => '${g['id']}' == gateId);
    if (idx < 0) return;
    final g = gates[idx];
    if (g['locked'] == true || g['metric'] == 'ast') {
      showToast('🔒「AST 安全沙箱」为安全底线，不可拆除');
      return;
    }
    if (gates.length <= 3) {
      showToast('考场至少须保留 3 道闸门（含 AST 安全沙箱），无法继续拆除；如需临时跳过可点击「大门敞开」');
      return;
    }
    final willRemainClosed = gates
        .where((x) => '${x['id']}' != gateId && (x['enabled'] != false || x['locked'] == true))
        .length;
    if (willRemainClosed < 2) {
      showToast('拆除后剩余闭合闸门将少于 2 道，请先闭合其他敞开闸门后再拆除');
      return;
    }
    final removedName = '${g['name']}';
    gates.removeAt(idx);
    notifyListeners();
    unawaited(persistCustomGates());
    final fair = evaluateGatesFairness();
    showToast(
      fair.sssEligible
          ? '已拆除自创闸门「$removedName」并同步保存'
          : '已拆除官方闸门「$removedName」· 公平性封顶最高 S 级（随时可一键恢复默认闸门）',
    );
  }

  /// 一键恢复全部 6 道官方标准闭合闸门（同步落盘 SQLite 并重开 SSS 级冲刺资格）。
  void resetDefaultGates() {
    customGates = defaultBaselineGates();
    notifyListeners();
    unawaited(api.request('/api/v2/lab/gates/reset', method: 'POST').catchError((_) => <String, dynamic>{}));
    showToast('✓ 已一键恢复并保存 6 道官方标准闸门（全闭合 · 重新解锁 SSS 级冲刺资格）');
  }

  /// 持久化用户自创/修改的 Prompt DNA 基因模板列表至 SQLite。
  Future<bool> savePromptTemplates(List<JsonMap> templates, {String? toastMsg}) async {
    promptTemplates = List<JsonMap>.from(templates);
    notifyListeners();
    try {
      final res = await api.request('/api/v2/lab/prompt-templates', method: 'POST', body: {'templates': templates});
      promptTemplates = objects(res['prompt_templates']);
      notifyListeners();
      if (toastMsg != null && toastMsg.isNotEmpty) {
        showToast(toastMsg);
      }
      return true;
    } catch (e) {
      if (toastMsg != null && toastMsg.isNotEmpty) {
        showToast(toastMsg);
      }
      return false;
    }
  }

  Future<void> addSymbol(String symbol, String name, {String category = '自选标的', String source = 'manual'}) async {
    try {
      final res = await api.request('/api/v2/symbol-pool', method: 'POST', body: {
        'symbol': symbol,
        'name': name,
        'category': category,
        'source': source,
      });
      symbolPool = objects(res['items']);
      researchInPool = symbolPool.any((s) => s['symbol'] == currentResearchSymbol);
      showToast('已将 $name（$symbol）加入全局交易标的池');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> removeSymbol(String symbol) async {
    try {
      final res = await api.request('/api/v2/symbol-pool/${Uri.encodeComponent(symbol)}', method: 'DELETE');
      symbolPool = objects(res['items']);
      researchInPool = symbolPool.any((s) => s['symbol'] == currentResearchSymbol);
      showToast('已从标的池移除 $symbol');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> syncDataHub() async {
    final sw = Stopwatch()..start();
    busy = true;
    hubTransferring = true;
    dataHubState = 'running';
    dataHubError = '';
    failedHubModules = [];
    notifyListeners();
    try {
      final res = await api.request('/api/v2/data-hub/sync', method: 'POST');
      // 保留至少 1.2s 真实流动视觉反馈，避免极快响应一闪而过
      final remain = 1200 - sw.elapsedMilliseconds;
      if (remain > 0) {
        await Future<void>.delayed(Duration(milliseconds: remain));
      }
      if (res['modules'] is List) {
        dataHub = Map<String, dynamic>.from(res);
      } else {
        dataHub['sync'] = res;
      }
      final syncObj = dataHub['sync'] is JsonMap ? dataHub['sync'] as JsonMap : res;
      final isFault = syncObj['state'] == 'fault' ||
          syncObj['status'] == 'fault' ||
          syncObj['live_online'] == false;
      if (isFault) {
        dataHubState = 'fault';
        dataHubError = '${syncObj['error_message'] ?? 'SparkData 数据传输异常，已切换本地快照保护'}';
        failedHubModules = (syncObj['failed_modules'] as List?)?.map((e) => '$e').toList() ?? [];
        showToast('✕ 数据传输故障：$dataHubError');
      } else {
        dataHubState = 'idle';
        dataHubError = '';
        failedHubModules = [];
        unawaited(_refreshBootstrapSoft());
        showToast('✓ 传输完成并转入静默待命（${syncObj['latency_ms'] ?? res['latency_ms']}ms · 采集 ${syncObj['live_rows'] ?? res['live_rows']} 条样本）');
      }
    } catch (e) {
      dataHubState = 'fault';
      dataHubError = '无法连接本地引擎或 SparkData 数据源：$e';
      failedHubModules = objects(dataHub['channels']).map((c) => '${c['code'] ?? 'basic'}').toList();
      showToast('✕ 数据传输故障：$e');
    } finally {
      busy = false;
      hubTransferring = false;
      notifyListeners();
    }
  }

  /// 底部 SparkData 全维能力矩阵专属控制动作：增删左侧已采集模块，点亮后触发真实同步。
  Future<void> toggleDataHubModule(String code, bool enable) async {
    try {
      final res = await api.request('/api/v2/data-hub/modules/toggle', method: 'POST', body: {
        'code': code,
        'enabled': enable,
      });
      dataHub = Map<String, dynamic>.from(res);
      await _refreshBootstrapSoft();
      notifyListeners();
      if (enable) {
        await syncDataHub();
      } else {
        showToast('已从左侧采集光缆停用该模块（投研部专家唤醒状态已同步）');
      }
    } catch (e) {
      showToast('$e');
    }
  }

  Future<JsonMap?> evolveLabStrategy({
    required int round,
    required int maxRounds,
    required String symbol,
    required String promptDna,
    required String userInstruction,
    required String currentCode,
    required String strategyKind,
    required List<String> dataModules,
    required String orchMode,
    required String writerModel,
    required String reviewerModel,
    String optimizerModel = '',
    JsonMap? prevOutcome,
  }) async {
    try {
      final res = await api.request('/api/v2/lab/evolve', method: 'POST', body: {
        'round': round,
        'max_rounds': maxRounds,
        'symbol': symbol,
        'prompt_dna': promptDna,
        'user_instruction': userInstruction,
        'current_code': currentCode,
        'strategy_kind': strategyKind,
        'data_modules': dataModules,
        'orch_mode': orchMode,
        'writer_model': writerModel,
        'reviewer_model': reviewerModel,
        if (optimizerModel.isNotEmpty) 'optimizer_model': optimizerModel,
        if (prevOutcome != null) 'prev_outcome': prevOutcome,
      });
      return res;
    } catch (e) {
      showToast('研发步进失败：$e');
      return null;
    }
  }

  Future<JsonMap?> runBacktest({
    required String symbol,
    required String strategyKind,
    required String code,
    required int lookback,
    required double stopLoss,
    required double slippageBps,
    int trialCount = 1,
    List<String> dataModules = const ['basic'],
    String timeframe = 'daily',
    String stressPreset = 'full',
    String startDate = '',
    String endDate = '',
    bool silentToast = false,
  }) async {
    busy = true;
    notifyListeners();
    try {
      final res = await api.request('/api/v2/lab/backtest', method: 'POST', body: {
        'symbol': symbol,
        'strategy_kind': strategyKind,
        'code': code,
        'lookback': lookback,
        'stop_loss': stopLoss,
        'slippage_bps': slippageBps,
        'gates': ensureGatesInitialized(),
        'trial_count': trialCount,
        'data_modules': dataModules,
        'timeframe': timeframe,
        'stress_preset': stressPreset,
        'start_date': startDate,
        'end_date': endDate,
      });
      lastBacktest = res;
      if (!silentToast) {
        final passed = res['all_gates_passed'] == true;
        showToast(passed
            ? '✓ 全闸通过！评级 ${res['suggested_tier']}（年化 ${res['cagr_pct']}% · 回撤 ${res['max_drawdown_pct']}%）'
            : '回测完成：建议检查未通过闸门或 AST 审计提示');
      }
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<String?> forgeCard({
    required String name,
    required String promptDna,
    required String models,
    required String code,
    String dataDeps = 'SparkData (基础行情)',
    String marketScope = '中国市场 · 有界研发过闸晋级',
    bool silentToast = false,
  }) async {
    final bt = lastBacktest;
    if (bt == null) {
      showToast('请先运行一次本地回测并过闸再铸卡');
      return null;
    }
    try {
      final gatesRes = objects(bt['gate_results']);
      final closedRes = gatesRes.where((g) => g['skipped'] != true).toList();
      final skippedCnt = gatesRes.length - closedRes.length;
      final passCnt = closedRes.where((g) => g['passed'] == true).length;
      final gatesLabel = skippedCnt > 0
          ? '$passCnt/${closedRes.length} 过闸（$skippedCnt 敞开）'
          : '$passCnt/${closedRes.length} 全过闸';
      final res = await api.request('/api/v2/lab/forge', method: 'POST', body: {
        'name': name,
        'prompt_dna': promptDna,
        'models': models,
        'code': code,
        'data_deps': dataDeps,
        'market_scope': marketScope,
        'tier': bt['suggested_tier'] ?? 'S',
        'cagr': bt['cagr_pct'] ?? 12.0,
        'oos_sharpe': bt['oos_sharpe'] ?? 1.2,
        'max_dd': bt['max_drawdown_pct'] ?? -8.5,
        'corr': bt['corr_estimate'] ?? 0.25,
        'gates_label': gatesLabel,
        'params': bt['param_count'] ?? 3,
        'custom_gates': customGates,
        if (bt['annual_returns'] is List) 'annual_returns': bt['annual_returns'],
        if (bt['curve'] is List)
          'spark_points': objects(bt['curve']).map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList(),
      });
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      if (!silentToast) {
        showToast('✦ 过闸成功！「$name」已直接入库策略资产库');
      }
      notifyListeners();
      return '${res['id'] ?? ''}';
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  Future<void> toggleStrategy(String id) async {
    try {
      final res = await api.request('/api/v2/strategies/$id/toggle', method: 'POST');
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('策略运行状态已更新并同步至风控仲裁核');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<bool> archiveStrategy(String id) async {
    try {
      final res = await api.request('/api/v2/strategies/$id/archive', method: 'POST');
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('📦 策略已归档（不可再启动，保留历史基因与代码供查阅）');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<bool> deleteStrategy(String id) async {
    try {
      final res = await api.request('/api/v2/strategies/$id', method: 'DELETE');
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('🗑 策略卡已从本机策略资产库永久删除');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<void> updateStrategyQuota(String id, int quota) async {
    try {
      final res = await api.request('/api/v2/strategies/$id/quota', method: 'POST', body: {'quota': quota});
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('策略目标配额已更新为 $quota%');
    } catch (e) {
      showToast('$e');
    }
  }

  /// 运行同标的 A/B 真实原料消融对比（不污染 lastBacktest，不改源码编辑框）。
  Future<JsonMap?> runLabAblation({
    required String symbol,
    required String code,
    required String strategyKind,
    required int lookback,
    required double stopLoss,
    required String compareModule,
  }) async {
    try {
      final res = await api.request('/api/v2/lab/ablation', method: 'POST', body: {
        'symbol': symbol,
        'code': code,
        'strategy_kind': strategyKind,
        'lookback': lookback,
        'stop_loss': stopLoss,
        'compare_module': compareModule,
      });
      return res;
    } catch (e) {
      showToast('原料消融对比失败：$e');
      return null;
    }
  }

  /// 真实影子盘 30 日验收累计天数（取运行中策略卡真实盘后孵化最大值，0..30，绝不伪造固定天数）。
  int get shadowAcceptanceDays {
    final fromExec = (execution['shadow_acceptance_days'] as num?)?.toInt();
    if (fromExec != null) return fromExec.clamp(0, 30);
    final fromRisk = (risk['shadow_acceptance_days'] as num?)?.toInt();
    if (fromRisk != null) return fromRisk.clamp(0, 30);
    int best = 0;
    for (final c in strategies) {
      if (c['status'] == 'ACTIVE') {
        final d = (c['incubation_days'] as num?)?.toInt() ?? 0;
        if (d > best) best = d;
      }
    }
    return best.clamp(0, 30);
  }

  /// 15:15 盘后自动孵化调度器状态快照。
  JsonMap get autoScheduler {
    if (execution['auto_scheduler'] is JsonMap) {
      return execution['auto_scheduler'] as JsonMap;
    }
    if (overview['auto_scheduler'] is JsonMap) {
      return overview['auto_scheduler'] as JsonMap;
    }
    return const {
      'enabled': true,
      'window': '工作日 15:15–15:45 (UTC+8)',
      'last_settled_date': '',
      'last_message': '已就绪 · 下个交易日 15:15 收盘后自动幂等推进活跃策略孵化',
      'webhook_sent': false,
    };
  }

  bool get autoSchedulerEnabled => autoScheduler['enabled'] != false;

  /// 推进单张运行中策略卡的真实盘后孵化结算。
  Future<JsonMap?> incubateStrategy(String id) async {
    try {
      final res = await api.request('/api/v2/strategies/$id/incubate', method: 'POST');
      if (res['strategies'] is List) {
        strategies = objects(res['strategies']);
      }
      await _refreshBootstrapSoft();
      notifyListeners();
      showToast('${res['message'] ?? '盘后真实孵化结算完成'}');
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  /// 一键结算全库运行中策略卡的盘后真实孵化。
  Future<JsonMap?> incubateAllStrategies() async {
    try {
      final res = await api.request('/api/v2/strategies/incubate-all', method: 'POST');
      if (res['strategies'] is List) {
        strategies = objects(res['strategies']);
      }
      await _refreshBootstrapSoft();
      notifyListeners();
      showToast('${res['message'] ?? '全库盘后结算完成'}');
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  /// 开关 15:15 盘后自动孵化调度器。
  Future<void> toggleAutoScheduler(bool enabled) async {
    try {
      final res = await api.request(
        '/api/v2/execution/scheduler/toggle',
        method: 'POST',
        body: {'enabled': enabled},
      );
      if (res['auto_scheduler'] is JsonMap) {
        execution['auto_scheduler'] = Map<String, dynamic>.from(res['auto_scheduler'] as JsonMap);
        overview['auto_scheduler'] = Map<String, dynamic>.from(res['auto_scheduler'] as JsonMap);
      }
      notifyListeners();
      showToast(enabled ? '✓ 已开启工作日 15:15 自动盘后孵化调度' : '已暂停 15:15 自动调度（可随时手动触发盘后结算）');
    } catch (e) {
      showToast('切换自动调度状态失败：$e');
    }
  }

  /// 运行多标的 ETF/股票横截面轮动回测（支持 AST+未来函数双检与自动铸卡）。
  Future<JsonMap> runPortfolioBacktestStrict({
    required List<String> symbols,
    required String code,
    required int lookback,
    required int topK,
    required int rebalanceDays,
    double slippageBps = 5.0,
    String cardName = '',
    bool commit = false,
  }) async {
    final res = await api.request('/api/v2/lab/portfolio-backtest', method: 'POST', body: {
      'symbols': symbols,
      'code': code,
      'lookback': lookback,
      'top_k': topK,
      'rebalance_days': rebalanceDays,
      'slippage_bps': slippageBps,
      'card_name': cardName,
      'commit': commit,
    });
    if (commit && res['strategies'] is List) {
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('🌐 多标的轮动新卡「${res['evaluated_name'] ?? cardName}」已通过沙箱并入库策略资产库');
    }
    notifyListeners();
    return res;
  }

  /// 获取零凭据/零路径脱敏后的 `.sdcard.json` 导出包。
  Future<JsonMap?> exportStrategyCard(String id) async {
    try {
      return await api.request('/api/v2/strategies/$id/export-card');
    } catch (e) {
      showToast('导出策略卡失败：$e');
      return null;
    }
  }

  /// 安全导入 `.sdcard.json`（强制 AST 安全审查 + 缺失原料检测，支持弹窗内直接接收错误详情）。
  Future<JsonMap> importStrategyCardStrict(JsonMap payload) async {
    final res = await api.request('/api/v2/strategies/import', method: 'POST', body: {'payload': payload});
    if (res['strategies'] is List) {
      strategies = objects(res['strategies']);
    }
    await _refreshBootstrapSoft();
    notifyListeners();
    return res;
  }

  Future<JsonMap?> importStrategyCard(JsonMap payload) async {
    try {
      final res = await importStrategyCardStrict(payload);
      showToast('✓ 已通过 AST 安全沙箱审查并导入策略卡（待启用）');
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  /// 双卡基因融合实测与入库（严格抛出错误，便于融合实验室直接展示红色失败告警卡）。
  Future<JsonMap> fuseStrategiesStrict({
    required String parentAId,
    required String parentBId,
    required double weightA,
    required String name,
    required String mode,
    required String symbol,
    bool commit = false,
    String codeOverride = '',
  }) async {
    final res = await api.request('/api/v2/strategies/fuse', method: 'POST', body: {
      'parent_a_id': parentAId,
      'parent_b_id': parentBId,
      'weight_a': weightA,
      'name': name,
      'mode': mode,
      'symbol': symbol,
      'commit': commit,
      if (codeOverride.isNotEmpty) 'code_override': codeOverride,
    });
    if (commit && res['strategies'] is List) {
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      notifyListeners();
      showToast('🧬 融合新卡「${res['fused_name'] ?? name}」已通过沙箱并自动入库策略资产库');
    }
    return res;
  }

  /// 隔离 Python 沙箱鉴定手搓策略脚本，客观定级并自动铸造「🛠 手搓原创」策略卡。
  Future<JsonMap> evaluateHandcraftStrict({
    required String name,
    required String symbol,
    required String code,
    required int lookback,
    required double stopLoss,
    double slippageBps = 5.0,
    List<String> dataModules = const ['basic'],
    bool commit = true,
  }) async {
    final res = await api.request('/api/v2/lab/handcraft/evaluate', method: 'POST', body: {
      'name': name,
      'symbol': symbol,
      'code': code,
      'lookback': lookback,
      'stop_loss': stopLoss,
      'slippage_bps': slippageBps,
      'data_modules': dataModules,
      'commit': commit,
    });
    if (res['outcome'] is JsonMap) {
      lastBacktest = Map<String, dynamic>.from(res['outcome'] as JsonMap);
    }
    if (commit && res['strategies'] is List) {
      strategies = objects(res['strategies']);
      await _refreshBootstrapSoft();
      showToast('🛠 手搓新卡「${res['evaluated_name'] ?? name}」已通过沙箱鉴定并自动铸卡入库');
    }
    notifyListeners();
    return res;
  }

  /// 调用用户自有模型将外部脚本（Backtrader/聚宽/QMT 等）转译为标准因果策略契约。
  Future<JsonMap> adaptHandcraftCodeStrict({
    required String rawCode,
    String targetModel = '',
  }) async {
    return await api.request('/api/v2/lab/handcraft/adapt', method: 'POST', body: {
      'raw_code': rawCode,
      if (targetModel.isNotEmpty) 'target_model': targetModel,
    });
  }

  /// 加载开源社区卡牌库快照（实时对账私藏库与数据枢纽模块）。
  Future<void> loadCommunityCards() async {
    try {
      final res = await api.request('/api/v2/community/cards');
      communityMeta = Map<String, dynamic>.from(res);
      communityCards = objects(res['items']);
      notifyListeners();
    } catch (e) {
      showToast('刷新社区卡牌库失败：$e');
    }
  }

  /// 只读拉取官方白名单 GitHub 开源索引（离线自动回退内置 10 张精选）。
  Future<void> syncCommunityCards() async {
    busy = true;
    notifyListeners();
    try {
      final res = await api.request('/api/v2/community/sync', method: 'POST');
      if (res['community'] is JsonMap) {
        final comm = res['community'] as JsonMap;
        communityMeta = Map<String, dynamic>.from(comm);
        communityCards = objects(comm['items']);
      }
      showToast('${res['message'] ?? '社区开源索引已刷新'}');
    } catch (e) {
      showToast('同步开源索引失败：$e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// 一键将社区开源卡牌安全导入本机私藏库（强制重跑 AST 安审与 READY/0% 配额）。
  Future<JsonMap?> importCommunityCard(String communityId) async {
    try {
      final res = await api.request(
        '/api/v2/community/cards/${Uri.encodeComponent(communityId)}/import',
        method: 'POST',
      );
      if (res['strategies'] is List) {
        strategies = objects(res['strategies']);
      }
      if (res['community'] is JsonMap) {
        final comm = res['community'] as JsonMap;
        communityMeta = Map<String, dynamic>.from(comm);
        communityCards = objects(comm['items']);
      }
      await _refreshBootstrapSoft();
      notifyListeners();
      final missing = objects(res['missing_modules']);
      if (res['already_existed'] == true) {
        showToast('✓ 该社区配方卡已在您的私藏策略资产库中');
      } else if (missing.isEmpty) {
        showToast('✓ AST 安审通过！已导入私藏库（待启动 · 0% 配额）');
      } else {
        showToast('✓ 已导入私藏库（待启动）· 提示：尚缺 ${missing.length} 项 SparkData 原料卡');
      }
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  /// 双卡基因融合实测与入库（commit=false 仅沙箱实测对比，commit=true 铸入资产库）。
  Future<JsonMap?> fuseStrategies({
    required String parentAId,
    required String parentBId,
    required double weightA,
    required String name,
    required String mode,
    required String symbol,
    bool commit = false,
    String codeOverride = '',
  }) async {
    try {
      return await fuseStrategiesStrict(
        parentAId: parentAId,
        parentBId: parentBId,
        weightA: weightA,
        name: name,
        mode: mode,
        symbol: symbol,
        commit: commit,
        codeOverride: codeOverride,
      );
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  Future<void> selectRiskGear(String gearId) async {
    try {
      final res = await api.request('/api/v2/risk/gear', method: 'POST', body: {'gear_id': gearId});
      risk['active_gear'] = res['active_gear'];
      await _refreshBootstrapSoft();
      showToast('风控档位已切换为：${res['active_gear']?['name'] ?? gearId}');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> addRiskModule(String name, String condition, String action, String summary) async {
    try {
      final res = await api.request('/api/v2/risk/modules', method: 'POST', body: {
        'name': name,
        'condition_expr': condition,
        'action_label': action,
        'summary': summary,
      });
      risk['modules'] = res['modules'];
      notifyListeners();
      showToast('已新增 DIY 风控防线「$name」');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> toggleRiskModule(String id) async {
    try {
      final res = await api.request('/api/v2/risk/modules/$id/toggle', method: 'POST');
      risk['modules'] = res['modules'];
      notifyListeners();
      showToast('风控防线启停状态已更新');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> deleteRiskModule(String id) async {
    try {
      final res = await api.request('/api/v2/risk/modules/$id', method: 'DELETE');
      risk['modules'] = res['modules'];
      notifyListeners();
      showToast('已删除 DIY 风控防线');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<JsonMap?> compileExport(String target, String strategyId) async {
    try {
      final res = await api.request('/api/v2/execution/export', method: 'POST', body: {
        'target': target,
        'strategy_id': strategyId,
      });
      return res;
    } catch (e) {
      showToast('$e');
      return null;
    }
  }

  Future<void> runShadowRebalance() async {
    try {
      final res = await api.request('/api/v2/execution/shadow-rebalance', method: 'POST');
      if (res['positions'] is List) execution['positions'] = res['positions'];
      if (res['orders'] is List) execution['orders'] = res['orders'];
      if (res['cash_yuan'] is num) execution['cash_yuan'] = res['cash_yuan'];
      if (res['total_equity_yuan'] is num) {
        execution['total_equity_yuan'] = res['total_equity_yuan'];
        overview['shadow_equity'] = res['total_equity_yuan'];
      }
      unawaited(_refreshBootstrapSoft());
      notifyListeners();
      final summary = '${res['summary'] ?? '已按活跃策略权重完成一笔影子盘整手调仓'}';
      showToast('✓ $summary');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> resetShadowLedger() async {
    try {
      final res = await api.request('/api/v2/execution/shadow-reset', method: 'POST');
      execution['positions'] = res['positions'] ?? const [];
      execution['orders'] = res['orders'] ?? const [];
      execution['cash_yuan'] = res['cash_yuan'] ?? 100000.0;
      execution['total_equity_yuan'] = res['total_equity_yuan'] ?? 100000.0;
      overview['shadow_equity'] = res['total_equity_yuan'] ?? 100000.0;
      overview['shadow_total_return_pct'] = 0.0;
      unawaited(_refreshBootstrapSoft());
      notifyListeners();
      showToast('✓ ${res['summary'] ?? '已重置为空白 ¥100,000 影子盘账本'}');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> saveFailureMemory(String text) async {
    try {
      final res = await api.request('/api/v2/execution/memory', method: 'POST', body: {'text': text});
      if (res['failure_memories'] is List) {
        failureMemories = objects(res['failure_memories']);
        notifyListeners();
      }
      showToast('✓ 已沉淀至 SQLite FTS5 失败记忆库，下次写策略自动回灌');
    } catch (e) {
      showToast('$e');
    }
  }

  /// 本机离线导入券商 CSV 交割单并与影子盘订单执行滑点/费用偏差对账。
  Future<JsonMap?> reconcileBrokerCsv(String csvText) async {
    try {
      final res = await api.request('/api/v2/ledger/reconcile/import', method: 'POST', body: {
        'csv_text': csvText,
      });
      if (res['report'] is JsonMap) {
        latestBrokerReconcile = Map<String, dynamic>.from(res['report'] as JsonMap);
        unawaited(_refreshBootstrapSoft());
        notifyListeners();
        final rate = latestBrokerReconcile!['match_rate_pct'] ?? 0;
        final slip = latestBrokerReconcile!['avg_slippage_bps'] ?? 0;
        showToast('✓ 交割单偏差对账完成（匹配率 $rate% · 平均滑点 $slip bps · 已沉淀归因日志）');
        return latestBrokerReconcile;
      }
      return null;
    } catch (e) {
      showToast('交割单对账失败：$e');
      return null;
    }
  }

  Future<void> loadLatestBrokerReconcile() async {
    try {
      final res = await api.request('/api/v2/ledger/reconcile/latest');
      if (res['report'] is JsonMap) {
        latestBrokerReconcile = Map<String, dynamic>.from(res['report'] as JsonMap);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> loadResearch(String symbol) async {
    currentResearchSymbol = symbol;
    notifyListeners();
    try {
      final res = await api.request('/api/v2/research/${Uri.encodeComponent(symbol)}');
      currentReport = Map<String, dynamic>.from(res['report']);
      researchSyncedAt = '${res['synced_at'] ?? '刚刚'}';
      researchInPool = res['in_pool'] == true;
      researchExperts = objects(res['experts']);
      notifyListeners();
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> syncAndRunResearch(String symbol) async {
    busy = true;
    researchRunning = true;
    hubTransferring = true;
    dataHubState = 'running';
    notifyListeners();
    try {
      final res = await api.request('/api/v2/research/${Uri.encodeComponent(symbol)}/sync-and-run', method: 'POST');
      currentReport = Map<String, dynamic>.from(res['report']);
      researchSyncedAt = '${res['synced_at'] ?? '刚刚'}';
      researchInPool = res['in_pool'] == true;
      researchExperts = objects(res['experts']);
      if (res['symbol_pool'] is List) {
        symbolPool = objects(res['symbol_pool']);
      }
      dataHubState = 'idle';
      dataHubError = '';
      showToast(res['debate_mode'] == 'live_llm'
          ? '✦ 已通过数据枢纽精准采数并完成真模型多空辩论（${res['latency_ms']}ms）'
          : '✓ 已通过数据枢纽精准采数并完成多专家客观研判（${res['latency_ms']}ms）');
    } catch (e) {
      dataHubState = 'fault';
      dataHubError = '投研前置采数异常：$e';
      showToast('$e');
    } finally {
      busy = false;
      researchRunning = false;
      hubTransferring = false;
      notifyListeners();
    }
  }

  Future<void> toggleResearchExpert(String id, bool enabled) async {
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'POST', body: {'enabled': enabled});
      researchExperts = objects(res['experts']);
      notifyListeners();
      showToast('投研部成员状态已双向同步');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> updateResearchExpertModel(String id, String model) async {
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'POST', body: {'model': model});
      researchExperts = objects(res['experts']);
      notifyListeners();
      showToast('投研成员绑定模型已更新为 $model（同步生效）');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> addResearchExpert(String name, String roleDesc, String model, {String requiredModule = 'basic'}) async {
    try {
      final res = await api.request('/api/v2/settings/research-experts', method: 'POST', body: {
        'name': name,
        'role_desc': roleDesc,
        'model': model,
        'required_module': requiredModule,
      });
      researchExperts = objects(res['experts']);
      notifyListeners();
      showToast('已新增投研部成员「$name」并双向同步');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> deleteResearchExpert(String id) async {
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'DELETE');
      researchExperts = objects(res['experts']);
      notifyListeners();
      showToast('已移除自定义投研成员');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> addProvider(String name, String baseUrl, String modelId, String keyHint) async {
    if (providers.length >= 8) {
      showToast('AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」');
      return;
    }
    try {
      final res = await api.request('/api/v2/settings/providers', method: 'POST', body: {
        'name': name,
        'base_url': baseUrl,
        'model_id': modelId,
        'key_hint': keyHint,
        'api_key': keyHint,
      });
      providers = objects(res['providers']);
      notifyListeners();
      showToast('已接入自定义模型接口：$name（${providers.length}/8 · 凭据已加密落盘本机）');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<bool> deleteProvider(String id, String name) async {
    if (providers.length <= 1) {
      showToast('至少须保留 1 个 AI 模型网关，无法全部删除');
      return false;
    }
    try {
      final res = await api.request('/api/v2/settings/providers/${Uri.encodeComponent(id)}', method: 'DELETE');
      providers = objects(res['providers']);
      if (res['role_routes'] is JsonMap) {
        roleRoutes = Map<String, dynamic>.from(res['role_routes'] as JsonMap);
      }
      notifyListeners();
      showToast('已删除 AI 模型网关「$name」（剩余 ${providers.length}/8，角色路由已自动校准）');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<void> resetDefaultProviders() async {
    try {
      final res = await api.request('/api/v2/settings/providers/reset', method: 'POST');
      providers = objects(res['providers']);
      if (res['role_routes'] is JsonMap) {
        roleRoutes = Map<String, dynamic>.from(res['role_routes'] as JsonMap);
      }
      notifyListeners();
      showToast('✓ 已一键恢复默认 AI 模型网关（${providers.length}/8 · 已保留匹配内置网关的本机密钥配置）');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<bool> updateProviderCredentials(
    String id, {
    String? baseUrl,
    String? modelId,
    String? apiKey,
    bool clearKey = false,
  }) async {
    try {
      final res = await api.request('/api/v2/settings/providers/$id/credentials', method: 'PUT', body: {
        if (baseUrl != null && baseUrl.trim().isNotEmpty) 'base_url': baseUrl.trim(),
        if (modelId != null && modelId.trim().isNotEmpty) 'model_id': modelId.trim(),
        if (apiKey != null && apiKey.trim().isNotEmpty) 'api_key': apiKey.trim(),
        'clear_key': clearKey,
      });
      providers = objects(res['providers']);
      notifyListeners();
      showToast(clearKey ? '已清除该模型网关本机 API Key' : '✓ 模型网关配置与密钥已安全落盘本机（0o600）');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<void> pingProvider(String id) async {
    try {
      final res = await api.request('/api/v2/settings/providers/$id/ping', method: 'POST');
      showToast('${res['message']}');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> saveRoleRoutes(JsonMap routes) async {
    final prev = Map<String, dynamic>.from(roleRoutes);
    roleRoutes = routes;
    notifyListeners();
    try {
      await api.request('/api/v2/settings/routes', method: 'POST', body: routes);
      showToast('模型路由与门禁设置已保存');
    } catch (e) {
      roleRoutes = prev;
      notifyListeners();
      showToast('$e');
    }
  }

  Future<List<JsonMap>> runSmokeTest() async {
    try {
      final res = await api.request('/api/v2/settings/smoke-test', method: 'POST');
      final checks = objects(res['checks']);
      showToast(res['passed'] == true ? '✓ 5 题黄金冒烟回归 100% 通过' : '部分冒烟项未通过，请排查');
      return checks;
    } catch (e) {
      showToast('$e');
      return [];
    }
  }

  Future<void> saveSparkDataKey(String key) async {
    try {
      final trimmed = key.trim();
      await api.request('/api/v1/settings', method: 'PUT', body: trimmed.isEmpty ? {'clear_market_key': true} : {'market_key': trimmed});
      await syncDataHub();
      await _refreshBootstrapSoft();
      final unlockedCount = objects(dataHub['modules']).where((m) => m['unlocked'] == true).length;
      final totalCount = objects(dataHub['modules']).length;
      showToast(trimmed.isEmpty
          ? '已切回免 Key 公开预览模式'
          : '✓ SparkData API Key 已核验落盘（已开通 $unlockedCount/$totalCount 个模块）');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> addMarketProfile(String name, bool tPlusOne, int lotSize, double limitPct) async {
    try {
      final res = await api.request('/api/v2/settings/market-profiles', method: 'POST', body: {
        'name': name,
        't_plus_one': tPlusOne,
        'lot_size': lotSize,
        'main_limit_pct': limitPct,
      });
      marketProfiles = objects(res['market_profiles']);
      notifyListeners();
      showToast('已添加自定义市场规则 Profile：$name');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> activateMarketProfile(String id) async {
    try {
      final res = await api.request('/api/v2/settings/market-profiles/$id/activate', method: 'POST');
      marketProfiles = objects(res['market_profiles']);
      notifyListeners();
      final act = marketProfiles.where((m) => m['active'] == true).firstOrNull;
      showToast('✓ 已切换当前生效市场规则：${act?['name'] ?? id}');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> deleteMarketProfile(String id) async {
    try {
      final res = await api.request('/api/v2/settings/market-profiles/$id', method: 'DELETE');
      marketProfiles = objects(res['market_profiles']);
      notifyListeners();
      showToast('✓ 已删除自定义市场规则');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<bool> saveWebhookConfig({
    String? channel,
    String? url,
    bool clearUrl = false,
    bool? enabled,
    bool? notifyRules,
    bool? notifyDailySummary,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (channel != null) body['channel'] = channel;
      if (clearUrl) {
        body['clear_url'] = true;
      } else if (url != null && url.trim().isNotEmpty) {
        body['url'] = url.trim();
      }
      if (enabled != null) body['enabled'] = enabled;
      if (notifyRules != null) body['notify_rules'] = notifyRules;
      if (notifyDailySummary != null) body['notify_daily_summary'] = notifyDailySummary;
      final res = await api.request('/api/v2/settings/webhook', method: 'PUT', body: body);
      webhookConfig = Map<String, dynamic>.from(res);
      notifyListeners();
      showToast(clearUrl ? '✓ 已清除本机 Webhook 配置' : '✓ L1 本机 Webhook 通知配置已加密落盘 (0o600)');
      return true;
    } catch (e) {
      showToast('Webhook 保存失败：$e');
      return false;
    }
  }

  Future<void> testWebhook({String? channel, String? url}) async {
    try {
      final body = <String, dynamic>{};
      if (channel != null && channel.isNotEmpty) body['channel'] = channel;
      if (url != null && url.trim().isNotEmpty) body['url'] = url.trim();
      final res = await api.request('/api/v2/settings/webhook/test', method: 'POST', body: body);
      showToast('✓ ${res['message'] ?? '测试消息已发送'}');
    } catch (e) {
      showToast('Webhook 测试失败：$e');
    }
  }

  /// 启动后端持久化多轮有界研发任务（切换页面或刷新浏览器均不中断，实时落库恢复）。
  Future<JsonMap?> startBoundedJob({
    required String symbol,
    required String strategyName,
    required String promptDna,
    required String userInstruction,
    required String currentCode,
    required String strategyKind,
    required List<String> dataModules,
    required String orchMode,
    required String writerModel,
    required String reviewerModel,
    String optimizerModel = '',
    required String modelsLabel,
    required String dataDeps,
    required int maxRounds,
    required bool stopOnPass,
    required int lookback,
    required double stopLoss,
    String timeframe = 'daily',
    String stressPreset = 'full',
    String startDate = '',
    String endDate = '',
  }) async {
    try {
      final res = await api.request('/api/v2/lab/bounded-jobs', method: 'POST', body: {
        'symbol': symbol,
        'strategy_name': strategyName,
        'prompt_dna': promptDna,
        'user_instruction': userInstruction,
        'current_code': currentCode,
        'strategy_kind': strategyKind,
        'data_modules': dataModules,
        'orch_mode': orchMode,
        'writer_model': writerModel,
        'reviewer_model': reviewerModel,
        if (optimizerModel.isNotEmpty) 'optimizer_model': optimizerModel,
        'models_label': modelsLabel,
        'data_deps': dataDeps,
        'max_rounds': maxRounds,
        'stop_on_pass': stopOnPass,
        'lookback': lookback,
        'stop_loss': stopLoss,
        'gates': ensureGatesInitialized(),
        'timeframe': timeframe,
        'stress_preset': stressPreset,
        'start_date': startDate,
        'end_date': endDate,
      });
      if (res['job'] is JsonMap) {
        activeBoundedJob = Map<String, dynamic>.from(res['job'] as JsonMap);
        _boundedSeenPromoted = (activeBoundedJob!['promoted_count'] as num?)?.toInt() ?? 0;
        _boundedFinishedNotifiedId = null;
        _ensureBoundedPoller();
        notifyListeners();
      }
      return activeBoundedJob;
    } catch (e) {
      showToast('启动后台有界研发失败：$e');
      return null;
    }
  }

  /// 查询最新后台有界研发任务快照（用于页面刷新/切回恢复状态与实时轮询）。
  Future<void> refreshLatestBoundedJob({bool silent = false}) async {
    if (_boundedPollInFlight) return;
    _boundedPollInFlight = true;
    try {
      final res = await api.request('/api/v2/lab/bounded-jobs/latest');
      final raw = res['job'];
      if (raw is JsonMap) {
        final job = Map<String, dynamic>.from(raw);
        final prevStatus = activeBoundedJob?['status'] as String?;
        activeBoundedJob = job;
        if (job['last_outcome'] is JsonMap) {
          lastBacktest = Map<String, dynamic>.from(job['last_outcome'] as JsonMap);
        }
        final promoted = (job['promoted_count'] as num?)?.toInt() ?? 0;
        final status = '${job['status'] ?? ''}';
        final jobId = '${job['id'] ?? ''}';
        if (promoted > _boundedSeenPromoted) {
          _boundedSeenPromoted = promoted;
          unawaited(_refreshBootstrapSoft());
          if (!silent) {
            final name = '${job['last_promoted_name'] ?? '新策略卡'}';
            final tier = '${job['last_promoted_tier'] ?? 'S'}';
            final cap = job['sss_eligible'] == false ? '（自定义考场公平性封顶 S 级）' : '';
            showToast('🏆 后台闯关破闸胜利！「$name」（$tier 级$cap）已自动入库策略资产库');
          }
        }
        if (status == 'running') {
          _ensureBoundedPoller();
        } else {
          _stopBoundedPoller();
          if (!silent && prevStatus == 'running' && _boundedFinishedNotifiedId != jobId) {
            _boundedFinishedNotifiedId = jobId;
            if (status == 'cancelled') {
              showToast('${job['status_line'] ?? '已手动中止后台有界研发'}');
            } else if (promoted == 0 && status == 'completed') {
              showToast('${job['status_line'] ?? '后台有界研发已完成，本轮未突破全部硬闸门'}');
            }
          }
        }
        notifyListeners();
      } else {
        _stopBoundedPoller();
      }
    } catch (_) {
      // 离线/单测模式下忽略轮询错误
    } finally {
      _boundedPollInFlight = false;
    }
  }

  /// 中止正在运行的后台有界研发任务。
  Future<void> cancelBoundedJob() async {
    final id = '${activeBoundedJob?['id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      final res = await api.request('/api/v2/lab/bounded-jobs/${Uri.encodeComponent(id)}/cancel', method: 'POST');
      if (res['job'] is JsonMap) {
        activeBoundedJob = Map<String, dynamic>.from(res['job'] as JsonMap);
      }
      _stopBoundedPoller();
      notifyListeners();
      showToast('已发送中止指令至后台有界研发任务');
    } catch (e) {
      showToast('中止任务失败：$e');
    }
  }

  void _ensureBoundedPoller() {
    _boundedPollTimer ??= Timer.periodic(const Duration(milliseconds: 650), (_) {
      unawaited(refreshLatestBoundedJob());
    });
  }

  void _stopBoundedPoller() {
    _boundedPollTimer?.cancel();
    _boundedPollTimer = null;
  }

  Future<void> _refreshBootstrapSoft() async {
    try {
      final data = await api.request('/api/v2/bootstrap');
      _applyBootstrap(data);
      notifyListeners();
    } catch (_) {}
  }

  @override
  void dispose() {
    _stopBoundedPoller();
    api.close();
    super.dispose();
  }
}
