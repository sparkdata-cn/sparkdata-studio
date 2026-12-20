import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api.dart';
import '../widgets/strategy_lego_compiler.dart';
import 'hash_route_stub.dart' if (dart.library.js_interop) 'hash_route_web.dart';
import 'nav_routes.dart';
import 'session_lease_stub.dart' if (dart.library.js_interop) 'session_lease_web.dart';

/// 单项数据模块支撑检验条目。
class StrategyDataCheckItem {
  final String code;
  final String name;
  final bool unlocked;
  final bool enabled;
  final bool ready;

  const StrategyDataCheckItem({
    required this.code,
    required this.name,
    required this.unlocked,
    required this.enabled,
    required this.ready,
  });
}

/// 策略「启动前数据检验」完整结论。
class StrategyDataCheckResult {
  final bool passed;
  final String fingerprint;
  final List<StrategyDataCheckItem> items;
  final List<StrategyDataCheckItem> missingUnunlocked;
  final List<StrategyDataCheckItem> disabledUnlocked;
  final bool hubFault;
  final String summary;

  const StrategyDataCheckResult({
    required this.passed,
    required this.fingerprint,
    required this.items,
    required this.missingUnunlocked,
    required this.disabledUnlocked,
    required this.hubFault,
    required this.summary,
  });
}

/// 单个工位 AI 员工前置连通性失败条目。
class AiPreflightIssue {
  final String role;
  final String modelName;
  final String reason;

  const AiPreflightIssue({
    required this.role,
    required this.modelName,
    required this.reason,
  });
}

/// AI 工位启动前静默连通性快测结果。
class AiPreflightResult {
  final bool passed;
  final bool allEmpty;
  final List<AiPreflightIssue> issues;

  const AiPreflightResult({
    required this.passed,
    this.allEmpty = false,
    this.issues = const [],
  });
}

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
  StudioStore({Api? api}) : api = api ?? Api() {
    _initHashRouting();
  }

  final StudioHashRouter _hashRouter = createHashRouter();

  void _initHashRouting() {
    final initial = _hashRouter.readInitialHash();
    final parsed = hashToNavIndex(initial);
    if (parsed != null) {
      activeNav = parsed;
    }
  }

  /// 由 Flutter 原生 `RouterDelegate` 在地址栏前进/后退或直达 Hash 时同步当前导航索引。
  void setNavFromRouter(int index) {
    if (activeNav == index) return;
    activeNav = index;
    notifyListeners();
  }

  int activeNav = 0; // 0..6 对应 6+1 功能区；7 对应底部「⚙ 账号与 AI 设置」
  bool isDark = true; // 默认深空蓝：true = 深空暗夜深蓝；false = 暖纸浅色
  bool pnlIntl = false; // false = 红涨绿跌；true = 绿涨红跌
  bool isFullscreen = true; // 默认全屏沉浸启动，右上角可一键切窗口化
  bool isNativeWindow = false; // true = 原生桌面窗体（Windows/macOS WebView），由后端原生窗体钩子直接控全屏/窗口化
  bool journeyActive = true; // 启动进入全屏庄重开场与消费旅程舞台
  bool journeyCompleted = false; // 是否已走完首次旅程（老用户启幕后默认「继续我的量化之旅」）
  bool journeyWalkingWizard = true; // true=按4步旅程顺序推进；false=主控台单页快改后一键返回
  int journeyReturnNav = 0; // 主控台单点返回旅程修改时记住原功能区，返回时原路落地
  int journeyStage = 0; // 0=启幕仪式 1=双模式选择(AI为主/人工为主) 2=分支专属准备(AI分工/验真考场) 3=连接数据 4=交易铁律(完成后直进主控台)
  String collabMode = 'ai_full'; // 'ai_full' (AI为主) | 'manual' (人工为主)
  String tempAiAssistModel = ''; // 人工为主模式单次临时召唤选定/刚配好的 AI 模型 ID（含本机 Ollama）

  /// 是否处于「从主控台单点返回快速修改」态（而非完整 4 步旅程推进态）。
  bool get isQuickReturnToCockpit => journeyCompleted && !journeyWalkingWizard;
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
  String secretStorageLabel = '本机限权隔离存储';
  bool onboardingDismissed = false;
  JsonMap overview = {};
  List<JsonMap> symbolPool = [];
  JsonMap dataHub = {};
  JsonMap byodStatus = {};
  JsonMap constitution = defaultConstitutionSnapshot();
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
  JsonMap workshopPersonas = {};
  JsonMap personaCatalog = {};
  List<JsonMap> marketProfiles = [];
  List<JsonMap> communityCards = [];
  JsonMap communityMeta = {};
  String? pendingLabHint;
  String? pendingLabCode;
  String? pendingLabMode;
  String? pendingLabSymbol;
  List<String>? pendingLabModules;
  String? pendingLabStrategyName;
  bool pendingLabFocusCode = false;
  bool pendingLabAutoRun = false;
  int? pendingLabArchetypeIndex;
  String? focusStrategyId;

  /// 会话租约与主动完全关闭系统状态。
  final StudioSessionLease _sessionLease = createSessionLease();
  late final String clientId = 'studio_${DateTime.now().microsecondsSinceEpoch}';
  bool systemShuttingDown = false;
  bool systemShutdownCompleted = false;

  /// SparkData 账号 OAuth / API Key 统一脱敏认证状态与设备授权弹窗状态。
  JsonMap authInfo = <String, dynamic>{
    'mode': 'public_preview',
    'authenticated': false,
    'key_source': 'none',
    'oauth_connected': false,
    'tenant_id_short': '',
    'has_manual_key': false,
    'has_env_key': false,
  };
  bool oauthDialogOpen = false;
  bool oauthStarting = false;
  bool oauthPopupOpened = false;
  String oauthStatus = 'idle'; // idle | pending | approved | denied | expired | error
  String oauthMessage = '';
  String oauthSessionId = '';
  String oauthUserCode = '';
  String oauthVerifyUrl = '';
  int oauthExpiresIn = 600;
  int _oauthIntervalSecs = 5;
  int _oauthNextPollMs = 3500;
  int _oauthFlowSeq = 0;
  Timer? _oauthPollTimer;
  bool _oauthPollInFlight = false;

  /// 全局「登录 / 开通模块 / 升级配额 → 买完原地续跑」弹窗状态。
  JsonMap? activeUpgradePrompt;
  Future<void> Function()? _pendingResumeAction;
  bool waitingForSubscription = false;
  bool refreshingEntitlements = false;
  String upgradeStatusHint = '';
  DateTime? _lastEntitlementFocusCheck;
  DateTime? _lastPlansCloseRefresh;

  String get authMode => '${authInfo['mode'] ?? (marketConfigured ? 'api_key' : 'public_preview')}';
  bool get isOAuthAuthenticated => authMode == 'oauth';
  bool get isMarketAuthenticated => authInfo['authenticated'] == true || marketConfigured;
  String get authTenantShort => '${authInfo['tenant_id_short'] ?? ''}';
  bool get hasEnvMarketKey => authInfo['has_env_key'] == true;
  bool get hasManualMarketKey => authInfo['has_manual_key'] == true;
  bool get hasPendingUpgradeResume => _pendingResumeAction != null;

  /// 连通性实时并发体检与配置变更修订号（用于「逐卡实时翻灯」与「今日全绿免打扰」安全边界）。
  final Set<String> pingingProviderIds = {};
  bool testingAllConnectivity = false;
  bool aiPreflightChecking = false;
  final Map<String, ({DateTime passedAt, int rev})> _providerFreshPass = {};
  int testAllCompletedCount = 0;
  int testAllTotalCount = 0;
  int configRevision = 0;
  bool skipResearchConfirmToday = false;
  String skipResearchConfirmDate = '';
  int skipResearchConfirmRev = -1;

  /// 标的池批量刷价与投研 4 阶段真进度 / 10 版本历史时间轴状态。
  bool refreshingQuotes = false;
  JsonMap lastPoolQuoteMeta = {};
  JsonMap? researchProgress;
  JsonMap? lastResearchRunReceipt;
  Timer? _researchPollTimer;
  bool _researchPollInFlight = false;
  List<JsonMap> researchHistory = [];
  bool viewingHistoricalReport = false;
  String? viewingHistoryId;
  JsonMap? _latestReportSnapshot;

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
  void Function(String symbol)? onRequestStartResearch;

  // ==================== 6 阶策略卡统计（全站同源即时聚合） ====================

  int get crownCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && e['tier'] == 'SSS' && e['crown_verified'] == true).length;
  int get sssCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && e['tier'] == 'SSS').length;
  int get ssCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && e['tier'] == 'SS').length;
  int get sCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && e['tier'] == 'S').length;
  int get aCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && e['tier'] == 'A').length;
  int get bCount =>
      strategies.where((e) => e['status'] != 'ARCHIVED' && (e['tier'] == 'B' || e['tier'] == null)).length;
  int get passedCount => sssCount + ssCount + sCount;

  /// 当前处于 ACTIVE 启用状态的策略卡数量（用于顶栏与影子盘诚实状态展示）。
  int get activeStrategiesCount =>
      strategies.where((e) => e['status'] == 'ACTIVE').length;

  /// 免 Key 模式统一默认使用公开预览白名单内的 A 股标的，避免落入合成演示数据。
  String get defaultBacktestSymbol => 'XSHG:600519';

  /// 当前生效的市场规则 Profile（供交易宪法与 Prompt DNA 实时替换编译）。
  JsonMap get activeMarketProfile {
    final active = marketProfiles.where((m) => m['active'] == true).firstOrNull;
    if (active != null) return active;
    if (marketProfiles.isNotEmpty) return marketProfiles.first;
    return const <String, dynamic>{
      'name': '中国 A 股标准规则',
      't_plus_one': true,
      'lot_size': 100,
      'main_limit_pct': 10.0,
    };
  }

  /// 动态将 Prompt DNA 模板中的 `{{交易宪法}}`、`{{风控红线}}`、`{{市场规则}}` 替换为真实配置数值。
  String compilePromptDna(String rawPrompt) => compilePromptWithConstitution(
        rawPrompt,
        constitution: constitution,
        marketProfile: activeMarketProfile,
      );

  static JsonMap defaultConstitutionSnapshot() => <String, dynamic>{
        'capital_yuan': 1000000.0,
        'max_drawdown_limit_pct': -12.0,
        'single_trade_stop_pct': -6.0,
        'single_position_cap_pct': 25.0,
        'max_holdings': 5,
        'holding_horizon': '中波段（10~40 交易日）',
        'preferred_styles': <String>['ETF 趋势轮动', '低波红利防守', '财报 PIT 排雷'],
        'style_tags': <String>['ETF 趋势轮动', '低波红利防守', '财报 PIT 排雷'],
        'ban_st': true,
        'forbid_st': true,
        'ban_bse': false,
        'forbid_bse': false,
        'ban_star': false,
        'ban_chinext': false,
        'ban_penny_stock': false,
        'ban_low_liquidity': false,
        'ban_limit_chase': true,
        'ban_new_ipo_days': 60,
        'forbid_sub_new_60d': true,
        'blacklist': <JsonMap>[],
        'rules': <JsonMap>[
          {
            'id': 'rule_stop_loss',
            'text': '单笔亏损触及止损红线无条件执行降仓，禁止向下摊平死扛。',
            'source': '手动立规',
            'enabled': true,
            'trigger_count': 0,
          },
          {
            'id': 'rule_causal_pit',
            'text': '所有基本面与估值因子必须严格遵守公告披露次日生效（PIT），严禁引入未来函数。',
            'source': '回测失败记忆提炼',
            'enabled': true,
            'trigger_count': 0,
          },
        ],
      };

  /// 侧栏「策略资产库」6 阶智能摘要徽标与色调。
  ({String text, String tone}) get strategySummaryBadge {
    if (sssCount > 0) return (text: '✦ $sssCount SSS', tone: 'gold');
    if (ssCount > 0) return (text: '◆ $ssCount SS', tone: 'violet');
    return (text: '◈ $passedCount 过闸卡', tone: passedCount > 0 ? 'green' : 'muted');
  }

  // ==================== 数据源权威三态 & 模型/专家三态实时解析 ====================

  /// 北京时间（Asia/Shanghai, UTC+8）当前日期字符串 `YYYY-MM-DD`。
  static String chinaTodayDate([DateTime? nowUtc]) {
    final cn = (nowUtc ?? DateTime.now().toUtc()).toUtc().add(const Duration(hours: 8));
    return '${cn.year}-${cn.month.toString().padLeft(2, '0')}-${cn.day.toString().padLeft(2, '0')}';
  }

  /// 北京时间 A 股三时段状态机（盘前 00:00–09:29 / 盘中 09:30–15:00 / 盘后 15:00–23:59 及休市日）。
  static ({String session, String basis, String title, String ruleHint}) chinaMarketSessionInfo([DateTime? nowUtc]) {
    final cn = (nowUtc ?? DateTime.now().toUtc()).toUtc().add(const Duration(hours: 8));
    final isWeekend = cn.weekday == DateTime.saturday || cn.weekday == DateTime.sunday;
    final mins = cn.hour * 60 + cn.minute;
    if (isWeekend) {
      return (
        session: 'post_close',
        basis: 'today_close',
        title: '休市时段',
        ruleHint: '非交易日休市 · 自动回溯采集最近已收盘交易日收盘行情',
      );
    }
    if (mins < 9 * 60 + 30) {
      return (
        session: 'pre_market',
        basis: 'prev_close',
        title: '盘前时段（00:00–09:29）',
        ruleHint: '盘前采集 · 严格采用上一交易日完整收盘行情',
      );
    }
    if (mins <= 15 * 60) {
      return (
        session: 'intraday',
        basis: 'intraday',
        title: '盘中时段（09:30–15:00）',
        ruleHint: '盘中采集 · 优先拉取当日日内最新分时成交价与涨跌幅（未开通日内模块则诚实降级上日收盘）',
      );
    }
    return (
      session: 'post_close',
      basis: 'today_close',
      title: '盘后时段（15:00–23:59）',
      ruleHint: '盘后采集 · 强制绕过盘中旧缓存，采集当日完整收盘行情',
    );
  }

  /// 全站唯一权威 SparkData 数据源三态对象（绿 `green` / 黄 `yellow` / 红 `red`），带离线缺省兜底。
  JsonMap get datasourceHealth {
    final mods = objects(dataHub['modules']);
    final totalMod = mods.isEmpty ? 8 : mods.length;
    final unlockedCnt = mods.isEmpty ? (marketConfigured ? 1 : 1) : mods.where((m) => m['unlocked'] == true).length;
    final raw = dataHub['datasource_health'] is JsonMap
        ? Map<String, dynamic>.from(dataHub['datasource_health'] as JsonMap)
        : null;

    if (dataHubState == 'fault') {
      return <String, dynamic>{
        'status': 'red',
        'tested': true,
        'mode': marketConfigured ? 'authenticated' : 'public_preview',
        'unlocked_count': raw?['unlocked_count'] ?? unlockedCnt,
        'total_modules': totalMod,
        'label': '连接或鉴权异常 · 快照保护',
        'detail': dataHubError.isNotEmpty
            ? dataHubError
            : '${raw?['detail'] ?? '无法连接数据服务或 API Key 鉴权未通过'}',
        'last_tested_at': '${raw?['last_tested_at'] ?? ''}',
      };
    }

    if (raw != null && raw['status'] != null) {
      final st = '${raw['status']}'.toLowerCase();
      final normSt = (st == 'green' || st == 'red') ? st : 'yellow';
      final uCnt = (raw['unlocked_count'] as num?)?.toInt() ?? unlockedCnt;
      final tCnt = (raw['total_modules'] as num?)?.toInt() ?? totalMod;
      return <String, dynamic>{
        ...raw,
        'status': normSt,
        'unlocked_count': uCnt,
        'total_modules': tCnt,
        'label': '${raw['label'] ?? (normSt == 'green' ? '全部权限开通 $uCnt/$tCnt' : (normSt == 'red' ? '鉴权失败或无权限' : '权限局部开通 $uCnt/$tCnt'))}',
        'detail': '${raw['detail'] ?? ''}',
      };
    }

    // 缺省兜底：8/8 且已配置 Key -> green；否则 -> yellow（局部开通或免 Key 公开预览 1/8）
    if (marketConfigured && unlockedCnt >= totalMod && totalMod >= 8) {
      return <String, dynamic>{
        'status': 'green',
        'tested': true,
        'mode': 'authenticated',
        'unlocked_count': unlockedCnt,
        'total_modules': totalMod,
        'label': '全部权限开通 $unlockedCnt/$totalMod',
        'detail': '已验证有效 API Key · 全部 $unlockedCnt/$totalMod 模块权限已开通',
        'last_tested_at': '',
      };
    }
    if (marketConfigured) {
      return <String, dynamic>{
        'status': 'yellow',
        'tested': true,
        'mode': 'authenticated',
        'unlocked_count': unlockedCnt,
        'total_modules': totalMod,
        'label': '权限局部开通 $unlockedCnt/$totalMod',
        'detail': '连接正常 · 当前账号已开通 $unlockedCnt/$totalMod 模块权限',
        'last_tested_at': '',
      };
    }
    final previewUnlocked = unlockedCnt.clamp(1, totalMod);
    return <String, dynamic>{
      'status': 'yellow',
      'tested': false,
      'mode': 'public_preview',
      'unlocked_count': previewUnlocked,
      'total_modules': totalMod,
      'label': '权限局部开通 · 公开预览 $previewUnlocked/$totalMod',
      'detail': '免 Key 公开预览模式（已开通 $previewUnlocked/$totalMod 基础行情）',
      'last_tested_at': '',
    };
  }

  String get datasourceStatus => '${datasourceHealth['status'] ?? 'yellow'}';

  String get datasourceTone => switch (datasourceStatus) {
        'green' => 'green',
        'red' => 'red',
        _ => 'amber',
      };

  bool get intradayModuleReady {
    final mods = objects(dataHub['modules']);
    return mods.any((m) => '${m['code']}' == 'intraday' && m['unlocked'] == true && m['enabled'] == true);
  }

  /// 解析单张 `provider` 卡片的严格三态（`untested` 黄 / `failed` 红 / `passed` 绿；未测时延迟强制 0，彻底清除假延迟！）。
  ({
    String status,
    int latencyMs,
    String message,
    String badgeText,
    String tone,
    String providerId,
  }) resolveProviderStatus(JsonMap pr) {
    final raw = '${pr['test_status'] ?? 'untested'}'.trim().toLowerCase();
    final status = (raw == 'passed' || raw == 'failed') ? raw : 'untested';
    final lat = status == 'passed' ? ((pr['latency_ms'] as num?)?.toInt() ?? 0) : 0;
    final msg = '${pr['last_test_message'] ?? ''}'.trim();
    final pid = '${pr['id'] ?? ''}';
    if (status == 'passed') {
      return (
        status: 'passed',
        latencyMs: lat,
        message: msg,
        badgeText: lat > 0 ? '✓ 测试通过 · ${lat}ms' : '✓ 测试通过',
        tone: 'green',
        providerId: pid,
      );
    }
    if (status == 'failed') {
      return (
        status: 'failed',
        latencyMs: 0,
        message: msg.isNotEmpty ? msg : '连通测试未通过',
        badgeText: '✕ 测试未通过',
        tone: 'red',
        providerId: pid,
      );
    }
    final isLocal = pr['is_local'] == true;
    return (
      status: 'untested',
      latencyMs: 0,
      message: msg,
      badgeText: isLocal ? '本机 · 待测试' : '● 未经测试',
      tone: 'amber',
      providerId: pid,
    );
  }

  static String _providerFamily(JsonMap pr) {
    final s = '${pr['id'] ?? ''} ${pr['name'] ?? ''} ${pr['base_url'] ?? ''} ${pr['model_id'] ?? ''}'.toLowerCase();
    if (s.contains('deepseek')) return 'deepseek';
    if (s.contains('gemini') || s.contains('google')) return 'gemini';
    if (s.contains('qwen') || s.contains('dashscope') || s.contains('tongyi')) return 'qwen';
    if (s.contains('ollama') || s.contains('127.0.0.1') || s.contains('localhost')) return 'local';
    if (s.contains('moonshot') || s.contains('kimi')) return 'moonshot';
    if (s.contains('glm') || s.contains('zhipu')) return 'zhipu';
    return '${pr['id'] ?? pr['name'] ?? 'custom'}'.toLowerCase();
  }

  static String _stripModelSuffix(String raw) {
    final idx1 = raw.indexOf('（');
    final idx2 = raw.indexOf('(');
    int cut = -1;
    if (idx1 > 0 && idx2 > 0) {
      cut = idx1 < idx2 ? idx1 : idx2;
    } else if (idx1 > 0) {
      cut = idx1;
    } else if (idx2 > 0) {
      cut = idx2;
    }
    return (cut > 0 ? raw.substring(0, cut) : raw).trim().toLowerCase();
  }

  /// 按模型名称（含 `"Qwen-Max（通义千问）"` 变体与 `"异构双模型"`）实时匹配设置页网关三态。
  ({
    String status,
    int latencyMs,
    String message,
    String shortTag,
    String tone,
    String providerId,
  }) resolveModelNameStatus(String modelName) {
    final clean = modelName.trim();
    if (clean.isEmpty) {
      return (
        status: 'unassigned',
        latencyMs: 0,
        message: '工位尚未指派模型',
        shortTag: '空工位',
        tone: 'muted',
        providerId: '',
      );
    }
    if (providers.isEmpty) {
      return (
        status: 'untested',
        latencyMs: 0,
        message: '待添加并测试模型卡',
        shortTag: '待测',
        tone: 'amber',
        providerId: '',
      );
    }
    if (clean.contains('异构双模型')) {
      final passedFamilies = <String>{};
      final possibleFamilies = <String>{};
      for (final pr in providers) {
        final st = resolveProviderStatus(pr);
        final fam = _providerFamily(pr);
        if (st.status == 'passed') {
          passedFamilies.add(fam);
          possibleFamilies.add(fam);
        } else if (st.status == 'untested') {
          possibleFamilies.add(fam);
        }
      }
      if (passedFamilies.length >= 2) {
        return (
          status: 'passed',
          latencyMs: 0,
          message: '已测通 ${passedFamilies.length} 个异构模型家族',
          shortTag: '异构已通',
          tone: 'green',
          providerId: '',
        );
      }
      if (possibleFamilies.length < 2) {
        return (
          status: 'failed',
          latencyMs: 0,
          message: '可用异构模型不足 2 个，请修复或测通至少 2 个不同模型',
          shortTag: '异构不足',
          tone: 'red',
          providerId: '',
        );
      }
      return (
        status: 'untested',
        latencyMs: 0,
        message: '需测通至少 2 个不同厂商模型',
        shortTag: '待测',
        tone: 'amber',
        providerId: '',
      );
    }

    final normTarget = _stripModelSuffix(clean);
    JsonMap? matched;
    for (final pr in providers) {
      final n = '${pr['name'] ?? ''}'.trim();
      final mid = '${pr['model_id'] ?? ''}'.trim();
      if (n.toLowerCase() == clean.toLowerCase() ||
          mid.toLowerCase() == clean.toLowerCase() ||
          _stripModelSuffix(n) == normTarget) {
        matched = pr;
        break;
      }
    }
    if (matched == null && normTarget.isNotEmpty) {
      for (final pr in providers) {
        final n = _stripModelSuffix('${pr['name'] ?? ''}');
        final mid = '${pr['model_id'] ?? ''}'.trim().toLowerCase();
        if ((n.isNotEmpty && (n.contains(normTarget) || normTarget.contains(n))) ||
            (mid.isNotEmpty && (mid.contains(normTarget) || normTarget.contains(mid)))) {
          matched = pr;
          break;
        }
      }
    }
    if (matched == null) {
      return (
        status: 'failed',
        latencyMs: 0,
        message: '所绑模型已被移除，请重新指派',
        shortTag: '未绑定',
        tone: 'red',
        providerId: '',
      );
    }
    final st = resolveProviderStatus(matched);
    final shortTag = st.status == 'passed'
        ? (st.latencyMs > 0 ? '${st.latencyMs}ms' : '已通')
        : (st.status == 'failed' ? '未通' : '待测');
    return (
      status: st.status,
      latencyMs: st.latencyMs,
      message: st.message,
      shortTag: shortTag,
      tone: st.tone,
      providerId: st.providerId,
    );
  }

  /// 解析投研部专家团成员的「数据原料 × 绑定模型」联合真实三态（设置页与投研部 100% 同源）。
  ({
    bool enabled,
    bool moduleActive,
    String moduleName,
    String modelName,
    String modelStatus,
    int latencyMs,
    String modelErrorHint,
    bool readyForLiveDebate,
    String statusLine,
    String actionLabel,
    int actionNav,
    String providerId,
  }) resolveExpertStatus(JsonMap exp) {
    final enabled = exp['enabled'] == true;
    final reqMod = '${exp['required_module'] ?? 'basic'}';
    final hubMods = objects(dataHub['modules']);
    final foundMod = hubMods.where((m) => '${m['code']}' == reqMod).firstOrNull;
    final modName = '${foundMod?['name'] ?? exp['module_name'] ?? '基础行情'}';
    final modActive = foundMod != null
        ? (foundMod['unlocked'] == true && foundMod['enabled'] == true)
        : (exp['module_unlocked'] == true && exp['module_enabled'] == true);

    final modelName = '${exp['model'] ?? ''}'.trim();
    String mStatus;
    int lat = 0;
    String mHint = '';
    String pId = '${exp['provider_id'] ?? ''}';

    if (modelName.isEmpty) {
      mStatus = 'unassigned';
      mHint = '工位尚未指派模型';
    } else if (providers.isNotEmpty) {
      final ms = resolveModelNameStatus(modelName);
      mStatus = ms.status;
      lat = ms.latencyMs;
      mHint = ms.message;
      if (ms.providerId.isNotEmpty) pId = ms.providerId;
    } else {
      final rawBackend = '${exp['model_status'] ?? 'untested'}'.toLowerCase();
      mStatus = (rawBackend == 'passed' || rawBackend == 'failed') ? rawBackend : 'untested';
      mHint = '${exp['model_error_hint'] ?? exp['model_status_label'] ?? ''}'.trim();
    }

    if (!enabled) {
      return (
        enabled: false,
        moduleActive: modActive,
        moduleName: modName,
        modelName: modelName,
        modelStatus: mStatus,
        latencyMs: lat,
        modelErrorHint: mHint,
        readyForLiveDebate: false,
        statusLine: '已停用 · 依赖「$modName」',
        actionLabel: '',
        actionNav: 7,
        providerId: pId,
      );
    }
    if (!modActive) {
      return (
        enabled: true,
        moduleActive: false,
        moduleName: modName,
        modelName: modelName,
        modelStatus: mStatus,
        latencyMs: lat,
        modelErrorHint: mHint,
        readyForLiveDebate: false,
        statusLine: '需点亮「$modName」原料卡唤醒',
        actionLabel: '去点亮 ↗',
        actionNav: 1,
        providerId: pId,
      );
    }
    if (mStatus == 'passed') {
      return (
        enabled: true,
        moduleActive: true,
        moduleName: modName,
        modelName: modelName,
        modelStatus: 'passed',
        latencyMs: lat,
        modelErrorHint: '',
        readyForLiveDebate: true,
        statusLine: '✓ 数据与模型均已就绪${lat > 0 ? ' (${lat}ms)' : ''}',
        actionLabel: '',
        actionNav: 7,
        providerId: pId,
      );
    }
    if (mStatus == 'failed') {
      final reason = mHint.isNotEmpty ? mHint : '连通测试未通过';
      return (
        enabled: true,
        moduleActive: true,
        moduleName: modName,
        modelName: modelName,
        modelStatus: 'failed',
        latencyMs: 0,
        modelErrorHint: reason,
        readyForLiveDebate: false,
        statusLine: '模型未通：$reason',
        actionLabel: '去修复 ↗',
        actionNav: 7,
        providerId: pId,
      );
    }
    if (mStatus == 'unassigned') {
      return (
        enabled: true,
        moduleActive: true,
        moduleName: modName,
        modelName: '',
        modelStatus: 'unassigned',
        latencyMs: 0,
        modelErrorHint: '请先在 AI 分工页为该岗位拖入模型卡',
        readyForLiveDebate: false,
        statusLine: '工位空缺 · 待拖入模型卡',
        actionLabel: '去分工 ↗',
        actionNav: 7,
        providerId: '',
      );
    }
    return (
      enabled: true,
      moduleActive: true,
      moduleName: modName,
      modelName: modelName,
      modelStatus: 'untested',
      latencyMs: 0,
      modelErrorHint: '尚未执行连通测试',
      readyForLiveDebate: false,
      statusLine: '数据已亮 · 绑定模型待连通测试',
      actionLabel: '去测试 ↗',
      actionNav: 7,
      providerId: pId,
    );
  }

  /// 当前已就绪可真模型参会的专家人数。
  int get readyLiveExpertsCount =>
      researchExperts.where((e) => resolveExpertStatus(e).readyForLiveDebate).length;

  /// 设置「今日连通全绿时不再重复弹窗」勾选态。
  void setSkipResearchConfirmToday(bool value) {
    skipResearchConfirmToday = value;
    if (value) {
      skipResearchConfirmDate = chinaTodayDate();
      skipResearchConfirmRev = configRevision;
    } else {
      skipResearchConfirmDate = '';
      skipResearchConfirmRev = -1;
    }
    notifyListeners();
  }

  /// 严格校验是否允许静默跳过投研启动前确认弹窗：
  /// 仅当今日已勾选、未改配置、数据源非红灯（全绿或已测知情放行）、且全部参会专家模型均为 🟢 passed 时放行！
  bool canSilentSkipResearchConfirm() {
    if (!skipResearchConfirmToday) return false;
    if (skipResearchConfirmDate != chinaTodayDate()) return false;
    if (skipResearchConfirmRev != configRevision) return false;
    if (datasourceStatus == 'red') return false;
    if (datasourceStatus != 'green' && datasourceHealth['tested'] != true) return false;
    final activeParticipants = researchExperts.where((e) {
      final st = resolveExpertStatus(e);
      return st.enabled && st.moduleActive;
    }).toList();
    if (activeParticipants.isEmpty) return false;
    for (final exp in activeParticipants) {
      if (resolveExpertStatus(exp).modelStatus != 'passed') {
        return false;
      }
    }
    return true;
  }

  /// 标记模型或数据源配置发生变更，使「今日免弹窗」与 60 秒 AI 连通保鲜缓存安全失效。
  void _bumpConfigRevision() {
    configRevision += 1;
    _providerFreshPass.clear();
  }

  /// 全站统一动态模型列表（自动合并设置页已配置的全部模型网关与自定义接口）。
  List<String> get availableModelNames {
    final set = <String>{};
    for (final pr in providers) {
      final mid = '${pr['model_id'] ?? ''}'.trim();
      final n = '${pr['name'] ?? ''}'.trim();
      final label = mid.isNotEmpty ? mid : n;
      if (label.isNotEmpty) set.add(label);
    }
    if (set.isEmpty) {
      set.addAll(const ['deepseek-reasoner', 'qwen-max', 'moonshot-v1-128k', 'glm-4-plus']);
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
      await syncAllStatePreservingUi();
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
    if (activeNav == index) return;
    activeNav = index;
    notifyListeners();
  }

  /// 统一合并持久化界面与旅程偏好（保留全部未改动字段）。
  Future<void> savePreferences() async {
    try {
      await api.request('/api/v2/settings/preferences', method: 'POST', body: {
        'theme': isDark ? 'dark' : 'light',
        'pnl_scheme': pnlIntl ? 'intl' : 'cn',
        'onboarding_dismissed': onboardingDismissed,
        'journey_completed': journeyCompleted,
        'collab_mode': collabMode,
        'window_mode': isFullscreen ? 'fullscreen' : 'windowed',
      });
    } catch (_) {}
  }

  /// 关闭首启 3 步导览横幅并记住本机偏好。
  Future<void> dismissOnboarding() async {
    onboardingDismissed = true;
    notifyListeners();
    await savePreferences();
  }

  /// 全屏 / 窗口化一键切换（原生桌面窗体仅走后端原生窗体钩子并自动落盘偏好，浏览器模式驱动 Fullscreen API 并落盘）。
  Future<void> toggleWindowMode() async {
    isFullscreen = !isFullscreen;
    notifyListeners();
    bool appliedNative = isNativeWindow;
    try {
      final res = await api.request('/api/v2/system/window-mode', method: 'POST', body: {
        'fullscreen': isFullscreen,
      });
      if (res['applied_native'] == true) {
        appliedNative = true;
        isNativeWindow = true;
      }
    } catch (_) {}
    if (!appliedNative) {
      if (isFullscreen) {
        _sessionLease.requestBrowserFullscreen();
      } else {
        _sessionLease.exitBrowserFullscreen();
      }
      await savePreferences();
    }
  }

  /// 在用户点击启程手势时，如当前在浏览器模式且偏好全屏、尚未全屏，顺手拉起全屏沉浸体验。
  void enterFullscreenIfPreferred() {
    if (!isNativeWindow && isFullscreen && !_sessionLease.isBrowserFullscreen()) {
      _sessionLease.requestBrowserFullscreen();
    }
  }

  /// 推进或切换全屏旅程舞台幕次（0..4）。
  void setJourneyStage(int stage) {
    journeyStage = stage.clamp(0, 4);
    journeyActive = true;
    notifyListeners();
  }

  /// 选择协作模式（AI为主 / 人工为主）并按分支进入各自专属第 2 幕：
  /// - `ai_full` → 第 2 幕「先安排AI分工」
  /// - `manual` → 第 2 幕「配好你的本机验真考场」
  Future<void> selectCollabMode(String mode) async {
    collabMode = mode == 'manual' ? 'manual' : 'ai_full';
    journeyWalkingWizard = true;
    journeyStage = 2;
    journeyActive = true;
    notifyListeners();
    await savePreferences();
  }

  /// 主控台右上角菜单一键切换模式（AI为主模式 / 人工为主模式），原地生效并持久落盘。
  Future<void> switchCollabModeInCockpit(String mode) async {
    final next = mode == 'manual' ? 'manual' : 'ai_full';
    if (collabMode == next) return;
    collabMode = next;
    notifyListeners();
    await savePreferences();
    showToast(
      next == 'manual'
          ? '✓ 已切换为「人工为主模式」'
          : '✓ 已切换为「AI为主模式」',
    );
  }

  /// 完成旅程并平滑切入专属主控台（支持直达策略工坊自动开跑或进入总览）。
  Future<void> completeJourney({
    int targetNav = 0,
    String? labMode,
    int? archetypeIndex,
    String? symbol,
    String? hint,
    String? code,
    bool focusCode = false,
    bool autoRun = false,
  }) async {
    journeyCompleted = true;
    journeyActive = false;
    onboardingDismissed = true;
    if (targetNav == 2) {
      if (labMode != null) pendingLabMode = labMode;
      if (archetypeIndex != null) pendingLabArchetypeIndex = archetypeIndex;
      if (symbol != null && symbol.trim().isNotEmpty) pendingLabSymbol = symbol.trim();
      if (hint != null && hint.trim().isNotEmpty) pendingLabHint = hint.trim();
      if (code != null && code.trim().isNotEmpty) pendingLabCode = code;
      pendingLabFocusCode = focusCode;
      pendingLabAutoRun = autoRun;
    }
    activeNav = targetNav;
    notifyListeners();
    await savePreferences();
  }

  /// 老用户从主控台右上角或各工位条「更换员工」重新进入沉浸式引导或快速修改。
  void reopenJourney({int stage = 1}) {
    final target = stage.clamp(0, 4);
    journeyReturnNav = activeNav;
    journeyWalkingWizard = target <= 1;
    journeyStage = target;
    journeyActive = true;
    notifyListeners();
  }

  /// 当前协作模式的简短展示文案。
  String get collabModeLabel => switch (collabMode) {
        'manual' => '⌨ 人工为主模式',
        _ => '🤖 AI为主模式',
      };

  /// 跳转至「策略资产库」并精准高亮定位指定策略卡（供社区配方库与手搓卡牌联动使用）。
  void jumpToStrategyCard(String id) {
    focusStrategyId = id;
    activeNav = 3;
    notifyListeners();
  }

  /// 增强版跳转「AI 策略工坊」：统一服务「外部 AI 策略验毒」「投研报告送入工坊」与「策略卡冲刺升阶」闭环！
  void jumpToLab({
    String? symbol,
    List<String>? dataModules,
    String? strategyName,
    String? code,
    String? hint,
    String? mode,
    bool focusCode = false,
    String? toastMessage,
  }) {
    if (symbol != null && symbol.trim().isNotEmpty) pendingLabSymbol = symbol.trim();
    if (dataModules != null && dataModules.isNotEmpty) {
      pendingLabModules = List<String>.from(dataModules);
    }
    if (strategyName != null && strategyName.trim().isNotEmpty) {
      pendingLabStrategyName = strategyName.trim();
    }
    if (code != null && code.isNotEmpty) pendingLabCode = code;
    if (hint != null && hint.isNotEmpty) pendingLabHint = hint;
    if (mode != null && mode.isNotEmpty) pendingLabMode = mode;
    if (focusCode) pendingLabFocusCode = true;
    activeNav = 2;
    notifyListeners();
    if (toastMessage != null && toastMessage.trim().isNotEmpty) {
      showToast(toastMessage.trim());
    }
  }

  /// 8 大数据模块统一大白话名称字典。
  static const Map<String, String> modulePlainNames = <String, String>{
    'basic': '基础行情',
    'financial': '财报与基本面',
    'index_sector': '指数与板块',
    'capital': '主力资金与交易',
    'valuation': '估值与因子',
    'fund': '基金与 ETF',
    'research': '机构一致预期',
    'intraday': '日内分时',
  };

  /// 当前数据采集通道状态指纹（模块开关、开通权限或通道健康变化时立即改变，防止过期检验放行）。
  String get dataHubStateFingerprint {
    final mods = objects(dataHub['modules']);
    final parts = mods
        .map((m) => '${m['code']}:${m['unlocked'] == true ? 1 : 0}:${m['enabled'] == true ? 1 : 0}')
        .join('|');
    return '$dataHubState|$datasourceStatus|$marketConfigured|$parts';
  }

  /// 解析任意策略卡（运行中心或社区共享策略）实际启动运行所需的数据模块列表。
  List<String> resolveStrategyRequiredModules(JsonMap card) {
    final out = <String>[];
    void addCode(String raw) {
      final c = raw.trim().toLowerCase();
      if (modulePlainNames.containsKey(c) && !out.contains(c)) {
        out.add(c);
      }
    }

    for (final key in const ['required_modules', 'data_modules']) {
      final raw = card[key];
      if (raw is List) {
        for (final item in raw) {
          addCode('$item');
        }
      }
    }

    if (out.isEmpty) {
      final depsRaw = '${card['data_deps'] ?? ''}'.trim();
      final hay = (depsRaw.isNotEmpty
              ? depsRaw
              : '${card['name'] ?? ''} ${card['summary'] ?? ''}')
          .toLowerCase();
      bool hasWord(String pattern) =>
          RegExp('(?<![a-z0-9_])($pattern)(?![a-z0-9_])').hasMatch(hay);
      addCode('basic');
      if (hay.contains('财务') ||
          hay.contains('财报') ||
          hay.contains('基本面') ||
          hasWord('financial|roe')) {
        addCode('financial');
      }
      if (hay.contains('估值') ||
          hay.contains('市盈率') ||
          hay.contains('因子') ||
          hasWord('pe|pb|pe_ttm|pb_mrq|valuation')) {
        addCode('valuation');
      }
      if (hay.contains('资金') ||
          hay.contains('两融') ||
          hay.contains('龙虎榜') ||
          hay.contains('主力') ||
          hasWord('capital')) {
        addCode('capital');
      }
      if (hay.contains('指数') ||
          hay.contains('板块') ||
          hay.contains('行业') ||
          hasWord('index_sector')) {
        addCode('index_sector');
      }
      if (hay.contains('基金') || hasWord('etf|fund')) {
        addCode('fund');
      }
      if (hay.contains('一致预期') ||
          hay.contains('评级') ||
          hay.contains('研报') ||
          hay.contains('机构') ||
          hasWord('research')) {
        addCode('research');
      }
      if (hay.contains('分时') ||
          hay.contains('分钟') ||
          hay.contains('日内') ||
          hasWord('intraday')) {
        addCode('intraday');
      }
    }

    if (out.isEmpty) {
      out.add('basic');
    }
    return out;
  }

  /// 实时核验当前数据枢纽是否足以支撑指定策略卡启动运行。
  StrategyDataCheckResult checkStrategyRunDataSupport(JsonMap card) {
    final reqCodes = resolveStrategyRequiredModules(card);
    final rawMods = objects(dataHub['modules']);
    final modByCode = <String, JsonMap>{
      for (final m in rawMods) '${m['code'] ?? ''}'.trim().toLowerCase(): m,
    };

    final items = <StrategyDataCheckItem>[];
    final missingUnunlocked = <StrategyDataCheckItem>[];
    final disabledUnlocked = <StrategyDataCheckItem>[];

    for (final code in reqCodes) {
      final m = modByCode[code];
      final name = '${m?['name'] ?? modulePlainNames[code] ?? code}'.trim();
      final unlocked = m != null ? (m['unlocked'] == true) : (code == 'basic');
      final enabled = m != null ? (m['enabled'] == true) : (code == 'basic');
      final ready = unlocked && enabled;
      final item = StrategyDataCheckItem(
        code: code,
        name: name,
        unlocked: unlocked,
        enabled: enabled,
        ready: ready,
      );
      items.add(item);
      if (!unlocked) {
        missingUnunlocked.add(item);
      } else if (!enabled) {
        disabledUnlocked.add(item);
      }
    }

    final hubFault = dataHubState == 'fault' || datasourceStatus == 'red';
    final passed = !hubFault && missingUnunlocked.isEmpty && disabledUnlocked.isEmpty;

    final reasons = <String>[];
    if (hubFault) {
      reasons.add('数据采集通道异常');
    }
    if (missingUnunlocked.isNotEmpty) {
      reasons.add('未接通：${missingUnunlocked.map((e) => e.name).join('、')}');
    }
    if (disabledUnlocked.isNotEmpty) {
      reasons.add('已开通但未开启：${disabledUnlocked.map((e) => e.name).join('、')}');
    }

    final summary = passed
        ? '✓ 当前数据采集支撑充足（${items.length}/${items.length} 项就绪），可以启动运行'
        : '当前数据采集不足以支撑该策略运行（${reasons.join('；')}）';

    return StrategyDataCheckResult(
      passed: passed,
      fingerprint: dataHubStateFingerprint,
      items: items,
      missingUnunlocked: missingUnunlocked,
      disabledUnlocked: disabledUnlocked,
      hubFault: hubFault,
      summary: summary,
    );
  }

  /// 诊断策略工坊在研发/过关阶段是否因「数据原因」（而非纯策略逻辑）受阻或评级封顶。
  ({String title, String detail, List<String> missingModules})? diagnoseLabPassDataIssue({
    JsonMap? outcome,
    JsonMap? outerRes,
    String? errorText,
    List<String>? desiredModules,
  }) {
    final missingNames = <String>[];
    final rawMods = objects(dataHub['modules']);
    final modByCode = <String, JsonMap>{
      for (final m in rawMods) '${m['code'] ?? ''}'.trim().toLowerCase(): m,
    };

    if (desiredModules != null) {
      for (final raw in desiredModules) {
        final code = raw.trim().toLowerCase();
        if (code.isEmpty || code == 'basic') continue;
        final m = modByCode[code];
        final ready = m != null && m['unlocked'] == true && m['enabled'] == true;
        if (!ready) {
          final nm = '${m?['name'] ?? modulePlainNames[code] ?? code}';
          if (!missingNames.contains(nm)) missingNames.add(nm);
        }
      }
    }

    final src = '${outcome?['data_source'] ?? outerRes?['data_source'] ?? ''}'.trim();
    final cap = '${outcome?['cap_reason'] ?? outerRes?['cap_reason'] ?? ''}'.trim();
    final err = '${errorText ?? ''}'.trim();
    final barCnt = (outcome?['bar_count'] as num?)?.toInt() ?? (outerRes?['bar_count'] as num?)?.toInt();

    if (src == 'synthetic_demo') {
      return (
        title: '过关受阻（数据原因）：当前未拉取到真实历史行情',
        detail: '当前仅使用演示行情，系统禁止通过真行情过关校验；请前往「数据采集」接通行情或挂载本地 CSV。',
        missingModules: missingNames,
      );
    }
    if (barCnt != null && barCnt > 0 && barCnt < 120) {
      return (
        title: '过关受阻（数据原因）：历史行情天数不足（仅 $barCnt 天）',
        detail: '无法切分足够的新行情盲考区间；请换更长时间段或前往「数据采集」接通完整历史数据。',
        missingModules: missingNames,
      );
    }
    final errLow = err.toLowerCase();
    final isErrData = err.contains('行情') ||
        err.contains('数据') ||
        err.contains('未开通') ||
        err.contains('未订阅') ||
        err.contains('白名单') ||
        err.contains('历史天') ||
        errLow.contains('module_not_subscribed') ||
        errLow.contains('401') ||
        errLow.contains('403');
    if (isErrData) {
      return (
        title: '过关受阻（数据原因）：当前数据采集不足以支撑本次检验',
        detail: err,
        missingModules: missingNames,
      );
    }
    if (cap.isNotEmpty && (cap.contains('数据') || cap.contains('行情') || cap.contains('白名单') || cap.contains('演示'))) {
      return (
        title: '评级受限（数据原因）：当前数据采集未覆盖全部检验维度',
        detail: cap,
        missingModules: missingNames,
      );
    }
    if (missingNames.isNotEmpty) {
      return (
        title: '数据提示：所选策略依赖的 ${missingNames.join('、')} 尚未接通',
        detail: '当前过关先按已开启的基础行情测算；如需完整发挥策略并顺利启动运行，请前往「数据采集」开启对应数据包。',
        missingModules: missingNames,
      );
    }
    return null;
  }

  /// 从首屏或顶栏一键开启策略打造：AI为主模式进「策略模板」，人工为主模式直达「策略代码加工」。
  void startFirstStrategyJourney() {
    jumpToLab(mode: collabMode == 'manual' ? 'handcraft' : 'lego');
  }

  /// 从首屏或顶栏一键直达「粘贴外部 AI 策略代码验真」沙箱区。
  void openExternalStrategyAudit() {
    jumpToLab(mode: 'handcraft', focusCode: true);
  }

  /// 携带源码/思路跳转至「AI 策略研究室」指定模式（向后兼容快捷入口）。
  void jumpToLabWithCode({String? code, String? hint, String? mode}) {
    jumpToLab(code: code, hint: hint, mode: mode);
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
    _sessionLease.start(
      api.base,
      clientId,
      onWindowFocus: onAppWindowFocused,
      onFullscreenChange: (fs) {
        if (!isNativeWindow && isFullscreen != fs) {
          isFullscreen = fs;
          notifyListeners();
        }
      },
    );
    try {
      final data = await api.request('/api/v2/bootstrap');
      _applyBootstrap(data, preserveUiPrefs: false, preserveActiveReport: false);
      unawaited(refreshLatestBoundedJob(silent: true));
      unawaited(loadResearchHistory(currentResearchSymbol, silent: true));
      unawaited(loadConstitution(silent: true));
      unawaited(loadByodStatus(silent: true));
    } catch (_) {
      _applyOfflineFallback();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// 无刷新同步全站业务与连接状态，严格锁定内存中的 `isDark`、`pnlIntl`、`activeNav`、`currentResearchSymbol` 及当前正在阅读的 `currentReport`！
  Future<void> syncAllStatePreservingUi({bool preserveActiveReport = true}) async {
    try {
      final data = await api.request('/api/v2/bootstrap');
      _applyBootstrap(
        data,
        preserveUiPrefs: true,
        preserveActiveReport: preserveActiveReport,
      );
      notifyListeners();
    } catch (_) {}
  }

  void _applyBootstrap(
    JsonMap data, {
    bool preserveUiPrefs = false,
    bool preserveActiveReport = false,
  }) {
    final savedIsDark = isDark;
    final savedPnlIntl = pnlIntl;
    final savedActiveNav = activeNav;
    final savedResearchSym = currentResearchSymbol;
    final savedReport = Map<String, dynamic>.from(currentReport);
    final savedSyncedAt = researchSyncedAt;

    if (data['native_window'] == true) {
      isNativeWindow = true;
    }
    if (data['auth'] is JsonMap) {
      authInfo = Map<String, dynamic>.from(data['auth'] as JsonMap);
    }
    marketConfigured = data['market_configured'] == true || authInfo['authenticated'] == true;
    dataDir = '${data['data_dir'] ?? './studio_data'}';
    final prefs = data['preferences'] is JsonMap ? data['preferences'] as JsonMap : <String, dynamic>{};
    if (!preserveUiPrefs) {
      // 首次启动默认深空蓝与全屏沉浸，尊重用户已保存的主题、涨跌色、协作模式与旅程完成态
      final savedTheme = '${prefs['theme'] ?? 'dark'}';
      isDark = savedTheme != 'light';
      pnlIntl = prefs['pnl_scheme'] == 'intl';
      if (prefs['onboarding_dismissed'] == true) {
        onboardingDismissed = true;
      }
      if (prefs['journey_completed'] == true) {
        journeyCompleted = true;
      }
      final savedCollab = '${prefs['collab_mode'] ?? ''}';
      if (savedCollab == 'manual') {
        collabMode = 'manual';
      } else if (savedCollab == 'ai_full' || savedCollab == 'ai_assist') {
        collabMode = 'ai_full';
      }
      final savedWin = '${prefs['window_mode'] ?? ''}';
      if (savedWin == 'windowed') {
        isFullscreen = false;
      } else if (savedWin == 'fullscreen') {
        isFullscreen = true;
      }
    }
    overview = data['overview'] is JsonMap ? Map<String, dynamic>.from(data['overview']) : {};
    symbolPool = objects(data['symbol_pool']);
    dataHub = data['data_hub'] is JsonMap ? Map<String, dynamic>.from(data['data_hub']) : {};
    if (dataHub['byod'] is JsonMap) {
      byodStatus = Map<String, dynamic>.from(dataHub['byod'] as JsonMap);
    } else if (data['byod'] is JsonMap) {
      byodStatus = Map<String, dynamic>.from(data['byod'] as JsonMap);
    }
    if (!hubTransferring) {
      final sync = dataHub['sync'] is JsonMap ? dataHub['sync'] as JsonMap : <String, dynamic>{};
      final ds = dataHub['datasource_health'] is JsonMap ? dataHub['datasource_health'] as JsonMap : <String, dynamic>{};
      final rawState = '${sync['state'] ?? sync['status'] ?? 'idle'}';
      final isRed = rawState == 'fault' || '${ds['status'] ?? ''}' == 'red';
      dataHubState = isRed ? 'fault' : 'idle';
      dataHubError = '${sync['error_message'] ?? (isRed ? ds['detail'] ?? '' : '')}';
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
    if (preserveActiveReport && savedReport.isNotEmpty) {
      currentReport = savedReport;
      researchSyncedAt = savedSyncedAt;
    } else {
      currentReport = res['default_report'] is JsonMap ? Map<String, dynamic>.from(res['default_report']) : {};
    }
    if (preserveUiPrefs) {
      isDark = savedIsDark;
      pnlIntl = savedPnlIntl;
      activeNav = savedActiveNav;
      currentResearchSymbol = savedResearchSym;
    }
    researchInPool = symbolPool.any((s) => s['symbol'] == currentResearchSymbol);
    final set = data['settings'] is JsonMap ? data['settings'] as JsonMap : <String, dynamic>{};
    final rawStorageLabel = '${set['secret_storage_label'] ?? ''}'.trim();
    if (rawStorageLabel.isNotEmpty) {
      secretStorageLabel = rawStorageLabel;
    }
    providers = objects(set['providers']);
    roleRoutes = set['role_routes'] is JsonMap ? Map<String, dynamic>.from(set['role_routes']) : {};
    workshopPersonas = set['workshop_personas'] is JsonMap
        ? Map<String, dynamic>.from(set['workshop_personas'])
        : _defaultWorkshopPersonasMap();
    personaCatalog = set['persona_catalog'] is JsonMap
        ? Map<String, dynamic>.from(set['persona_catalog'])
        : _defaultPersonaCatalogMap();
    marketProfiles = objects(set['market_profiles']);
    if (set['webhook'] is JsonMap) {
      webhookConfig = Map<String, dynamic>.from(set['webhook'] as JsonMap);
    }
    if (data['constitution'] is JsonMap) {
      _applyConstitutionPayload(data['constitution'] as JsonMap);
    } else if (risk['constitution'] is JsonMap) {
      _applyConstitutionPayload(risk['constitution'] as JsonMap);
    }
    if (data['community'] is JsonMap) {
      final comm = data['community'] as JsonMap;
      communityMeta = Map<String, dynamic>.from(comm);
      communityCards = objects(comm['items']);
    }
  }

  void _applyConstitutionPayload(JsonMap raw) {
    final payload = raw['constitution'] is JsonMap
        ? Map<String, dynamic>.from(raw['constitution'] as JsonMap)
        : Map<String, dynamic>.from(raw);
    final merged = Map<String, dynamic>.from(constitution);
    for (final entry in payload.entries) {
      merged[entry.key] = entry.value;
    }
    merged['blacklist'] = objects(payload['blacklist'] ?? merged['blacklist']);
    merged['rules'] = objects(payload['rules'] ?? payload['constitution_rules'] ?? merged['rules']);
    final rawStyles = payload['preferred_styles'] ?? payload['style_tags'];
    if (rawStyles is List) {
      final styles = rawStyles.map((e) => '$e').toList();
      merged['preferred_styles'] = styles;
      merged['style_tags'] = styles;
    }
    if (payload['ban_st'] is bool) {
      merged['forbid_st'] = payload['ban_st'];
    } else if (payload['forbid_st'] is bool) {
      merged['ban_st'] = payload['forbid_st'];
    }
    if (payload['ban_bse'] is bool) {
      merged['forbid_bse'] = payload['ban_bse'];
      merged['forbid_beijing'] = payload['ban_bse'];
    } else if (payload['forbid_beijing'] is bool && payload['forbid_bse'] == null) {
      merged['forbid_bse'] = payload['forbid_beijing'];
    }
    if (payload['ban_new_ipo_days'] is num) {
      final on = (payload['ban_new_ipo_days'] as num) > 0;
      merged['forbid_sub_new_60d'] = on;
      merged['forbid_sub_new'] = on;
    } else if (payload['forbid_sub_new'] is bool && payload['forbid_sub_new_60d'] == null) {
      merged['forbid_sub_new_60d'] = payload['forbid_sub_new'];
    }
    constitution = merged;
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
        {'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'free_included': true, 'tier_label': '免费版含', 'price_hint': '免费版含 · 公开白名单免 Key', 'unlocked': true, 'enabled': true, 'desc': '显式前/后/不复权日线、证券基础资料、停复牌与交易日历'},
        {'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '资产负债/利润/现金流三表与公告披露日 PIT 无前视对齐'},
        {'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '宽基指数历史成分权重、申万 SW2021 行业与概念板块'},
        {'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码'},
        {'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': 'PE-TTM / PB / PS / 股息率历史分位与波动率风格因子'},
        {'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '公募基金与场内 ETF 净值、份额、折溢价及重仓明细'},
        {'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '卖方一致预期、盈利预测与机构调研纪要'},
        {'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '分钟级价格快照与日内成交量额，支持日内风控监控'},
      ],
      'channels': [
        {'id': 'c_basic', 'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'rate': '27 接口', 'status': 'idle', 'unlocked': true, 'enabled': true, 'free_included': true, 'sub': '免费版已接通 · 待命'},
        {'id': 'c_financial', 'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'rate': '41 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_index_sector', 'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'rate': '35 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_capital', 'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'rate': '14 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_valuation', 'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'rate': '12 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_fund', 'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'rate': '50 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_research', 'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'rate': '10 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
        {'id': 'c_intraday', 'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'rate': '8 接口', 'status': 'locked', 'unlocked': false, 'enabled': false, 'free_included': false, 'sub': '未开通 · 按需订阅解锁（实时资费见官网）'},
      ],
    };
    symbolPool = [
      {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHE:300750', 'name': '宁德时代', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHE:002594', 'name': '比亚迪', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHG:601318', 'name': '中国平安', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHG:600036', 'name': '招商银行', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHG:688981', 'name': '中芯国际', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHG:600276', 'name': '恒瑞医药', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
      {'symbol': 'XSHE:300059', 'name': '东方财富', 'category': '公开白名单', 'source': 'research', 'price': '—', 'chg': '—', 'is_neg': false, 'in_pool': true},
    ];
    researchExperts = [
      {'id': 'e_tech', 'name': '走势看盘员', 'role_desc': '看近期涨跌趋势、成交活跃度和抗跌能力', 'model': '', 'enabled': true, 'required_module': 'basic', 'module_name': '基础行情', 'module_unlocked': true, 'module_enabled': true, 'awake': true},
      {'id': 'e_fin', 'name': '财报体检排雷员', 'role_desc': '查公司赚钱真假、欠债多少，避开业绩暴雷', 'model': '', 'enabled': true, 'required_module': 'financial', 'module_name': '财务与基本面', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_val', 'name': '股价贵不贵评估员', 'role_desc': '对比历史价位，判断现在买是偏便宜还是偏贵', 'model': '', 'enabled': true, 'required_module': 'valuation', 'module_name': '估值与因子', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_cap', 'name': '主力资金盯盘员', 'role_desc': '看主力资金进出方向、两融借钱买多不多', 'model': '', 'enabled': true, 'required_module': 'capital', 'module_name': '资金与交易', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
      {'id': 'e_res', 'name': '机构看法汇总员', 'role_desc': '汇总各家券商最新看法，拆解看涨看跌理由', 'model': '', 'enabled': true, 'required_module': 'research', 'module_name': '一致预期与评级', 'module_unlocked': false, 'module_enabled': false, 'awake': false},
    ];
    customGates = [
      {'id': 'g_ast', 'name': '代码防毒与不作弊', 'metric': 'ast', 'op': 'pass', 'threshold': 0.0, 'enabled': true, 'locked': true},
      {'id': 'g_sharpe', 'name': '新行情考得稳不稳', 'metric': 'oos_sharpe', 'op': '>=', 'threshold': 1.1, 'enabled': true, 'locked': false},
      {'id': 'g_dd', 'name': '最惨亏多少守住线', 'metric': 'max_dd', 'op': '<=', 'threshold': 12.0, 'enabled': true, 'locked': false},
      {'id': 'g_slip', 'name': '扣完手续费还能赚', 'metric': 'slippage_cagr', 'op': '>=', 'threshold': 8.0, 'enabled': true, 'locked': false},
      {'id': 'g_corr', 'name': '不跟老策略撞车', 'metric': 'corr', 'op': '<=', 'threshold': 0.45, 'enabled': true, 'locked': false},
      {'id': 'g_dsr', 'name': '防凑巧蒙对考分', 'metric': 'dsr_prob', 'op': '>=', 'threshold': 0.55, 'enabled': true, 'locked': false},
    ];
  }

  Future<void> setTheme(bool dark) async {
    isDark = dark;
    notifyListeners();
    await savePreferences();
  }

  Future<void> setPnlScheme(bool intl) async {
    pnlIntl = intl;
    notifyListeners();
    await savePreferences();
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

  /// 官方 6 道基准闸门标准副本（统一大白话命名，供一键恢复默认与 SSS 公平性核验使用）。
  static List<JsonMap> defaultBaselineGates() => [
        {'id': 'g_ast', 'name': '代码防毒与不作弊', 'metric': 'ast', 'op': 'pass', 'threshold': 0.0, 'enabled': true, 'locked': true},
        {'id': 'g_sharpe', 'name': '新行情考得稳不稳', 'metric': 'oos_sharpe', 'op': '>=', 'threshold': 1.1, 'enabled': true, 'locked': false},
        {'id': 'g_dd', 'name': '最惨亏多少守住线', 'metric': 'max_dd', 'op': '<=', 'threshold': 12.0, 'enabled': true, 'locked': false},
        {'id': 'g_slip', 'name': '扣完手续费还能赚', 'metric': 'slippage_cagr', 'op': '>=', 'threshold': 8.0, 'enabled': true, 'locked': false},
        {'id': 'g_corr', 'name': '不跟老策略撞车', 'metric': 'corr', 'op': '<=', 'threshold': 0.45, 'enabled': true, 'locked': false},
        {'id': 'g_dsr', 'name': '防凑巧蒙对考分', 'metric': 'dsr_prob', 'op': '>=', 'threshold': 0.55, 'enabled': true, 'locked': false},
      ];

  /// 确保 customGates 已初始化，避免空表导致边界判断失效。
  List<JsonMap> ensureGatesInitialized() {
    if (customGates.isEmpty) {
      customGates = defaultBaselineGates();
    }
    return customGates;
  }

  /// 实时判定当前闸门配置是否具备冲刺 S / SS / SSS 级卡牌的公平性资格（拆除/敞开/放宽官方基准闸门最高封顶 A 级！）。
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
          reason: '已拆除官方基准闸门「${base['name']}」，公平性封顶最高 A 级（恢复默认可重开 S / SS / SSS 资格）',
          isModifiedFromDefault: true,
        );
      }
      final isLocked = base['locked'] == true;
      final isEnabled = matched['enabled'] != false;
      if (!isLocked && !isEnabled) {
        return (
          sssEligible: false,
          reason: '已将官方基准闸门「${base['name']}」设为大门敞开，公平性封顶最高 A 级（恢复默认可重开 S / SS / SSS 资格）',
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
          reason: '放宽了官方基准闸门「${base['name']}」阈值，公平性封顶最高 A 级（恢复默认可重开 S / SS / SSS 资格）',
          isModifiedFromDefault: true,
        );
      }
      if (op == '<=' && curTh - 1e-6 > baseTh) {
        return (
          sssEligible: false,
          reason: '放宽了官方基准闸门「${base['name']}」阈值，公平性封顶最高 A 级（恢复默认可重开 S / SS / SSS 资格）',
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
            : '🔓 已将「${g['name']}」设为大门敞开并落盘 · 公平性规则生效：当前考场最高仅封顶 A 级',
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
          : '已拆除官方闸门「$removedName」· 公平性封顶最高 A 级（随时可一键恢复默认重开 S / SS / SSS 资格）',
    );
  }

  /// 一键恢复全部 6 道官方标准闭合闸门（同步落盘 SQLite 并重开 S / SS / SSS 级冲刺资格）。
  void resetDefaultGates() {
    customGates = defaultBaselineGates();
    notifyListeners();
    unawaited(api.request('/api/v2/lab/gates/reset', method: 'POST').catchError((_) => <String, dynamic>{}));
    showToast('✓ 已一键恢复并保存 6 道官方标准闸门（全闭合 · 重新解锁 S / SS / SSS 级冲刺资格）');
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

  /// 我的自选股全集（包含我的股票池，也包含「先加自选不进池」的观察标的）。
  List<JsonMap> get watchlistSymbols => symbolPool;

  /// 我的股票池子集（仅含 `in_pool == true` 的确认标的，联动总览「我的股票池」与策略执行）。
  List<JsonMap> get stockPoolSymbols => symbolPool.where((e) => e['in_pool'] != false).toList();

  bool isInWatchlist(String symbol) => symbolPool.any((e) => '${e['symbol']}' == symbol);

  bool isInStockPool(String symbol) =>
      symbolPool.any((e) => '${e['symbol']}' == symbol && e['in_pool'] != false);

  Future<void> addSymbol(
    String symbol,
    String name, {
    String category = '自选标的',
    String source = 'manual',
    bool inPool = true,
  }) async {
    try {
      final res = await api.request('/api/v2/symbol-pool', method: 'POST', body: {
        'symbol': symbol,
        'name': name,
        'category': category,
        'source': source,
        'in_pool': inPool,
      });
      symbolPool = objects(res['items']);
      researchInPool = isInStockPool(currentResearchSymbol);
      notifyListeners();
      showToast(
        inPool ? '已将 $name（$symbol）加入我的股票池' : '已将 $name（$symbol）加入我的自选股',
      );
    } catch (e) {
      showToast('$e');
    }
  }

  /// 仅移出「我的股票池」，保留在「我的自选股」中。
  Future<void> removeFromStockPool(String symbol, {String? name}) async {
    final existing = symbolPool.where((e) => '${e['symbol']}' == symbol).firstOrNull;
    final resolvedName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : '${existing?['name'] ?? symbol}';
    final resolvedCat = '${existing?['category'] ?? '自选标的'}';
    final resolvedSrc = '${existing?['source'] ?? 'research'}';
    try {
      final res = await api.request('/api/v2/symbol-pool', method: 'POST', body: {
        'symbol': symbol,
        'name': resolvedName,
        'category': resolvedCat,
        'source': resolvedSrc,
        'in_pool': false,
      });
      symbolPool = objects(res['items']);
      researchInPool = isInStockPool(currentResearchSymbol);
      notifyListeners();
      showToast('已将 $resolvedName（$symbol）从我的股票池删除');
    } catch (e) {
      showToast('$e');
    }
  }

  /// 从「我的自选股」彻底删除（若同时在股票池中也同步移出）。
  Future<void> removeSymbol(String symbol) async {
    try {
      final res = await api.request('/api/v2/symbol-pool/${Uri.encodeComponent(symbol)}', method: 'DELETE');
      symbolPool = objects(res['items']);
      researchInPool = isInStockPool(currentResearchSymbol);
      notifyListeners();
      showToast('已从我的自选股删除 $symbol');
    } catch (e) {
      showToast('$e');
    }
  }

  /// 一键批量刷新全局标的池全员最新价格与涨跌幅（遵循北京时间盘前/盘中/盘后分时段规则）。
  Future<void> refreshSymbolPoolQuotes({bool silent = false}) async {
    if (refreshingQuotes) return;
    refreshingQuotes = true;
    notifyListeners();
    try {
      final res = await api.request('/api/v2/symbol-pool/refresh-quotes', method: 'POST');
      if (res['items'] is List) {
        symbolPool = objects(res['items']);
      }
      lastPoolQuoteMeta = <String, dynamic>{
        'market_session': '${res['market_session'] ?? ''}',
        'price_basis': '${res['price_basis'] ?? ''}',
        'price_as_of': '${res['price_as_of'] ?? ''}',
        'updated_count': (res['updated_count'] as num?)?.toInt() ?? symbolPool.length,
      };
      researchInPool = symbolPool.any((s) => s['symbol'] == currentResearchSymbol);
      if (!silent) {
        final cnt = lastPoolQuoteMeta['updated_count'] ?? symbolPool.length;
        final asOf = '${res['price_as_of'] ?? ''}'.trim();
        showToast('✓ 已批量刷新全池 $cnt 只标的最新行情${asOf.isNotEmpty ? '（$asOf）' : ''}');
      }
    } catch (e) {
      if (!silent) {
        if (!tryInterceptUpgradeError(e, onResume: () => refreshSymbolPoolQuotes(silent: silent))) {
          showToast('刷新全池行情失败：$e');
        }
      }
    } finally {
      refreshingQuotes = false;
      notifyListeners();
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
      // 保留至少 900ms 真实流动视觉反馈，避免极快响应一闪而过
      final remain = 900 - sw.elapsedMilliseconds;
      if (remain > 0) {
        await Future<void>.delayed(Duration(milliseconds: remain));
      }
      if (res['modules'] is List) {
        dataHub = Map<String, dynamic>.from(res);
      } else {
        dataHub['sync'] = res;
      }
      final syncObj = dataHub['sync'] is JsonMap ? dataHub['sync'] as JsonMap : res;
      final dsObj = dataHub['datasource_health'] is JsonMap ? dataHub['datasource_health'] as JsonMap : const <String, dynamic>{};
      final isFault = syncObj['state'] == 'fault' ||
          syncObj['status'] == 'fault' ||
          syncObj['live_online'] == false ||
          dsObj['status'] == 'red';
      if (isFault) {
        dataHubState = 'fault';
        dataHubError = '${syncObj['error_message'] ?? dsObj['detail'] ?? 'SparkData 数据传输异常，已切换本地快照保护'}';
        failedHubModules = (syncObj['failed_modules'] as List?)?.map((e) => '$e').toList() ?? [];
        showToast('✕ 数据传输故障：$dataHubError');
      } else {
        dataHubState = 'idle';
        dataHubError = '';
        failedHubModules = [];
        unawaited(refreshSymbolPoolQuotes(silent: true));
        await syncAllStatePreservingUi();
        final mods = objects(dataHub['modules']);
        final totalCnt = mods.isEmpty ? 8 : mods.length;
        final unlockedCnt = mods.where((m) => m['unlocked'] == true).length;
        final enabledCnt = mods.where((m) => m['unlocked'] == true && m['enabled'] == true).length;
        final totalOps = (dataHub['total_ops'] as num?)?.toInt() ?? 197;
        final lat = syncObj['latency_ms'] ?? res['latency_ms'];
        if (unlockedCnt >= totalCnt && totalCnt >= 8) {
          showToast('✓ 连通测试通过：全部 $enabledCnt/$totalCnt 个数据模块（共 $totalOps 接口）已自动接通（${lat}ms）');
        } else if (isMarketAuthenticated && unlockedCnt > 1) {
          showToast('✓ 连通测试通过：已自动接通 $enabledCnt/$totalCnt 个已开通数据模块（${lat}ms）');
        } else {
          showToast('✓ 传输完成并转入静默待命（${lat}ms · 已通 $enabledCnt/$totalCnt 路 · 采集 ${syncObj['live_rows'] ?? res['live_rows']} 条样本）');
        }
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

  /// 底部 SparkData 全维能力矩阵专属控制动作：增删左侧已采集模块，点亮后触发真实同步；
  /// 未开通模块会触发结构化订阅引导弹窗，买完切回自动点亮并继续同步。
  Future<void> toggleDataHubModule(String code, bool enable, {String? moduleNameFallback}) async {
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
      Future<void> resumeFn() async {
        final alreadyEnabled = objects(dataHub['modules'])
            .any((m) => '${m['code']}' == code && m['unlocked'] == true && m['enabled'] == true);
        if (enable && alreadyEnabled) {
          await syncDataHub();
        } else {
          await toggleDataHubModule(code, enable, moduleNameFallback: moduleNameFallback);
        }
      }

      if (tryInterceptUpgradeError(e, onResume: resumeFn)) {
        return;
      }
      // 离线/单测兜底：若目标模块在前端已知未解锁，仍弹出统一登录/订阅弹窗
      final targetMod = objects(dataHub['modules']).where((m) => '${m['code']}' == code).firstOrNull;
      if (enable && targetMod != null && targetMod['unlocked'] != true) {
        openModuleUpgradePrompt(
          code,
          moduleNameFallback ?? '${targetMod['name'] ?? code}',
          onResume: resumeFn,
        );
        return;
      }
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
        'prompt_dna': compilePromptDna(promptDna),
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
      if (!tryInterceptUpgradeError(e)) {
        showToast('研发步进失败：$e');
      }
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
      if (res['upgrade_prompt'] is JsonMap) {
        presentUpgradePrompt(
          Map<String, dynamic>.from(res['upgrade_prompt'] as JsonMap),
          onResume: () async {
            await runBacktest(
              symbol: symbol,
              strategyKind: strategyKind,
              code: code,
              lookback: lookback,
              stopLoss: stopLoss,
              slippageBps: slippageBps,
              trialCount: trialCount,
              dataModules: dataModules,
              timeframe: timeframe,
              stressPreset: stressPreset,
              startDate: startDate,
              endDate: endDate,
              silentToast: silentToast,
            );
          },
        );
      } else if (!silentToast) {
        final passed = res['all_gates_passed'] == true;
        showToast(passed
            ? '✓ 全闸通过！评级 ${res['suggested_tier']}（年化 ${res['cagr_pct']}% · 回撤 ${res['max_drawdown_pct']}%）'
            : '回测完成：建议检查未通过闸门或 AST 审计提示');
      }
      return res;
    } catch (e) {
      if (!tryInterceptUpgradeError(
        e,
        onResume: () async {
          await runBacktest(
            symbol: symbol,
            strategyKind: strategyKind,
            code: code,
            lookback: lookback,
            stopLoss: stopLoss,
            slippageBps: slippageBps,
            trialCount: trialCount,
            dataModules: dataModules,
            timeframe: timeframe,
            stressPreset: stressPreset,
            startDate: startDate,
            endDate: endDate,
            silentToast: silentToast,
          );
        },
      )) {
        showToast('$e');
      }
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
    final ds = '${bt['data_source'] ?? ''}';
    final eng = '${bt['signal_engine'] ?? ''}';
    if (bt['can_mint'] == false ||
        ds == 'synthetic_demo' ||
        eng == 'python_missing' ||
        eng == 'python_sandbox_error' ||
        bt['lookahead_clean'] == false) {
      final reason = '${bt['cap_reason'] ?? bt['error_message'] ?? '当前回测结果属于离线合成数据或未通过沙箱因果校验，已禁止铸卡'}';
      showToast('拦截铸卡：$reason');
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
      final compiledDna = compilePromptDna(promptDna);
      final res = await api.request('/api/v2/lab/forge', method: 'POST', body: {
        'name': name,
        'prompt_dna': compiledDna,
        'models': models,
        'code': code,
        'data_deps': dataDeps,
        'market_scope': marketScope,
        'tier': bt['suggested_tier'] ?? 'B',
        'cagr': bt['cagr_pct'] ?? 0.0,
        'oos_sharpe': bt['oos_sharpe'] ?? 0.0,
        'max_dd': bt['max_drawdown_pct'] ?? 0.0,
        'corr': bt['corr_estimate'] ?? 0.0,
        'gates_label': gatesLabel,
        'params': bt['param_count'] ?? 3,
        'custom_gates': customGates,
        if (bt['evidence_level'] != null) 'evidence_level': bt['evidence_level'],
        if (bt['bar_count'] != null) 'bar_count': bt['bar_count'],
        if (bt['date_range'] != null) 'date_range': bt['date_range'],
        if (bt['server_trial_count'] != null) 'server_trial_count': bt['server_trial_count'],
        if (bt['cap_reason'] != null) 'cap_reason': bt['cap_reason'],
        if (bt['annual_returns'] is List) 'annual_returns': bt['annual_returns'],
        if (bt['curve'] is List)
          'spark_points': objects(bt['curve']).map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList(),
      });
      strategies = objects(res['strategies']);
      final actualTier = '${res['tier'] ?? 'B'}';
      await _refreshBootstrapSoft();
      if (!silentToast) {
        showToast('✦ 服务端沙箱证据验印通过！「$name」已按实测证据定级为 $actualTier 级并入库');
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
      showToast('🗑 策略卡已从运行中心永久删除');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<bool> renameStrategy(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      showToast('策略名称不能为空');
      return false;
    }
    try {
      final res = await api.request(
        '/api/v2/strategies/${Uri.encodeComponent(id)}/rename',
        method: 'POST',
        body: {'name': trimmed},
      );
      if (res['strategies'] is List) {
        strategies = objects(res['strategies']);
      }
      await _refreshBootstrapSoft();
      showToast('✓ 策略已重命名为「$trimmed」');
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
      if (res['upgrade_prompt'] is JsonMap) {
        presentUpgradePrompt(
          Map<String, dynamic>.from(res['upgrade_prompt'] as JsonMap),
          onResume: () async {
            await runLabAblation(
              symbol: symbol,
              code: code,
              strategyKind: strategyKind,
              lookback: lookback,
              stopLoss: stopLoss,
              compareModule: compareModule,
            );
          },
        );
      }
      return res;
    } catch (e) {
      if (!tryInterceptUpgradeError(e)) {
        showToast('原料消融对比失败：$e');
      }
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
      showToast('🌐 多标的轮动新卡「${res['evaluated_name'] ?? cardName}」已通过检验并存入运行中心');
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
      showToast('🧬 合并新卡「${res['fused_name'] ?? name}」已通过检验并存入运行中心');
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
    if (res['upgrade_prompt'] is JsonMap) {
      presentUpgradePrompt(
        Map<String, dynamic>.from(res['upgrade_prompt'] as JsonMap),
        onResume: () async {
          await evaluateHandcraftStrict(
            name: name,
            symbol: symbol,
            code: code,
            lookback: lookback,
            stopLoss: stopLoss,
            slippageBps: slippageBps,
            dataModules: dataModules,
            commit: commit,
          );
        },
      );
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
      await syncAllStatePreservingUi();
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
        showToast('✓ 该社区共享策略已在您的运行中心中');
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

  Future<void> selectRiskGear(String gearId, {bool silentToast = false}) async {
    try {
      final res = await api.request('/api/v2/risk/gear', method: 'POST', body: {'gear_id': gearId});
      risk['active_gear'] = res['active_gear'];
      await _refreshBootstrapSoft();
      if (!silentToast) {
        showToast('风控档位已切换为：${res['active_gear']?['name'] ?? gearId}');
      }
    } catch (e) {
      if (!silentToast) showToast('$e');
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
      await syncAllStatePreservingUi();
      showToast('已新增 DIY 风控防线「$name」');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> toggleRiskModule(String id) async {
    try {
      final res = await api.request('/api/v2/risk/modules/$id/toggle', method: 'POST');
      risk['modules'] = res['modules'];
      await syncAllStatePreservingUi();
      showToast('风控防线启停状态已更新');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> deleteRiskModule(String id) async {
    try {
      final res = await api.request('/api/v2/risk/modules/$id', method: 'DELETE');
      risk['modules'] = res['modules'];
      await syncAllStatePreservingUi();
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
      final summary = '${res['summary'] ?? '已按活跃策略权重完成一笔模拟盘整手调仓'}';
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
      execution['cash_yuan'] = res['cash_yuan'] ?? 1000000.0;
      execution['total_equity_yuan'] = res['total_equity_yuan'] ?? 1000000.0;
      overview['shadow_equity'] = res['total_equity_yuan'] ?? 1000000.0;
      overview['shadow_total_return_pct'] = 0.0;
      unawaited(_refreshBootstrapSoft());
      notifyListeners();
      showToast('✓ ${res['summary'] ?? '已重置为空白 ¥1,000,000 模拟盘账本'}');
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

  /// 本机离线导入券商 CSV 交割单并与影子盘订单执行滑点/费用偏差对账（支持示例隔离，示例不污染真实归因表）。
  Future<JsonMap?> reconcileBrokerCsv(String csvText, {bool isDemo = false}) async {
    final trimmed = csvText.trim();
    if (trimmed.isEmpty) {
      showToast('请先粘贴或选择有效的券商交割单 CSV 内容后再执行对账');
      return null;
    }
    try {
      final res = await api.request('/api/v2/ledger/reconcile/import', method: 'POST', body: {
        'csv_text': trimmed,
        'is_demo': isDemo,
        'demo_only': isDemo,
      });
      if (res['report'] is JsonMap) {
        final report = Map<String, dynamic>.from(res['report'] as JsonMap);
        if (isDemo) {
          report['is_demo'] = true;
        }
        latestBrokerReconcile = report;
        if (!isDemo) {
          unawaited(_refreshBootstrapSoft());
        }
        notifyListeners();
        final rate = latestBrokerReconcile!['match_rate_pct'] ?? 0;
        final slip = latestBrokerReconcile!['avg_slippage_bps'] ?? 0;
        showToast(
          isDemo
              ? '✓ 示例对账演示完成（匹配率 $rate% · 平均滑点 $slip bps · 未写入你的真实归因日志）'
              : '✓ 交割单偏差对账完成（匹配率 $rate% · 平均滑点 $slip bps · 已沉淀归因日志）',
        );
        return latestBrokerReconcile;
      }
      return null;
    } catch (e) {
      showToast('交割单对账失败：$e');
      return null;
    }
  }

  // ==================== 支柱 ①：我的个人交易宪法（Constitution） ====================

  Future<void> loadConstitution({bool silent = false}) async {
    try {
      final res = await api.request('/api/v2/constitution');
      _applyConstitutionPayload(res);
      notifyListeners();
    } catch (e) {
      if (!silent) showToast('读取交易宪法失败：$e');
    }
  }

  Future<bool> saveConstitution(JsonMap patch, {bool silentToast = false}) async {
    final prev = Map<String, dynamic>.from(constitution);
    final next = Map<String, dynamic>.from(constitution)..addAll(patch);
    if (patch.containsKey('forbid_st') && !patch.containsKey('ban_st')) {
      next['ban_st'] = patch['forbid_st'] == true;
    }
    if (patch.containsKey('forbid_bse') && !patch.containsKey('ban_bse')) {
      next['ban_bse'] = patch['forbid_bse'] == true;
    }
    if (patch.containsKey('forbid_sub_new_60d') && !patch.containsKey('ban_new_ipo_days')) {
      next['ban_new_ipo_days'] = patch['forbid_sub_new_60d'] == true ? 60 : 0;
    }
    if (patch.containsKey('style_tags') && !patch.containsKey('preferred_styles')) {
      next['preferred_styles'] = patch['style_tags'];
    }
    next['forbid_beijing'] = next['ban_bse'] == true || next['forbid_bse'] == true;
    next['forbid_sub_new'] = next['forbid_sub_new_60d'] != false;
    try {
      final res = await api.request('/api/v2/constitution', method: 'PUT', body: next);
      _applyConstitutionPayload(res);
      notifyListeners();
      if (!silentToast) {
        showToast('✓ 个人交易宪法已保存并全局生效（AI 策略生成与回测风控已同步硬约束）');
      }
      return true;
    } catch (e) {
      constitution = prev;
      notifyListeners();
      if (!silentToast) {
        showToast('保存个人交易宪法失败（未生效）：$e', tone: 'error');
      }
      return false;
    }
  }

  Future<bool> addConstitutionBlacklist({
    required String symbol,
    required String name,
    String reason = '',
  }) async {
    final normSym = stockSymbol(symbol);
    if (normSym.isEmpty) {
      showToast('请输入有效的禁买标的代码', tone: 'error');
      return false;
    }
    final cleanName = name.trim().isEmpty ? normSym : name.trim();
    final cleanReason = reason.trim().isEmpty ? '个人能力圈回避' : reason.trim();
    try {
      final res = await api.request('/api/v2/constitution/blacklist', method: 'POST', body: {
        'symbol': normSym,
        'name': cleanName,
        'reason': cleanReason,
      });
      _applyConstitutionPayload(res);
      notifyListeners();
      showToast('✓ 已将 $cleanName（$normSym）加入个人交易宪法禁买黑名单');
      return true;
    } catch (e) {
      showToast('添加禁买黑名单失败：$e', tone: 'error');
      return false;
    }
  }

  Future<void> removeConstitutionBlacklist(String symbol) async {
    final prev = Map<String, dynamic>.from(constitution);
    final list = List<JsonMap>.from(objects(constitution['blacklist']))
      ..removeWhere((b) => '${b['symbol']}' == symbol);
    constitution = {...constitution, 'blacklist': list};
    notifyListeners();
    try {
      final res = await api.request(
        '/api/v2/constitution/blacklist/${Uri.encodeComponent(symbol)}',
        method: 'DELETE',
      );
      _applyConstitutionPayload(res);
      notifyListeners();
      showToast('已从禁买黑名单移除 $symbol');
    } catch (e) {
      constitution = prev;
      notifyListeners();
      showToast('移除禁买黑名单失败：$e', tone: 'error');
    }
  }

  Future<({bool ok, String warning, String error})> addConstitutionRuleChecked(
    String ruleText, {
    String source = '手动立规',
  }) async {
    final clean = ruleText.trim();
    if (clean.isEmpty) {
      return (ok: false, warning: '', error: '请先写一句你想遵守的交易家规');
    }
    try {
      final res = await api.request('/api/v2/constitution/rules', method: 'POST', body: {
        'text': clean,
        'rule_text': clean,
        'content': clean,
        'source': source,
        'enabled': true,
      });
      _applyConstitutionPayload(res);
      notifyListeners();
      final warn = '${res['conflict_warning'] ?? ''}'.trim();
      if (warn.isNotEmpty) {
        showToast('⚠ 已记录家规（$warn）');
      } else {
        showToast('✓ 已写入你的交易家规（由 AI 写策略与复盘时遵守）');
      }
      return (ok: true, warning: warn, error: '');
    } catch (e) {
      final msg = '$e'.replaceFirst('Exception: ', '');
      showToast('已拦截：$msg', tone: 'error');
      return (ok: false, warning: '', error: msg);
    }
  }

  Future<bool> addConstitutionRule(
    String ruleText, {
    String source = '手动立规',
  }) async {
    final r = await addConstitutionRuleChecked(ruleText, source: source);
    return r.ok;
  }

  Future<void> toggleConstitutionRule(String ruleId, bool enabled) async {
    final prev = Map<String, dynamic>.from(constitution);
    final rules = List<JsonMap>.from(objects(constitution['rules']));
    for (var i = 0; i < rules.length; i++) {
      if ('${rules[i]['id']}' == ruleId) {
        rules[i] = {...rules[i], 'enabled': enabled};
        break;
      }
    }
    constitution = {...constitution, 'rules': rules};
    notifyListeners();
    try {
      final res = await api.request(
        '/api/v2/constitution/rules/${Uri.encodeComponent(ruleId)}/toggle',
        method: 'POST',
        body: {'id': ruleId, 'enabled': enabled},
      );
      _applyConstitutionPayload(res);
      notifyListeners();
      showToast(enabled ? '✓ 已启用该条个人交易铁律' : '已暂停该条个人交易铁律');
    } catch (e) {
      constitution = prev;
      notifyListeners();
      showToast('切换交易铁律状态失败：$e', tone: 'error');
    }
  }

  Future<void> deleteConstitutionRule(String ruleId) async {
    final prev = Map<String, dynamic>.from(constitution);
    final rules = List<JsonMap>.from(objects(constitution['rules']))
      ..removeWhere((r) => '${r['id']}' == ruleId);
    constitution = {...constitution, 'rules': rules};
    notifyListeners();
    try {
      final res = await api.request(
        '/api/v2/constitution/rules/${Uri.encodeComponent(ruleId)}',
        method: 'DELETE',
      );
      _applyConstitutionPayload(res);
      notifyListeners();
      showToast('已从个人交易宪法移除该条规则');
    } catch (e) {
      constitution = prev;
      notifyListeners();
      showToast('移除个人交易铁律失败：$e', tone: 'error');
    }
  }

  Future<String> previewCompiledConstitutionPrompt({String? template}) async {
    final sampleTemplate = (template != null && template.trim().isNotEmpty)
        ? template.trim()
        : '你是一名严格恪守用户个人交易宪法的确定性 A 股量化策略工程师。\n'
            '【生效市场规则】{{市场规则}}\n'
            '【账户风控红线】{{风控红线}}\n'
            '【完整个人交易宪法硬约束】{{交易宪法}}\n'
            '所有生成的策略信号与仓位建议必须 100% 满足上述宪法边界，严禁触碰禁买黑名单，严禁引入未来函数。';
    try {
      final res = await api.request('/api/v2/constitution/compile-preview', method: 'POST', body: {
        'template': sampleTemplate,
        'prompt': sampleTemplate,
      });
      final compiled = '${res['compiled_prompt'] ?? res['system_prompt'] ?? res['preview'] ?? res['prompt'] ?? ''}'.trim();
      if (compiled.isNotEmpty) return compiled;
    } catch (_) {}
    return compilePromptDna(sampleTemplate);
  }

  // ==================== BYOD：本地自有 CSV / Parquet 行情适配器 ====================

  Future<void> loadByodStatus({bool silent = false}) async {
    try {
      final res = await api.request('/api/v2/data-hub/byod');
      byodStatus = res['byod'] is JsonMap
          ? Map<String, dynamic>.from(res['byod'] as JsonMap)
          : Map<String, dynamic>.from(res);
      notifyListeners();
    } catch (e) {
      if (!silent) showToast('读取本地自有行情状态失败：$e');
    }
  }

  Future<bool> configureByodDirectory(String directoryPath) async {
    final clean = directoryPath.trim();
    if (clean.isEmpty) {
      showToast('请输入有效的本地 CSV / Parquet 行情目录路径');
      return false;
    }
    try {
      final res = await api.request('/api/v2/data-hub/byod/configure', method: 'POST', body: {
        'directory': clean,
        'dir_path': clean,
        'path': clean,
        'enabled': true,
      });
      byodStatus = res['byod'] is JsonMap
          ? Map<String, dynamic>.from(res['byod'] as JsonMap)
          : Map<String, dynamic>.from(res);
      await syncAllStatePreservingUi();
      final cnt = byodStatus['symbol_count'] ?? byodStatus['mounted_symbols'] ?? objects(byodStatus['items']).length;
      showToast('✓ 本地自有行情目录挂载成功（已识别 $cnt 只本地标的）');
      return true;
    } catch (e) {
      showToast('挂载本地目录失败：$e');
      return false;
    }
  }

  Future<bool> importByodCsv({
    required String symbol,
    required String name,
    required String csvText,
    String filename = '',
  }) async {
    final normSym = stockSymbol(symbol);
    if (normSym.isEmpty) {
      showToast('请输入标的代码（如 600519 或 XSHG:600519）');
      return false;
    }
    final trimmedCsv = csvText.trim();
    if (trimmedCsv.isEmpty) {
      showToast('所选 CSV 文件内容为空，请检查标准列（date,open,high,low,close,volume）');
      return false;
    }
    final cleanName = name.trim().isEmpty ? normSym : name.trim();
    try {
      final res = await api.request('/api/v2/data-hub/byod/import-csv', method: 'POST', body: {
        'symbol': normSym,
        'name': cleanName,
        'csv_text': trimmedCsv,
        if (filename.isNotEmpty) 'filename': filename,
      });
      byodStatus = res['byod'] is JsonMap
          ? Map<String, dynamic>.from(res['byod'] as JsonMap)
          : Map<String, dynamic>.from(res);
      await syncAllStatePreservingUi();
      showToast('✓ 已导入本地行情 $cleanName（$normSym）至 BYOD 本地数据层');
      return true;
    } catch (e) {
      showToast('导入本地 CSV 失败：$e');
      return false;
    }
  }

  Future<void> clearByodMount() async {
    try {
      final res = await api.request('/api/v2/data-hub/byod', method: 'DELETE');
      byodStatus = res['byod'] is JsonMap
          ? Map<String, dynamic>.from(res['byod'] as JsonMap)
          : <String, dynamic>{};
      await syncAllStatePreservingUi();
      notifyListeners();
      showToast('已卸载本地自有行情（BYOD）挂载');
    } catch (e) {
      showToast('卸载本地挂载失败：$e');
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

  /// 统一请求启动投研（若挂载了前置确认弹窗入口且不满足今日全绿静默条件，则自动拉起确认弹窗）。
  void triggerStartResearch(String symbol) {
    if (onRequestStartResearch != null) {
      onRequestStartResearch!(symbol);
      return;
    }
    unawaited(syncAndRunResearch(symbol));
  }

  /// 当前投研阶段索引（0=同步数据中，1..3=研究中）。
  int get researchStageIndex {
    final raw = researchProgress?['stage_index'];
    if (raw is num) return raw.toInt().clamp(0, 3);
    return 0;
  }

  void dismissResearchReceipt() {
    if (lastResearchRunReceipt == null) return;
    lastResearchRunReceipt = null;
    notifyListeners();
  }

  Future<void> loadResearch(String symbol) async {
    if (lastResearchRunReceipt != null && '${lastResearchRunReceipt!['symbol'] ?? ''}' != symbol) {
      lastResearchRunReceipt = null;
    }
    currentResearchSymbol = symbol;
    viewingHistoricalReport = false;
    viewingHistoryId = null;
    _latestReportSnapshot = null;
    notifyListeners();
    try {
      final res = await api.request('/api/v2/research/${Uri.encodeComponent(symbol)}');
      currentReport = Map<String, dynamic>.from(res['report']);
      researchSyncedAt = '${res['synced_at'] ?? '刚刚'}';
      researchInPool = res['in_pool'] == true;
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      notifyListeners();
      unawaited(loadResearchHistory(symbol, silent: true));
    } catch (e) {
      showToast('$e');
    }
  }

  /// 查询指定标的最近 10 份历史研报时间轴摘要列表。
  Future<void> loadResearchHistory(String symbol, {bool silent = false}) async {
    try {
      final res = await api.request('/api/v2/research/${Uri.encodeComponent(symbol)}/history');
      if (currentResearchSymbol == symbol) {
        researchHistory = objects(res['items']);
        notifyListeners();
      }
    } catch (e) {
      if (!silent) showToast('读取历史研报列表失败：$e');
    }
  }

  /// 切换回看指定历史版本的完整 6 章节研报档案。
  Future<void> selectHistoricalReport(String symbol, String reportId) async {
    try {
      final res = await api.request(
        '/api/v2/research/${Uri.encodeComponent(symbol)}/history/${Uri.encodeComponent(reportId)}',
      );
      if (res['report'] is JsonMap) {
        if (!viewingHistoricalReport && currentReport.isNotEmpty) {
          _latestReportSnapshot = Map<String, dynamic>.from(currentReport);
        }
        currentReport = Map<String, dynamic>.from(res['report'] as JsonMap);
        viewingHistoricalReport = true;
        viewingHistoryId = reportId;
        notifyListeners();
      }
    } catch (e) {
      showToast('读取历史研报快照失败：$e');
    }
  }

  /// 从历史回看态一键回到当前最新研报。
  void returnToLatestReport() {
    if (!viewingHistoricalReport) return;
    if (_latestReportSnapshot != null && _latestReportSnapshot!.isNotEmpty) {
      currentReport = Map<String, dynamic>.from(_latestReportSnapshot!);
      _latestReportSnapshot = null;
      viewingHistoricalReport = false;
      viewingHistoryId = null;
      notifyListeners();
    } else {
      unawaited(loadResearch(currentResearchSymbol));
    }
  }

  void _startResearchPoller(String symbol) {
    _stopResearchPoller();
    // 立即预置阶段 0，确保按钮瞬间显示「同步数据中…」而非等待首次轮询
    researchProgress = {
      'symbol': symbol,
      'running': true,
      'stage_index': 0,
      'total_stages': 4,
      'stage_key': 'collect_data',
      'stage_label': '① 同步最新行情与财务数据',
      'elapsed_ms': 0,
    };
    _researchPollTimer = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (_researchPollInFlight || !researchRunning) return;
      _researchPollInFlight = true;
      try {
        final res = await api.request('/api/v2/research/${Uri.encodeComponent(symbol)}/progress');
        if (researchRunning) {
          researchProgress = Map<String, dynamic>.from(res);
          notifyListeners();
        }
      } catch (_) {
        // 离线或旧接口时平滑保留本地流光进度条
      } finally {
        _researchPollInFlight = false;
      }
    });
  }

  void _stopResearchPoller() {
    _researchPollTimer?.cancel();
    _researchPollTimer = null;
    _researchPollInFlight = false;
    researchProgress = null;
  }

  Future<void> syncAndRunResearch(
    String symbol, {
    bool skipLlm = false,
    bool allowFallbackLlm = false,
    String tempModel = '',
  }) async {
    busy = true;
    researchRunning = true;
    hubTransferring = true;
    dataHubState = 'running';
    currentResearchSymbol = symbol;
    lastResearchRunReceipt = null;
    viewingHistoricalReport = false;
    viewingHistoryId = null;
    _latestReportSnapshot = null;
    _startResearchPoller(symbol);
    notifyListeners();
    try {
      final res = await api.request(
        '/api/v2/research/${Uri.encodeComponent(symbol)}/sync-and-run',
        method: 'POST',
        body: {
          'skip_llm': skipLlm,
          'allow_fallback_llm': allowFallbackLlm,
          if (tempModel.trim().isNotEmpty) 'temp_model': tempModel.trim(),
        },
      );
      currentReport = Map<String, dynamic>.from(res['report']);
      researchSyncedAt = '${res['synced_at'] ?? '刚刚'}';
      researchInPool = res['in_pool'] == true;
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      if (res['symbol_pool'] is List) {
        symbolPool = objects(res['symbol_pool']);
      }
      dataHubState = 'idle';
      dataHubError = '';
      unawaited(loadResearchHistory(symbol, silent: true));
      unawaited(syncAllStatePreservingUi(preserveActiveReport: true));
      if (res['upgrade_prompt'] is JsonMap) {
        dataHubState = 'idle';
        dataHubError = '';
        presentUpgradePrompt(
          Map<String, dynamic>.from(res['upgrade_prompt'] as JsonMap),
          onResume: () => syncAndRunResearch(
            symbol,
            skipLlm: skipLlm,
            allowFallbackLlm: allowFallbackLlm,
            tempModel: tempModel,
          ),
        );
      } else {
        final rawMods = (currentReport['data_modules_used'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
        final modNames = rawMods.isEmpty
            ? <String>['基础行情']
            : rawMods.map((c) => modulePlainNames[c] ?? c).toSet().toList();
        final nowLocal = DateTime.now();
        final localClock =
            '${nowLocal.hour.toString().padLeft(2, '0')}:${nowLocal.minute.toString().padLeft(2, '0')}:${nowLocal.second.toString().padLeft(2, '0')}';
        lastResearchRunReceipt = {
          'symbol': symbol,
          'synced_at': localClock,
          'latency_ms': (res['latency_ms'] as num?)?.toInt() ?? 0,
          'modules': modNames,
          'debate_mode': '${res['debate_mode'] ?? currentReport['debate_mode'] ?? ''}',
          'price_basis_label': '${currentReport['price_basis_label'] ?? ''}',
        };
        final isLiveAiMode = const {
          'live_llm',
          'multi_station_llm',
          'heterogeneous_dual_llm',
          'dual_live_llm',
          'single_live_llm',
        }.contains('${res['debate_mode'] ?? ''}'.toLowerCase());
        showToast(isLiveAiMode
            ? '✦ 已同步最新数据并完成 AI 深度研究（${res['latency_ms']}ms）'
            : '✓ 已同步最新数据并更新研究报告（${res['latency_ms']}ms）');
      }
    } catch (e) {
      if (tryInterceptUpgradeError(e, onResume: () => syncAndRunResearch(symbol))) {
        dataHubState = 'idle';
        dataHubError = '';
      } else {
        dataHubState = 'fault';
        dataHubError = '投研前置采数异常：$e';
        showToast('$e');
      }
    } finally {
      _stopResearchPoller();
      busy = false;
      researchRunning = false;
      hubTransferring = false;
      notifyListeners();
    }
  }

  Future<void> toggleResearchExpert(String id, bool enabled) async {
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'POST', body: {'enabled': enabled});
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      showToast('投研部成员状态已双向同步');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> updateResearchExpertModel(String id, String model, {bool silentToast = false}) async {
    _bumpConfigRevision();
    final clean = model.trim();
    // 立即乐观更新本地，确保拖拽卡位零延迟
    researchExperts = researchExperts.map((e) {
      if ('${e['id']}' != id) return e;
      return <String, dynamic>{...e, 'model': clean};
    }).toList();
    notifyListeners();
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'POST', body: {'model': clean});
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      if (!silentToast) {
        showToast(clean.isEmpty ? '已清空该岗位模型' : '已指派 $clean 上岗（全站同步生效）');
      }
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> addResearchExpert(String name, String roleDesc, String model, {String requiredModule = 'basic'}) async {
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/settings/research-experts', method: 'POST', body: {
        'name': name,
        'role_desc': roleDesc,
        'model': model,
        'required_module': requiredModule,
      });
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      showToast('已新增投研部成员「$name」并双向同步');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> deleteResearchExpert(String id) async {
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/settings/research-experts/$id', method: 'DELETE');
      researchExperts = objects(res['experts']);
      await syncAllStatePreservingUi();
      showToast('已移除自定义投研成员');
    } catch (e) {
      showToast('$e');
    }
  }

  // ==================== AI 工位人格与专属交代（与顶部模型卡彻底解耦） ====================

  static JsonMap _defaultWorkshopPersonasMap() => <String, dynamic>{
        'writer': {
          'slot': 'writer',
          'persona_preset': 'balanced',
          'persona_label': '稳健平衡',
          'custom_instruction': '',
          'has_custom_persona': false,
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
      };

  static JsonMap _defaultPersonaCatalogMap() => <String, dynamic>{
        'max_instruction_chars': 400,
        'privacy_notice': '专属交代仅存于本机 SQLite，不会随 .sdcard.json 策略卡导出',
        'workshop': {
          'writer': {
            'slot': 'writer',
            'name': '1号工位：策略编辑员',
            'department': '策略工坊',
            'default_preset': 'balanced',
            'kernel_summary':
                '系统锁定规则：仅输出严格 JSON 与合法 Python 函数 generate_signals(bars, params)；白名单仅允许 math/statistics，严禁联网、读写文件或使用未来数据；自动遵守你的个人《交易铁律》。',
            'placeholder': '例如：尽量优先做大盘宽基或高流动性 ETF，单次调仓信号不要太频繁。',
            'presets': [
              {'id': 'balanced', 'label': '稳健平衡', 'desc': '兼顾趋势顺势与回撤控制，信号清晰不过度交易'},
              {'id': 'trend', 'label': '顺势趋势派', 'desc': '侧重均线多头与突破延续，跌破关键支撑果断减仓'},
              {'id': 'mean_revert', 'label': '低吸回踩派', 'desc': '侧重偏离均值后的缩量回踩与超跌修复，严防抄底深套'},
              {'id': 'minimal', 'label': '极简少参派', 'desc': '严格限制核心参数不超过 3 个，优先泛化能力防过拟合'},
            ],
          },
          'reviewer': {
            'slot': 'reviewer',
            'name': '2号工位：策略审查员',
            'department': '策略工坊',
            'default_preset': 'strict_risk',
            'kernel_summary':
                '系统锁定规则：以独立红队视角按严格 JSON 输出审查结论；严查未来函数、AST 沙箱安全、A 股 T+1/涨跌停规则与个人《交易铁律》违规。',
            'placeholder': '例如：只要策略没有明确的跌破止损或震荡市防打脸保护，就直接一审打回。',
            'presets': [
              {'id': 'strict_risk', 'label': '铁面风控官', 'desc': '优先严查最大回撤失控、未设止损与违背个人交易铁律'},
              {'id': 'anti_overfit', 'label': '防过拟合鹰眼', 'desc': '严查未来函数偷看明收盘价、参数堆砌与硬编码魔术数'},
              {'id': 'execution', 'label': '实战交易员', 'desc': '严查 A 股 T+1、涨跌停买不进卖不出、高换手滑点磨损'},
            ],
          },
          'optimizer': {
            'slot': 'optimizer',
            'name': '3号工位：优化精简员',
            'department': '策略工坊',
            'default_preset': 'prune_params',
            'kernel_summary':
                '系统锁定规则：在保持核心信号与安全白名单前提下压缩冗余参数、稳健曲线；精简代码须再次通过本地 AST 审计方生效。',
            'placeholder': '例如：参数越少越好，优先砍掉花哨滤网，把年换手率压下来。',
            'presets': [
              {'id': 'prune_params', 'label': '极简压参派', 'desc': '砍掉冗余阈值与嵌套条件，将核心参数收敛到 4 个以内'},
              {'id': 'smooth_dd', 'label': '降回撤稳曲线派', 'desc': '在尽量少改原意的前提下收紧防守与仓位平滑回撤'},
              {'id': 'low_turnover', 'label': '低换手省手续费派', 'desc': '增加持仓缓冲带与信号防抖，减少来回打脸与交易损耗'},
            ],
          },
        },
        'research': {
          'department': '投资研究部',
          'default_preset': 'default_role',
          'kernel_summary':
              '系统锁定规则：仅基于本机实采中国 A 股与场内 ETF 数据做客观研究，严禁编造未提供的行情或财报数字；坚持中性客观表述，严禁荐股、目标价、收益承诺或跨市场举例。',
          'placeholder': '例如：帮我重点盯着经营现金流和资产负债率，不要只看表面净利润增速。',
          'presets': [
            {'id': 'default_role', 'label': '按岗位默认职责（推荐）', 'desc': '沿用该工位自身专业基准职责，客观均衡拆解实采事实'},
            {'id': 'value_moat', 'label': '价值护城河派', 'desc': '侧重长期盈利稳定性、现金流含金量与估值安全边际'},
            {'id': 'forensic_audit', 'label': '财报排雷鹰眼', 'desc': '优先放大应收/存货/商誉/质押/现金流背离等负面风险线索'},
            {'id': 'momentum_flow', 'label': '趋势与资金派', 'desc': '侧重均线结构、量价配合、主力资金与筹码换手节奏'},
            {'id': 'contrarian', 'label': '逆向安全边际派', 'desc': '重点审视超跌位置、历史估值低分位与高波动回撤风险'},
          ],
        },
      };

  JsonMap get _effectiveCatalog =>
      personaCatalog.isNotEmpty ? personaCatalog : _defaultPersonaCatalogMap();

  int get personaMaxInstructionChars =>
      (_effectiveCatalog['max_instruction_chars'] as num?)?.toInt() ?? 400;

  String get personaPrivacyNotice =>
      '${_effectiveCatalog['privacy_notice'] ?? '专属交代仅存于本机 SQLite，不会随 .sdcard.json 策略卡导出'}';

  String get personaConstitutionDigest {
    final dd = (constitution['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0;
    final sl = (constitution['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0;
    final cap = (constitution['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0;
    final maxHold = (constitution['max_holdings'] as num?)?.toInt() ?? 5;
    final bl = objects(constitution['blacklist']).length;
    final bans = <String>[
      if (constitution['ban_st'] == true) '禁ST',
      if (constitution['ban_limit_chase'] == true) '禁追涨停',
      if (constitution['ban_star'] == true) '禁科创',
      if (constitution['ban_chinext'] == true) '禁创业',
      if (constitution['ban_bse'] == true) '禁北交',
    ];
    final banText = bans.isEmpty ? '按默认规则' : bans.join(' / ');
    return '最大回撤红线 ${dd.toStringAsFixed(0)}% · 单笔止损 ${sl.toStringAsFixed(0)}% · 单票上限 ${cap.toStringAsFixed(0)}% · 最多持仓 $maxHold 只 · 避雷($banText) · 个人拉黑 $bl 只';
  }

  JsonMap workshopPersonaFor(String slot) {
    final raw = workshopPersonas[slot];
    if (raw is JsonMap) return Map<String, dynamic>.from(raw);
    final defaults = _defaultWorkshopPersonasMap();
    return Map<String, dynamic>.from((defaults[slot] as JsonMap?) ?? defaults['writer'] as JsonMap);
  }

  bool workshopSlotHasCustomPersona(String slot) {
    final cfg = workshopPersonaFor(slot);
    if (cfg['has_custom_persona'] is bool) return cfg['has_custom_persona'] == true;
    final def = switch (slot) {
      'reviewer' => 'strict_risk',
      'optimizer' => 'prune_params',
      _ => 'balanced',
    };
    return '${cfg['persona_preset'] ?? def}' != def || '${cfg['custom_instruction'] ?? ''}'.trim().isNotEmpty;
  }

  bool researchExpertHasCustomPersona(JsonMap exp) {
    if (exp['has_custom_persona'] is bool) return exp['has_custom_persona'] == true;
    final preset = '${exp['persona_preset'] ?? 'default_role'}'.trim();
    final instr = '${exp['custom_instruction'] ?? ''}'.trim();
    return (preset.isNotEmpty && preset != 'default_role') || instr.isNotEmpty;
  }

  JsonMap workshopCatalogFor(String slot) {
    final ws = _effectiveCatalog['workshop'];
    if (ws is JsonMap && ws[slot] is JsonMap) {
      return Map<String, dynamic>.from(ws[slot] as JsonMap);
    }
    final fallbackWs = _defaultPersonaCatalogMap()['workshop'] as JsonMap;
    return Map<String, dynamic>.from((fallbackWs[slot] as JsonMap?) ?? fallbackWs['writer'] as JsonMap);
  }

  JsonMap researchCatalog() {
    final rs = _effectiveCatalog['research'];
    if (rs is JsonMap) return Map<String, dynamic>.from(rs);
    return Map<String, dynamic>.from(_defaultPersonaCatalogMap()['research'] as JsonMap);
  }

  Future<String?> saveWorkshopStationPersona(
    String slot, {
    required String personaPreset,
    required String customInstruction,
  }) async {
    try {
      final res = await api.request(
        '/api/v2/settings/workshop-personas/${Uri.encodeComponent(slot)}',
        method: 'POST',
        body: {
          'persona_preset': personaPreset,
          'custom_instruction': customInstruction,
        },
      );
      if (res['workshop_personas'] is JsonMap) {
        workshopPersonas = Map<String, dynamic>.from(res['workshop_personas'] as JsonMap);
      }
      notifyListeners();
      showToast('策略工坊岗位性格与交代已保存（换模型不丢失）');
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> resetWorkshopStationPersona(String slot) async {
    try {
      final res = await api.request(
        '/api/v2/settings/workshop-personas/${Uri.encodeComponent(slot)}',
        method: 'POST',
        body: {'reset_default': true},
      );
      if (res['workshop_personas'] is JsonMap) {
        workshopPersonas = Map<String, dynamic>.from(res['workshop_personas'] as JsonMap);
      }
      notifyListeners();
      showToast('已恢复该工位默认风格与职责');
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> saveResearchExpertPersona(
    String id, {
    required String personaPreset,
    required String customInstruction,
  }) async {
    try {
      final res = await api.request(
        '/api/v2/settings/research-experts/${Uri.encodeComponent(id)}',
        method: 'POST',
        body: {
          'persona_preset': personaPreset,
          'custom_instruction': customInstruction,
        },
      );
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      notifyListeners();
      showToast('投研工位性格与交代已保存（换模型不丢失）');
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<String?> resetResearchExpertPersona(String id) async {
    try {
      final res = await api.request(
        '/api/v2/settings/research-experts/${Uri.encodeComponent(id)}',
        method: 'POST',
        body: {'reset_default': true},
      );
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      notifyListeners();
      showToast('已恢复该投研工位默认风格（所绑模型保持不变）');
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<bool> addProvider(String name, String baseUrl, String modelId, String keyHint) async {
    if (providers.length >= 8) {
      showToast('AI 模型网关最多支持配置 8 个，请先删除任意模型卡片或点击「恢复默认」');
      return false;
    }
    _bumpConfigRevision();
    final cleanMid = modelId.trim();
    final cleanName = cleanMid.isNotEmpty ? cleanMid : name.trim();
    try {
      final res = await api.request('/api/v2/settings/providers', method: 'POST', body: {
        'name': cleanName,
        'base_url': baseUrl.trim(),
        'model_id': cleanMid,
        'key_hint': keyHint.trim(),
        'api_key': keyHint.trim(),
      });
      providers = objects(res['providers']);
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      showToast('已添加模型卡：$cleanName（${providers.length}/8 · 待连通测试）');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<bool> deleteProvider(String id, String name) async {
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/settings/providers/${Uri.encodeComponent(id)}', method: 'DELETE');
      providers = objects(res['providers']);
      if (res['role_routes'] is JsonMap) {
        roleRoutes = Map<String, dynamic>.from(res['role_routes'] as JsonMap);
      }
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      showToast('已删除模型卡「$name」并同步清空对应工位');
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  Future<void> resetDefaultProviders() async {
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/settings/providers/reset', method: 'POST');
      providers = objects(res['providers']);
      if (res['role_routes'] is JsonMap) {
        roleRoutes = Map<String, dynamic>.from(res['role_routes'] as JsonMap);
      }
      await syncAllStatePreservingUi();
      showToast('✓ 已一键恢复默认 AI 模型网关（${providers.length}/8 · 已重置为待测试状态）');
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
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/settings/providers/$id/credentials', method: 'PUT', body: {
        if (baseUrl != null && baseUrl.trim().isNotEmpty) 'base_url': baseUrl.trim(),
        if (modelId != null && modelId.trim().isNotEmpty) 'model_id': modelId.trim(),
        if (apiKey != null && apiKey.trim().isNotEmpty) 'api_key': apiKey.trim(),
        'clear_key': clearKey,
      });
      providers = objects(res['providers']);
      if (res['role_routes'] is JsonMap) {
        roleRoutes = Map<String, dynamic>.from(res['role_routes'] as JsonMap);
      }
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      await syncAllStatePreservingUi();
      showToast(
        clearKey
            ? '已清除该模型卡本机 API Key（状态已重置为待测试）'
            : '✓ 模型卡配置已保存（$secretStorageLabel · 点击「测试」可验证连通）',
      );
      return true;
    } catch (e) {
      showToast('$e');
      return false;
    }
  }

  /// 单卡连通测试：测完立即就地翻绿/翻红并展示真实延迟 `ms`，随后无刷新同步全站且锁死主题。
  Future<JsonMap?> pingProvider(
    String id, {
    bool silentToast = false,
    bool syncAfter = true,
  }) async {
    final startRev = configRevision;
    pingingProviderIds.add(id);
    notifyListeners();
    try {
      final res = await api.request('/api/v2/settings/providers/${Uri.encodeComponent(id)}/ping', method: 'POST');
      if (res['providers'] is List) {
        providers = objects(res['providers']);
      } else {
        final reachable = res['reachable'] == true;
        final st = '${res['test_status'] ?? (reachable ? 'passed' : 'failed')}';
        final lat = (res['latency_ms'] as num?)?.toInt() ?? 0;
        final msg = '${res['message'] ?? ''}';
        providers = providers.map((pr) {
          if ('${pr['id']}' != id) return pr;
          return <String, dynamic>{
            ...pr,
            'test_status': st,
            'latency_ms': st == 'passed' ? lat : 0,
            'last_test_message': msg,
          };
        }).toList();
      }
      if (res['experts'] is List && (res['experts'] as List).isNotEmpty) {
        researchExperts = objects(res['experts']);
      }
      final matchedAfter = providers.where((pr) => '${pr['id']}' == id).firstOrNull;
      final afterStatus = matchedAfter != null ? resolveProviderStatus(matchedAfter).status : 'failed';
      if (afterStatus == 'passed' && configRevision == startRev) {
        _providerFreshPass[id] = (passedAt: DateTime.now(), rev: startRev);
      } else {
        _providerFreshPass.remove(id);
      }
      pingingProviderIds.remove(id);
      notifyListeners();
      if (syncAfter) {
        await syncAllStatePreservingUi();
      }
      if (!silentToast) {
        showToast('${res['message'] ?? '模型连通测试完成'}');
      }
      return res;
    } catch (e) {
      _providerFreshPass.remove(id);
      providers = providers.map((pr) {
        if ('${pr['id']}' != id) return pr;
        return <String, dynamic>{
          ...pr,
          'test_status': 'failed',
          'latency_ms': 0,
          'last_test_message': '$e',
        };
      }).toList();
      pingingProviderIds.remove(id);
      notifyListeners();
      if (!silentToast) {
        showToast('$e');
      }
      return null;
    }
  }

  /// 静默前置快测当前功能区在岗 AI 员工连通性：
  /// - 60 秒内已测通且配置修订号未变更直接无感复用绿灯，零等待；
  /// - 未测、上次失败或超 60 秒则自动并发实测在岗模型并实时更新顶部工位红/黄/绿灯；
  /// - 若全部空位、关键工位为空或任一在岗模型测不通，立即返回失败原因供弹窗提示。
  Future<AiPreflightResult> preflightCheckAssignedAi(
    List<({String role, String modelName, bool required})> slots, {
    Duration freshWindow = const Duration(seconds: 60),
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();
    final assignedSlots = slots.where((sl) => sl.modelName.trim().isNotEmpty).toList();
    if (assignedSlots.isEmpty) {
      return const AiPreflightResult(
        passed: false,
        allEmpty: true,
        issues: [
          AiPreflightIssue(
            role: '当前工位',
            modelName: '未安排',
            reason: '还没有安排 AI 员工上岗',
          ),
        ],
      );
    }

    final issues = <AiPreflightIssue>[];
    for (final sl in slots) {
      if (sl.required && sl.modelName.trim().isEmpty) {
        issues.add(AiPreflightIssue(
          role: sl.role,
          modelName: '未安排',
          reason: '核心工位为空，请先拖入 AI 员工',
        ));
      }
    }

    // 筛选需要实时探测的唯一 providerId（去重并发）
    final toPingIds = <String>{};
    for (final sl in assignedSlots) {
      final st = resolveModelNameStatus(sl.modelName);
      final pid = st.providerId;
      if (pid.isEmpty) continue;
      final cached = _providerFreshPass[pid];
      final isFreshPass = st.status == 'passed' &&
          cached != null &&
          cached.rev == configRevision &&
          now.difference(cached.passedAt) <= freshWindow;
      if (!isFreshPass) {
        toPingIds.add(pid);
      }
    }

    if (toPingIds.isNotEmpty) {
      aiPreflightChecking = true;
      notifyListeners();
      try {
        await Future.wait([
          for (final pid in toPingIds)
            pingProvider(pid, silentToast: true, syncAfter: false),
        ]);
      } finally {
        aiPreflightChecking = false;
        notifyListeners();
      }
    }

    for (final sl in assignedSlots) {
      final st = resolveModelNameStatus(sl.modelName);
      if (st.status != 'passed') {
        final reason = st.providerId.isEmpty
            ? '未找到对应模型卡，请重新配置'
            : (st.message.trim().isNotEmpty ? st.message.trim() : '连通测试未通过，请检查 API-KEY 或网络');
        issues.add(AiPreflightIssue(
          role: sl.role,
          modelName: sl.modelName.trim(),
          reason: reason,
        ));
      }
    }

    return AiPreflightResult(
      passed: issues.isEmpty,
      allEmpty: false,
      issues: issues,
    );
  }

  /// 前端并发逐项实时亮灯一键测试（飞机起飞前仪表自检体验：谁先返回谁立即就地翻灯，全部收束后保主题全站同步！）。
  Future<void> runConcurrentConnectivityCheck({List<String>? onlyProviderIds}) async {
    if (testingAllConnectivity) return;
    final targets = onlyProviderIds != null
        ? providers.where((pr) => onlyProviderIds.contains('${pr['id']}')).toList()
        : List<JsonMap>.from(providers);

    testingAllConnectivity = true;
    testAllCompletedCount = 0;
    testAllTotalCount = 1 + targets.length;
    hubTransferring = true;
    dataHubState = 'running';
    dataHubError = '';
    for (final pr in targets) {
      final pid = '${pr['id'] ?? ''}';
      if (pid.isNotEmpty) pingingProviderIds.add(pid);
    }
    notifyListeners();

    Future<void> testDatasourceTask() async {
      try {
        final res = await api.request('/api/v2/data-hub/sync', method: 'POST');
        if (res['modules'] is List) {
          dataHub = Map<String, dynamic>.from(res);
        } else {
          dataHub['sync'] = res;
        }
        final syncObj = dataHub['sync'] is JsonMap ? dataHub['sync'] as JsonMap : res;
        final dsObj = dataHub['datasource_health'] is JsonMap ? dataHub['datasource_health'] as JsonMap : const <String, dynamic>{};
        final isFault = syncObj['state'] == 'fault' ||
            syncObj['status'] == 'fault' ||
            syncObj['live_online'] == false ||
            dsObj['status'] == 'red';
        dataHubState = isFault ? 'fault' : 'idle';
        dataHubError = isFault ? '${syncObj['error_message'] ?? dsObj['detail'] ?? '数据源连接或鉴权异常'}' : '';
      } catch (e) {
        dataHubState = 'fault';
        dataHubError = '$e';
      } finally {
        hubTransferring = false;
        testAllCompletedCount += 1;
        notifyListeners();
      }
    }

    Future<void> testOneProviderTask(String pid) async {
      await pingProvider(pid, silentToast: true, syncAfter: false);
      testAllCompletedCount += 1;
      notifyListeners();
    }

    try {
      await Future.wait([
        testDatasourceTask(),
        for (final pr in targets)
          if ('${pr['id'] ?? ''}'.isNotEmpty) testOneProviderTask('${pr['id']}'),
      ]);
      unawaited(refreshSymbolPoolQuotes(silent: true));
      await syncAllStatePreservingUi();
      // 若用户此前已勾选今日免弹窗，刷新其配置修订号快照使测通结果即刻生效
      if (skipResearchConfirmToday) {
        skipResearchConfirmDate = chinaTodayDate();
        skipResearchConfirmRev = configRevision;
      }
      final passedCnt = providers.where((p) => resolveProviderStatus(p).status == 'passed').length;
      final failedCnt = providers.where((p) => resolveProviderStatus(p).status == 'failed').length;
      final dsLabel = '${datasourceHealth['label'] ?? ''}';
      showToast('✓ 连通性体检完成：模型 $passedCnt 通过 / $failedCnt 未通过 · 数据源：$dsLabel');
    } finally {
      testingAllConnectivity = false;
      hubTransferring = false;
      pingingProviderIds.clear();
      notifyListeners();
    }
  }

  /// 后端聚合并发连通测试接口（保留供单次 API 聚合体检调用）。
  Future<JsonMap?> testAllConnectivityAggregated() async {
    try {
      final res = await api.request('/api/v2/settings/connectivity/test-all', method: 'POST');
      await syncAllStatePreservingUi();
      return res;
    } catch (e) {
      showToast('聚合连通测试失败：$e');
      return null;
    }
  }

  Future<void> saveRoleRoutes(JsonMap routes, {bool silentToast = false}) async {
    final prev = Map<String, dynamic>.from(roleRoutes);
    roleRoutes = routes;
    notifyListeners();
    try {
      await api.request('/api/v2/settings/routes', method: 'POST', body: routes);
      await syncAllStatePreservingUi();
      if (!silentToast) {
        showToast('AI 工位分工已保存并全站同步');
      }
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
      await syncAllStatePreservingUi();
      showToast(res['passed'] == true ? '✓ 5 题黄金冒烟回归 100% 通过' : '部分冒烟项未通过，请排查');
      return checks;
    } catch (e) {
      showToast('$e');
      return [];
    }
  }

  Future<void> saveSparkDataKey(String key, {bool clearKey = false}) async {
    final trimmed = key.trim();
    if (!clearKey && trimmed.isEmpty) {
      showToast('请输入有效的 SparkData API Key 后再点击保存；如需切回免 Key 模式请使用「清除 Key」');
      return;
    }
    _bumpConfigRevision();
    try {
      await api.request(
        '/api/v1/settings',
        method: 'PUT',
        body: (clearKey || trimmed.isEmpty) ? {'clear_market_key': true} : {'market_key': trimmed},
      );
      await syncDataHub();
      await syncAllStatePreservingUi();
      final mods = objects(dataHub['modules']);
      final unlockedCount = mods.where((m) => m['unlocked'] == true).length;
      final enabledCount = mods.where((m) => m['unlocked'] == true && m['enabled'] == true).length;
      final totalCount = mods.isEmpty ? 8 : mods.length;
      final totalOps = (dataHub['total_ops'] as num?)?.toInt() ?? 197;
      if (clearKey || trimmed.isEmpty) {
        if (isOAuthAuthenticated) {
          showToast('已清除手动 API Key，当前已切回 SparkData 官网 OAuth 授权模式（已接通 $enabledCount/$totalCount 个模块）');
        } else if (isMarketAuthenticated) {
          showToast('已清除手动 API Key，当前回退至环境变量 SPARKDATA_API_KEY（已接通 $enabledCount/$totalCount 个模块）');
        } else {
          showToast('已切回免 Key 公开预览模式（局部开通 1/8）');
        }
      } else if (unlockedCount >= totalCount && totalCount >= 8) {
        showToast('✓ SparkData 全维 API Key 已核验：全部 $enabledCount/$totalCount 个数据模块（共 $totalOps 接口）已自动接通（$secretStorageLabel）');
      } else {
        showToast('✓ SparkData API Key 已核验：已自动接通 $enabledCount/$totalCount 个已开通模块（$secretStorageLabel）');
      }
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
      await syncAllStatePreservingUi();
      showToast('已添加自定义市场规则 Profile：$name');
    } catch (e) {
      showToast('$e');
    }
  }

  Future<void> activateMarketProfile(String id) async {
    try {
      final res = await api.request('/api/v2/settings/market-profiles/$id/activate', method: 'POST');
      marketProfiles = objects(res['market_profiles']);
      await syncAllStatePreservingUi();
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
      await syncAllStatePreservingUi();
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
    final isExplicitUrlSave = url != null && !clearUrl;
    final hasExistingUrl = '${webhookConfig['url_masked'] ?? webhookConfig['url'] ?? ''}'.trim().isNotEmpty ||
        webhookConfig['configured'] == true;
    if (isExplicitUrlSave &&
        url.trim().isEmpty &&
        !hasExistingUrl &&
        enabled == null &&
        notifyRules == null &&
        notifyDailySummary == null) {
      showToast('请输入有效的 Webhook 接收地址后再保存');
      return false;
    }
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
      await syncAllStatePreservingUi();
      showToast(
        clearUrl
            ? '✓ 已清除本机 Webhook 配置'
            : '✓ L1 本机 Webhook 通知配置已保存（$secretStorageLabel）',
      );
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
      await syncAllStatePreservingUi();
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
    bool verifyOnly = false,
  }) async {
    try {
      final res = await api.request('/api/v2/lab/bounded-jobs', method: 'POST', body: {
        'symbol': symbol,
        'strategy_name': strategyName,
        'prompt_dna': compilePromptDna(promptDna),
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
        'verify_only': verifyOnly,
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
            final cap = job['sss_eligible'] == false ? '（自定义考场公平性封顶 A 级）' : '';
            showToast('🏆 策略过关成功！「$name」（$tier 级$cap）已存入运行中心');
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

  /// 一键重置策略工坊过关赛道与回测状态（同步持久化清空 SQLite `bounded_job_latest`，刷新页面不再回弹旧记录）。
  Future<void> resetBoundedArena() async {
    _stopBoundedPoller();
    activeBoundedJob = null;
    lastBacktest = null;
    notifyListeners();
    try {
      await api.request('/api/v2/lab/bounded-jobs/reset', method: 'POST');
    } catch (_) {}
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

  Future<void> _refreshBootstrapSoft() => syncAllStatePreservingUi(preserveActiveReport: true);

  // ==================== SparkData 官网 OAuth 一键登录与订阅续跑闭环 ====================

  /// 打开全局「登录 / 开通模块 / 升级配额」统一弹窗，并登记原地续跑闭包（无闭包时清空旧回调防串扰）。
  void presentUpgradePrompt(
    JsonMap prompt, {
    Future<void> Function()? onResume,
  }) {
    activeUpgradePrompt = Map<String, dynamic>.from(prompt);
    _pendingResumeAction = onResume;
    waitingForSubscription = false;
    upgradeStatusHint = '';
    notifyListeners();
  }

  /// 为指定未解锁数据模块弹出标准订阅/登录弹窗（供数据枢纽及离线回退调用）。
  void openModuleUpgradePrompt(
    String code,
    String moduleName, {
    Future<void> Function()? onResume,
  }) {
    final authed = isMarketAuthenticated;
    presentUpgradePrompt(
      <String, dynamic>{
        'kind': authed ? 'subscribe_module' : 'login_required',
        'reason': authed ? 'module_not_subscribed' : 'not_in_free_pool',
        'title': authed ? '开通「$moduleName」模块后即可继续' : '登录 SparkData 账号以解锁「$moduleName」',
        'detail': authed
            ? '当前账号尚未开通「$moduleName」模块。点击下方按钮将在系统浏览器直达已预选该模块的订阅页，买完切回本窗口即可自动点亮并继续。'
            : '当前处于免登公开预览模式，付费数据模块需先用 SparkData 账号一键登录（已订阅模块会自动点亮；未订阅可直接前往官网按需开通）。',
        'primary_action': authed ? 'open_plans' : 'oauth_login',
        'primary_label': authed ? '前往官网开通「$moduleName」→' : '⚡ 用 SparkData 账号一键登录',
        'upgrade_url': 'https://spark-data.cn/plans?product=module:$code',
        'missing_module': code,
        'missing_module_name': moduleName,
        'retry_after_secs': null,
      },
      onResume: onResume,
    );
  }

  /// 关闭升级/登录弹窗。
  void dismissUpgradePrompt({bool clearResume = true}) {
    activeUpgradePrompt = null;
    waitingForSubscription = false;
    upgradeStatusHint = '';
    _sessionLease.closePlansPopup(focusSelf: false);
    if (clearResume) {
      _pendingResumeAction = null;
    }
    notifyListeners();
  }

  /// 拦截携带结构化 `upgrade_prompt` 的 `ApiFailure`：命中则返回 `true` 并展示统一弹窗。
  bool tryInterceptUpgradeError(
    Object err, {
    Future<void> Function()? onResume,
  }) {
    if (err is ApiFailure && err.upgradePrompt != null) {
      presentUpgradePrompt(err.upgradePrompt!, onResume: onResume);
      return true;
    }
    return false;
  }

  /// 频控倒计时结束后由用户点击直接原地重试被拦截的原操作。
  void resumePendingUpgradeActionDirectly() {
    final resume = _pendingResumeAction;
    activeUpgradePrompt = null;
    waitingForSubscription = false;
    upgradeStatusHint = '';
    _pendingResumeAction = null;
    notifyListeners();
    if (resume != null) {
      unawaited(resume());
    }
  }

  /// 打开官方授权/订阅页：
  /// - 浏览器模式下同步居中弹出独立窗口（规避弹窗拦截且兼容无桌面环境的 WSL/远程浏览器）；
  /// - 原生桌面 WebView 或弹窗受限时，经后端白名单安全拉起系统默认浏览器（绝不在 WebView 内嵌登录或支付）。
  Future<void> openExternalOfficialUrl(
    String url, {
    bool markWaitingSubscription = false,
  }) async {
    if (!isNativeDesktopWindow()) {
      final openedInBrowser = _sessionLease.openPlansPopup(
        url,
        onPopupClosed: _onPlansPopupClosed,
      );
      if (openedInBrowser) {
        if (markWaitingSubscription) {
          waitingForSubscription = true;
          _lastEntitlementFocusCheck = DateTime.now();
          upgradeStatusHint = '已在弹出窗口打开 SparkData 官网订阅页；完成支付后关闭该窗口或切回本页即可自动刷新续跑。';
          notifyListeners();
        }
        return;
      }
    }
    try {
      await api.request(
        '/api/v2/system/open-external-url',
        method: 'POST',
        body: {'url': url},
      );
      if (markWaitingSubscription) {
        waitingForSubscription = true;
        _lastEntitlementFocusCheck = DateTime.now();
        upgradeStatusHint = '已在系统浏览器打开官网订阅页；完成支付后切回本窗口将自动刷新，或直接点击下方「✓ 我已买完，刷新并继续」。';
        notifyListeners();
      }
    } catch (e) {
      if (markWaitingSubscription) {
        waitingForSubscription = true;
        upgradeStatusHint = '未能自动拉起浏览器（$e），请点击「📋 复制链接」后在浏览器打开并完成开通。';
        notifyListeners();
      } else {
        showToast('未能自动打开浏览器，可点击「复制链接」手动打开：$e');
      }
    }
  }

  /// 在等待授权阶段由用户手动重新弹出或聚焦官网授权窗口（浏览器模式同步直弹，桌面模式拉起系统浏览器）。
  Future<void> reopenOAuthPopup() async {
    if (oauthVerifyUrl.isEmpty) return;
    if (!isNativeDesktopWindow()) {
      final opened = _sessionLease.openAuthPopupUrl(
        oauthVerifyUrl,
        onPopupClosed: onAppWindowFocused,
      );
      if (opened) {
        oauthPopupOpened = true;
        oauthMessage = '已弹出 SparkData 官网授权小窗；点击「核对授权请求 → 允许访问」后将自动关闭并登录…';
        notifyListeners();
        return;
      }
    }
    await openExternalOfficialUrl(oauthVerifyUrl);
  }

  /// 启动 SparkData 官网 OAuth 设备授权流程并开启后台轮询：
  /// 浏览器模式下先在用户点击手势内同步预开居中授权小窗，避免异步 await 后触发浏览器弹窗拦截。
  Future<void> startOAuthLogin({
    bool openBrowser = true,
    bool preservePendingResume = true,
  }) async {
    final seq = ++_oauthFlowSeq;
    if (!preservePendingResume) {
      _pendingResumeAction = null;
    }
    activeUpgradePrompt = null;
    waitingForSubscription = false;
    upgradeStatusHint = '';
    _stopOAuthPoller();

    final useBrowserPopup = openBrowser && !isNativeDesktopWindow();
    final popupPrepared = useBrowserPopup
        ? _sessionLease.prepareAuthPopup(onPopupClosed: onAppWindowFocused)
        : false;

    oauthPopupOpened = popupPrepared;
    oauthDialogOpen = true;
    oauthStarting = true;
    oauthStatus = 'pending';
    oauthSessionId = '';
    oauthUserCode = '';
    oauthVerifyUrl = '';
    oauthMessage = popupPrepared
        ? '正在弹出窗口加载 SparkData 官网授权页…'
        : '正在向 SparkData 官网申请授权…';
    notifyListeners();

    try {
      final res = await api.request(
        '/api/v2/auth/oauth/start',
        method: 'POST',
        body: {'open_browser': openBrowser && !popupPrepared},
      );
      if (seq != _oauthFlowSeq || !oauthDialogOpen) {
        _sessionLease.closeAuthPopup(focusSelf: false);
        unawaited(
          api
              .request('/api/v2/auth/oauth/cancel', method: 'POST')
              .catchError((_) => <String, dynamic>{}),
        );
        return;
      }
      oauthSessionId = '${res['session_id'] ?? ''}';
      oauthUserCode = '${res['user_code'] ?? ''}';
      oauthVerifyUrl = '${res['verification_uri_complete'] ?? ''}';
      oauthExpiresIn = (res['expires_in'] as num?)?.toInt() ?? 600;
      _oauthIntervalSecs = ((res['interval'] as num?)?.toInt() ?? 5).clamp(2, 30);
      // 首次轮询服务端尚未记录 last_poll_at，可温和提前至 3.5s 捕获快速点击而不触发 slow_down
      _oauthNextPollMs = (_oauthIntervalSecs * 1000).clamp(2000, 3500);
      oauthStarting = false;
      oauthStatus = 'pending';
      if (popupPrepared) {
        final navigated = _sessionLease.navigateAuthPopup(oauthVerifyUrl);
        oauthPopupOpened = navigated;
        oauthMessage = navigated
            ? '已在弹出小窗打开 SparkData 官网授权页；点击「核对授权请求 → 允许访问」后，小窗将自动关闭并登录…'
            : '授权小窗已关闭或受限，点击下方「🌐 重新弹出授权小窗」即可继续…';
      } else {
        oauthPopupOpened = res['browser_opened'] == true;
        oauthMessage = oauthPopupOpened
            ? '已在系统默认浏览器打开 SparkData 官网授权页；点击允许后将自动切回本窗口完成登录…'
            : '请点击下方「🌐 重新弹出授权小窗」或复制链接在浏览器中完成授权…';
      }
      notifyListeners();
      _scheduleOAuthPoll();
    } catch (e) {
      if (seq != _oauthFlowSeq) return;
      _sessionLease.closeAuthPopup(focusSelf: true);
      oauthPopupOpened = false;
      oauthStarting = false;
      oauthStatus = 'error';
      oauthMessage = '发起官网授权失败：$e';
      notifyListeners();
    }
  }

  void _scheduleOAuthPoll() {
    _stopOAuthPoller();
    if (!oauthDialogOpen || oauthStatus != 'pending' || oauthSessionId.isEmpty) return;
    _oauthPollTimer = Timer(Duration(milliseconds: _oauthNextPollMs.clamp(250, 31000)), () {
      unawaited(pollOAuthLoginOnce());
    });
  }

  void _stopOAuthPoller() {
    _oauthPollTimer?.cancel();
    _oauthPollTimer = null;
    _oauthPollInFlight = false;
  }

  /// 执行一次 OAuth 设备授权状态轮询（供定时器、弹窗关闭、窗口聚焦回切与单元测试调用）。
  Future<String> pollOAuthLoginOnce() async {
    if (_oauthPollInFlight || !oauthDialogOpen || oauthStatus != 'pending') {
      return oauthStatus;
    }
    final seq = _oauthFlowSeq;
    _oauthPollInFlight = true;
    try {
      final res = await api.request(
        '/api/v2/auth/oauth/poll?session_id=${Uri.encodeQueryComponent(oauthSessionId)}',
      );
      if (seq != _oauthFlowSeq || !oauthDialogOpen || oauthStatus != 'pending') {
        return oauthStatus;
      }
      final st = '${res['status'] ?? 'pending'}';
      if (st == 'approved') {
        _stopOAuthPoller();
        _sessionLease.closeAuthPopup(focusSelf: true);
        oauthPopupOpened = false;
        if (res['auth'] is JsonMap) {
          authInfo = Map<String, dynamic>.from(res['auth'] as JsonMap);
        }
        if (res['data_hub'] is JsonMap) {
          dataHub = Map<String, dynamic>.from(res['data_hub'] as JsonMap);
          final dsObj = dataHub['datasource_health'] is JsonMap
              ? dataHub['datasource_health'] as JsonMap
              : const <String, dynamic>{};
          dataHubState = dsObj['status'] == 'red' ? 'fault' : 'idle';
          dataHubError = dsObj['status'] == 'red' ? '${dsObj['detail'] ?? ''}' : '';
          failedHubModules = const [];
        }
        marketConfigured = true;
        _bumpConfigRevision();
        oauthDialogOpen = false;
        oauthStatus = 'approved';
        oauthMessage = '${res['message'] ?? 'SparkData 账号授权成功'}';
        notifyListeners();
        await syncAllStatePreservingUi();
        showToast('✓ ${res['message'] ?? 'SparkData 账号授权成功，已自动同步已开通模块权限'}');
        final resume = _pendingResumeAction;
        _pendingResumeAction = null;
        if (resume != null) {
          unawaited(resume());
        }
        return 'approved';
      }
      if (st == 'denied' || st == 'expired') {
        _stopOAuthPoller();
        _sessionLease.closeAuthPopup(focusSelf: true);
        oauthPopupOpened = false;
        oauthStatus = st;
        oauthMessage = '${res['message'] ?? (st == 'denied' ? '已取消授权' : '授权码已过期，请重新获取')}';
        notifyListeners();
        return st;
      }
      if (st == 'idle') {
        _stopOAuthPoller();
        _sessionLease.closeAuthPopup(focusSelf: false);
        oauthPopupOpened = false;
        oauthStatus = 'idle';
        notifyListeners();
        return 'idle';
      }
      // pending：精准采纳后端返回的 next_poll_ms，零 slow_down 且零多余等待
      oauthExpiresIn = (res['expires_in'] as num?)?.toInt() ?? oauthExpiresIn;
      final nextInt = (res['interval'] as num?)?.toInt();
      if (nextInt != null && nextInt >= 2) {
        _oauthIntervalSecs = nextInt.clamp(2, 30);
      }
      final nextMs = (res['next_poll_ms'] as num?)?.toInt();
      _oauthNextPollMs = (nextMs ?? (_oauthIntervalSecs * 1000 + 150)).clamp(250, 31000);
      _oauthPollInFlight = false;
      _scheduleOAuthPoll();
      return 'pending';
    } catch (e) {
      // 网络瞬断时退避继续轮询，不中断用户授权体验
      _oauthPollInFlight = false;
      if (seq == _oauthFlowSeq && oauthDialogOpen && oauthStatus == 'pending') {
        _oauthIntervalSecs = (_oauthIntervalSecs + 2).clamp(3, 15);
        _oauthNextPollMs = _oauthIntervalSecs * 1000 + 150;
        _scheduleOAuthPoll();
      }
      return 'pending';
    } finally {
      _oauthPollInFlight = false;
    }
  }

  /// 取消当前进行中的 OAuth 设备授权流程，同时关闭已开授权小窗并清理旧待续跑回调防止后续串扰。
  Future<void> cancelOAuthLogin() async {
    _oauthFlowSeq += 1;
    _stopOAuthPoller();
    _sessionLease.closeAuthPopup(focusSelf: false);
    oauthPopupOpened = false;
    oauthDialogOpen = false;
    oauthStarting = false;
    oauthStatus = 'idle';
    oauthSessionId = '';
    oauthUserCode = '';
    oauthVerifyUrl = '';
    oauthMessage = '';
    _pendingResumeAction = null;
    notifyListeners();
    try {
      await api.request('/api/v2/auth/oauth/cancel', method: 'POST');
    } catch (_) {}
  }

  /// 退出 SparkData OAuth 账号登录并立即同步刷新模块权限。
  Future<void> logoutOAuth() async {
    _oauthFlowSeq += 1;
    _stopOAuthPoller();
    _sessionLease.closeAuthPopup(focusSelf: false);
    _sessionLease.closePlansPopup(focusSelf: false);
    oauthPopupOpened = false;
    _bumpConfigRevision();
    try {
      final res = await api.request('/api/v2/auth/oauth/logout', method: 'POST');
      if (res['auth'] is JsonMap) {
        authInfo = Map<String, dynamic>.from(res['auth'] as JsonMap);
      }
      if (res['data_hub'] is JsonMap) {
        dataHub = Map<String, dynamic>.from(res['data_hub'] as JsonMap);
      }
      marketConfigured = authInfo['authenticated'] == true;
      await syncAllStatePreservingUi();
      showToast('${res['message'] ?? '已退出 SparkData 账号授权'}');
    } catch (e) {
      showToast('退出 SparkData 账号失败：$e');
    }
  }

  /// 买完订阅或升级档位后一键刷新权限：目标模块已解锁时自动关闭订阅小窗、点亮模块并原地续跑原操作。
  Future<bool> refreshEntitlementsAndResume({
    bool silentIfNotReady = false,
    String? targetModuleOverride,
  }) async {
    if (refreshingEntitlements) return false;
    refreshingEntitlements = true;
    notifyListeners();
    final targetModule = (targetModuleOverride ?? '${activeUpgradePrompt?['missing_module'] ?? ''}').trim();
    try {
      final res = await api.request(
        '/api/v2/auth/refresh-entitlements',
        method: 'POST',
        body: {
          if (targetModule.isNotEmpty) 'target_module': targetModule,
        },
      );
      if (res['auth'] is JsonMap) {
        authInfo = Map<String, dynamic>.from(res['auth'] as JsonMap);
      }
      if (res['data_hub'] is JsonMap) {
        dataHub = Map<String, dynamic>.from(res['data_hub'] as JsonMap);
      }
      marketConfigured = res['authenticated'] == true || authInfo['authenticated'] == true;
      await syncAllStatePreservingUi();

      final ready = res['ready_to_resume'] == true;
      if (ready) {
        _sessionLease.closePlansPopup(focusSelf: true);
        final hadDialog = activeUpgradePrompt != null;
        final resume = _pendingResumeAction;
        activeUpgradePrompt = null;
        waitingForSubscription = false;
        upgradeStatusHint = '';
        _pendingResumeAction = null;
        notifyListeners();
        showToast('${res['message'] ?? '✓ 账号订阅权限已刷新生效'}');
        if (hadDialog && resume != null) {
          unawaited(resume());
        }
        return true;
      }

      final hint = '${res['message'] ?? '暂未检测到该模块开通生效；如刚完成支付，请稍等 3~5 秒后再次点击刷新'}';
      if (!silentIfNotReady) {
        if (activeUpgradePrompt != null) {
          upgradeStatusHint = hint;
          notifyListeners();
        } else {
          showToast(hint);
        }
      }
      return false;
    } catch (e) {
      if (!silentIfNotReady) {
        if (activeUpgradePrompt != null) {
          upgradeStatusHint = '刷新权限时遇到网络波动：$e，请稍后再试。';
          notifyListeners();
        } else {
          showToast('刷新权限失败：$e');
        }
      }
      return false;
    } finally {
      refreshingEntitlements = false;
      notifyListeners();
    }
  }

  /// 订阅小窗关闭时立即触发一次轻量权限复检（1 秒防抖），实现关窗即自动续跑。
  void _onPlansPopupClosed() {
    if (activeUpgradePrompt != null && waitingForSubscription && !refreshingEntitlements) {
      final now = DateTime.now();
      if (_lastPlansCloseRefresh != null &&
          now.difference(_lastPlansCloseRefresh!) < const Duration(seconds: 1)) {
        return;
      }
      _lastPlansCloseRefresh = now;
      _lastEntitlementFocusCheck = now;
      unawaited(refreshEntitlementsAndResume(silentIfNotReady: true));
    }
  }

  /// 窗口重新获焦或授权小窗关闭时触发轻量复检：
  /// - 等待 OAuth 授权时立即触发一次轮询（后端精准节流，绝不撞击 slow_down）；
  /// - 等待买完订阅时保持 `waitingForSubscription = true` 直至开通生效或关窗，按 3 秒节流自动刷新。
  void onAppWindowFocused() {
    if (oauthDialogOpen && oauthStatus == 'pending' && !_oauthPollInFlight) {
      unawaited(pollOAuthLoginOnce());
      return;
    }
    if (activeUpgradePrompt != null && waitingForSubscription && !refreshingEntitlements) {
      final now = DateTime.now();
      if (_lastEntitlementFocusCheck != null &&
          now.difference(_lastEntitlementFocusCheck!) < const Duration(seconds: 3)) {
        return;
      }
      _lastEntitlementFocusCheck = now;
      unawaited(refreshEntitlementsAndResume(silentIfNotReady: true));
    }
  }

  /// 主动完全关闭系统：先断开 SSE 会话租约与轮询器，再调用 `POST /api/v2/system/shutdown` 安全落盘并彻底退出进程释放 8787 端口。
  Future<bool> shutdownSystem() async {
    if (systemShuttingDown || systemShutdownCompleted) return true;
    systemShuttingDown = true;
    notifyListeners();
    _sessionLease.stop();
    _stopOAuthPoller();
    _stopBoundedPoller();
    _stopResearchPoller();
    try {
      await api.request('/api/v2/system/shutdown', method: 'POST', body: {'confirm': true});
      systemShuttingDown = false;
      systemShutdownCompleted = true;
      notifyListeners();
      _sessionLease.tryCloseWindow();
      return true;
    } catch (e) {
      systemShuttingDown = false;
      notifyListeners();
      showToast('关闭系统请求失败：$e');
      return false;
    }
  }

  @override
  void dispose() {
    _hashRouter.stopListening();
    _sessionLease.stop();
    _stopOAuthPoller();
    _stopBoundedPoller();
    _stopResearchPoller();
    api.close();
    super.dispose();
  }
}
