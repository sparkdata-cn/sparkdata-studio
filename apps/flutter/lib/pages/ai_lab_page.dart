import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/strategy_lego_compiler.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';


part 'ai_lab/ai_lab_workshops.dart';
part 'ai_lab/ai_lab_arena.dart';
part 'ai_lab/ai_lab_dialogs.dart';
/// 3. AI 策略工坊（四大策略研发工坊与蛇形闯关考场）：
/// - 第 1 段：AI 模型协作编排栏（通栏，动态同步设置页全部模型网关）
/// - 第 2 段左：5 张策略流派原型卡（ai-hedge-fund）＋「🧩 积木共创 / 🧬 自由 Prompt」双模式 4 槽乐高工坊（Superalgos）＋ 数据枢纽 8 模块原料实时同步
/// - 第 2 段右：对话共创与研发反馈流（含每轮假设、红队意见、失败记忆召回与折叠式行级代码 Diff）
/// - 第 3 段：RD-Agent / Autoresearch 真闭环有界研发 6 闸门闯关流水线（含 DSR 防过拟合）＋ 终点过关卡高闪自动入库
/// - 第 4 段：本地隔离 Python 沙箱 + Rust 撮合实测表现（透明数据源/执行轨/无未来函数徽章 + DSR/参数 KPI）
class AiLabPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const AiLabPage({super.key, required this.store, required this.p});

  @override
  State<AiLabPage> createState() => _AiLabPageState();
}

class _PromptDnaItem {
  final String code;
  final String icon;
  String name;
  String tagline;
  String strategyKind;
  String prompt;
  List<String> dataTags;
  String regimeFilter;
  String entrySignal;
  String sizingMode;
  String exitRule;
  final String? paidModuleHint;
  final bool isCustom;

  _PromptDnaItem({
    required this.code,
    this.icon = '✦',
    required this.name,
    this.tagline = '自定义基因策略',
    required this.strategyKind,
    required this.prompt,
    required this.dataTags,
    this.regimeFilter = 'ma60_bull',
    this.entrySignal = 'dividend_guard',
    this.sizingMode = 'inv_vol',
    this.exitRule = 'sl_8',
    this.paidModuleHint,
    this.isCustom = false,
  });
}

class _ChatEntry {
  final String role; // 'user' | 'system'
  final String text;
  final String? llmMode; // 'live_llm' | 'offline_heuristic'
  final String? providerUsed;
  final String? reviewerNotes;
  final String? familyWarning;
  final int memoryCount;
  final List<JsonMap> codeDiff;
  final int addedLines;
  final int removedLines;

  _ChatEntry({
    required this.role,
    required this.text,
    this.llmMode,
    this.providerUsed,
    this.reviewerNotes,
    this.familyWarning,
    this.memoryCount = 0,
    this.codeDiff = const [],
    this.addedLines = 0,
    this.removedLines = 0,
  });
}

class _AiLabPageState extends State<AiLabPage> with TickerProviderStateMixin {
  String _orchMode = 'multi'; // single | dual | multi
  String _dnaMode = 'lego'; // lego | prompt
  int _activePreset = 2; // 默认「🛡 红利守卫」
  int _nextDnaSeq = 20;
  String _writerModel = 'DeepSeek-R1';
  String _auditModel = 'Gemini 2.5 Pro';
  String _optModel = 'Qwen-Max';
  // 默认对准公开免 Key 示例标的池（贵州茅台），零 Key 冷启动首次实测即可直接拉取真实日线
  String _selectedSymbol = 'XSHG:600519';
  String _strategyKind = 'dividend_defense';
  int _defaultLookback = 20;
  double _defaultStopLoss = 0.06;

  // 顶部 4 步导流定位锚点（点击步骤条平滑滚动定位）
  final _stepKey1 = GlobalKey();
  final _stepKey2 = GlobalKey();
  final _stepKey3 = GlobalKey();
  final _stepKey4 = GlobalKey();

  // 有界研发游戏化闯关状态机（对接后端持久化异步 Job，支持切页/刷新断点恢复）
  int _maxRounds = 3;
  bool _stopOnPass = true;
  bool _boundedRunning = false;
  int _currentRound = 0;
  int _activeGateIndex = -1; // -1 未在校验 | 0..N-1 正在冲刺该闸门 | N 冲刺终点铸卡
  int _revealedGateCount = -1; // 逐关揭晓进度（-1 表示按静态/全量显示）
  bool _celebratingPass = false;
  int _promotedCount = 0;
  String _lastPromotedName = '';
  String _lastPromotedTier = 'SSS';
  bool _lastRunSssCapped = false;
  String? _lastFailedGateId;
  String? _lastDefeatSummary;
  String _boundedStatusLine = '就绪 · 点击「▶ 启动有界研发」进入后端持久沙箱逐关冲刺（切页/刷新不中断）';
  String? _syncedJobId;
  int _syncedEventCount = 0;
  int _syncedOutcomeRound = 0;
  final Set<int> _expandedDiffIndices = {};
  List<JsonMap> _latestCodeDiff = const [];

  // 数据原料消融 A/B 对比面板状态（默认折叠，独立运行绝不污染 lastBacktest 与编辑框）
  bool _ablationExpanded = false;
  bool _ablationRunning = false;
  String _ablationModule = 'financial';
  JsonMap? _ablationResult;

  // 自定义回测区间、熊牛压力测试预设与日线/分钟线频率切换
  String _btTimeframe = 'daily'; // daily | intraday_60m | intraday_30m
  String _btStressPreset = 'full'; // full | recent_1y | bear_stress | volatile_stress | custom
  final _btStartCtrl = TextEditingController();
  final _btEndCtrl = TextEditingController();

  // 🛠 手搓卡牌工坊状态机（本机隔离沙箱鉴定 + 3D 抽卡自动铸卡）
  static const _handcraftTemplate = '''# SparkData Studio 手搓策略标准模板（本机离线沙箱执行 · 零密钥零上传）
from statistics import mean

def generate_signals(bars, params):
    """输入升序日线列表 bars 与参数 params，返回等长 [0.0~1.0] 目标仓位序列"""
    lookback = max(5, int(params.get("lookback", 20)))
    stop_loss = float(params.get("stop_loss", 0.08))
    signals = []
    peak = 0.0
    for i in range(len(bars)):
        px = float(bars[i]["close"])
        if px > peak:
            peak = px
        if i < lookback:
            signals.append(0.25)
            continue
        ma = mean(float(bars[j]["close"]) for j in range(i - lookback + 1, i + 1))
        w = 0.82 if px > ma else 0.15
        if peak > 0.0 and px < peak * (1.0 - stop_loss):
            w = min(w, 0.20)
        signals.append(round(w, 4))
    return signals
''';

  final _hcNameCtrl = TextEditingController(text: '手搓均线守卫 v1');
  late final TextEditingController _hcCodeCtrl;
  int _hcLookback = 20;
  double _hcStopLoss = 0.08;
  bool _hcAutoMint = true;
  bool _hcRunning = false;
  bool _hcAdapting = false;
  String? _hcAdaptNote;
  String? _hcError;
  JsonMap? _hcResult;
  int _hcRevealNonce = 0;

  // 🌐 多标的 ETF/股票横截面轮动工坊状态机
  static const _portfolioTemplate = '''# SparkData Studio 多标的横截面动量低波轮动标准模板（严格无未来函数）
from statistics import stdev

def generate_weights(universe_bars, params):
    """输入对齐后的多标的行情字典 universe_bars[sym][i]，返回每日目标权重字典列表"""
    syms = list(universe_bars.keys())
    if not syms:
        return []
    n = len(universe_bars[syms[0]])
    lb = max(5, int(params.get("lookback", 20)))
    top_k = max(1, min(len(syms), int(params.get("top_k", 2))))
    rebal = max(1, int(params.get("rebalance_days", 5)))
    out = []
    cur = {}
    for i in range(n):
        if i >= lb and (i - lb) % rebal == 0:
            ranked = []
            for s in syms:
                bars = universe_bars[s]
                c0 = float(bars[i - lb]["close"])
                c1 = float(bars[i]["close"])
                mom = (c1 / c0 - 1.0) if c0 > 0 else 0.0
                rets = [
                    float(bars[j]["close"]) / float(bars[j - 1]["close"]) - 1.0
                    for j in range(i - lb + 1, i + 1)
                    if float(bars[j - 1]["close"]) > 0
                ]
                vol = stdev(rets) if len(rets) > 2 else 0.015
                score = mom / max(vol, 0.008)
                ranked.append((score, mom, s))
            ranked.sort(reverse=True)
            picked = [s for _, mom, s in ranked[:top_k] if mom > -0.015]
            w = (0.92 / len(picked)) if picked else 0.0
            cur = {s: round(w, 4) for s in picked}
        out.append(dict(cur))
    return out
''';

  final Set<String> _pfSelectedSymbols = {'XSHG:510300', 'XSHG:510880', 'XSHG:518880'};
  final Map<String, String> _pfExtraSymbols = {};
  final _pfSearchCtrl = TextEditingController();
  List<JsonMap> _pfSearchHits = [];
  bool _pfSearching = false;
  final _pfNameCtrl = TextEditingController(text: '宽基红利黄金 ETF 轮动 v1');
  late final TextEditingController _pfCodeCtrl;
  int _pfLookback = 20;
  int _pfTopK = 2;
  int _pfRebalDays = 5;
  bool _pfAutoMint = true;
  bool _pfRunning = false;
  String? _pfError;
  JsonMap? _pfResult;
  int _pfRevealNonce = 0;

  late final AnimationController _beamCtrl;
  late final AnimationController _celebrateCtrl;
  late final AnimationController _shakeCtrl;

  final _chatCtrl = TextEditingController();
  final _nameCtrl = TextEditingController(text: '红利守卫 v2');
  late final TextEditingController _codeCtrl;

  late final List<_PromptDnaItem> _dnaList = builtInArchetypes
      .map(
        (a) => _PromptDnaItem(
          code: a.code,
          icon: a.icon,
          name: a.name,
          tagline: a.tagline,
          strategyKind: a.strategyKind,
          prompt: '',
          dataTags: List<String>.from(a.dataTags),
          regimeFilter: a.regimeFilter,
          entrySignal: a.entrySignal,
          sizingMode: a.sizingMode,
          exitRule: a.exitRule,
          paidModuleHint: a.paidModuleHint,
        ),
      )
      .toList();

  static const _officialModulesFallback = <JsonMap>[
    {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true},
    {'code': 'financial', 'name': '财务与基本面', 'ops': 41, 'unlocked': false, 'enabled': false},
    {'code': 'index_sector', 'name': '指数与板块', 'ops': 35, 'unlocked': false, 'enabled': false},
    {'code': 'capital', 'name': '资金与交易', 'ops': 14, 'unlocked': false, 'enabled': false},
    {'code': 'valuation', 'name': '估值与因子', 'ops': 12, 'unlocked': false, 'enabled': false},
    {'code': 'fund', 'name': '基金与 ETF', 'ops': 50, 'unlocked': false, 'enabled': false},
    {'code': 'research', 'name': '一致预期与评级', 'ops': 10, 'unlocked': false, 'enabled': false},
    {'code': 'intraday', 'name': '日内分时行情', 'ops': 8, 'unlocked': false, 'enabled': false},
  ];

  _PromptDnaItem get _currentDna => _dnaList[_activePreset.clamp(0, _dnaList.length - 1)];

  final List<_ChatEntry> _chatLog = [
    _ChatEntry(
      role: 'user',
      text: '按上方乐高积木与流派原型编译确定性 Python 策略，优先在隔离沙箱验证回撤控制与 DSR 防过拟合。',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _beamCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 580));
    _celebrateCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1450));
    _shakeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _codeCtrl = TextEditingController();
    _hcCodeCtrl = TextEditingController(text: _handcraftTemplate);
    _pfCodeCtrl = TextEditingController(text: _portfolioTemplate);
    if (!widget.store.marketConfigured) {
      _selectedSymbol = 'XSHG:600519';
      _pfSelectedSymbols
        ..clear()
        ..addAll(const ['XSHG:600519', 'XSHG:600036', 'XSHG:600900']);
      _pfNameCtrl.text = '白名单蓝筹红利轮动 v1';
    }
    _hydrateSavedPromptTemplates();
    _syncAllArchetypePrompts();
    _compileCurrentLego(updateCode: true);
    _consumePendingLabTransfer();
    _bindStoreCallbacks();
    widget.store.addListener(_syncFromActiveBoundedJob);
    _syncFromActiveBoundedJob(initialRestore: true);
  }

  void _hydrateSavedPromptTemplates() {
    for (final raw in widget.store.promptTemplates) {
      final code = '${raw['code'] ?? ''}'.trim();
      final name = '${raw['name'] ?? ''}'.trim();
      if (name.isEmpty) continue;
      final existingIdx = _dnaList.indexWhere((d) => (code.isNotEmpty && d.code == code) || d.name == name);
      final tags = (raw['data_tags'] as List?)?.map((e) => '$e').toList() ?? ['basic'];
      if (existingIdx >= 0) {
        _dnaList[existingIdx]
          ..name = name
          ..strategyKind = '${raw['strategy_kind'] ?? _dnaList[existingIdx].strategyKind}'
          ..prompt = '${raw['prompt'] ?? _dnaList[existingIdx].prompt}'
          ..dataTags = tags;
      } else {
        _dnaList.add(
          _PromptDnaItem(
            code: code.isEmpty ? '#P-${_nextDnaSeq.toString().padLeft(3, '0')}' : code,
            name: name,
            strategyKind: '${raw['strategy_kind'] ?? 'dividend_defense'}',
            prompt: '${raw['prompt'] ?? ''}',
            dataTags: tags,
            isCustom: true,
          ),
        );
        _nextDnaSeq += 1;
      }
    }
  }

  Future<void> _persistCustomPromptTemplates({String? toastMsg}) async {
    final payload = _dnaList
        .where((d) => d.isCustom || d == _currentDna)
        .map((d) => <String, dynamic>{
              'code': d.code,
              'name': d.name,
              'strategy_kind': d.strategyKind,
              'prompt': d.prompt,
              'data_tags': d.dataTags,
              'is_custom': d.isCustom,
            })
        .toList();
    await widget.store.savePromptTemplates(payload, toastMsg: toastMsg);
  }

  void _scrollToStep(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0.04,
    );
  }

  // 外部从投研部 / 策略资产库跳入时携带的自定义研究标的缓存
  final Map<String, String> _extraLabSymbols = {};

  void _consumePendingLabTransfer() {
    final s = widget.store;
    if (s.pendingLabSymbol != null && s.pendingLabSymbol!.trim().isNotEmpty) {
      final sym = s.pendingLabSymbol!.trim();
      _selectedSymbol = sym;
      final repSym = '${s.currentReport['symbol'] ?? ''}';
      final repName = '${s.currentReport['name'] ?? ''}';
      if (repSym == sym && repName.isNotEmpty) {
        _extraLabSymbols[sym] = repName;
      } else {
        _extraLabSymbols.putIfAbsent(sym, () => sym);
      }
      s.pendingLabSymbol = null;
    }
    if (s.pendingLabModules != null && s.pendingLabModules!.isNotEmpty) {
      final mods = _hubModules();
      final usableCodes = mods
          .where((m) => m['unlocked'] == true && m['enabled'] == true)
          .map((m) => '${m['code']}')
          .toSet();
      final merged = <String>{'basic'};
      for (final c in s.pendingLabModules!) {
        final code = c.trim();
        if (code.isNotEmpty && (usableCodes.isEmpty || usableCodes.contains(code))) {
          merged.add(code);
        }
      }
      _currentDna.dataTags = merged.toList();
      s.pendingLabModules = null;
    }
    if (s.pendingLabStrategyName != null && s.pendingLabStrategyName!.trim().isNotEmpty) {
      final nm = s.pendingLabStrategyName!.trim();
      _nameCtrl.text = nm;
      _hcNameCtrl.text = nm;
      s.pendingLabStrategyName = null;
    }
    if (s.pendingLabHint != null && s.pendingLabHint!.isNotEmpty) {
      _chatCtrl.text = s.pendingLabHint!;
      s.pendingLabHint = null;
    }
    if (s.pendingLabCode != null && s.pendingLabCode!.isNotEmpty) {
      _hcCodeCtrl.text = s.pendingLabCode!;
      _codeCtrl.text = s.pendingLabCode!;
      _hcResult = null;
      _hcError = null;
      s.pendingLabCode = null;
    }
    if (s.pendingLabMode != null && s.pendingLabMode!.isNotEmpty) {
      final rawMode = s.pendingLabMode!;
      _dnaMode = (rawMode == 'ai' || rawMode == 'lego') ? 'lego' : rawMode;
      s.pendingLabMode = null;
    }
  }

  void _syncAllArchetypePrompts() {
    final mods = _hubModules();
    final enabledCodes = mods
        .where((m) => m['unlocked'] == true && m['enabled'] == true)
        .map((m) => '${m['code']}')
        .toSet();
    final enabledNames = mods
        .where((m) => m['unlocked'] == true && m['enabled'] == true)
        .map((m) => '${m['name']}')
        .toList();
    for (final dna in _dnaList) {
      if (dna.prompt.isEmpty) {
        final compiled = compileLegoStrategy(
          archetypeName: dna.name,
          regimeFilter: dna.regimeFilter,
          entrySignal: dna.entrySignal,
          sizingMode: dna.sizingMode,
          exitRule: dna.exitRule,
          enabledModuleNames: enabledNames,
          enabledModuleCodes: enabledCodes,
        );
        dna.prompt = compiled.promptDna;
      }
    }
  }

  void _compileCurrentLego({required bool updateCode}) {
    final mods = _hubModules();
    final enabledCodes = mods
        .where((m) => m['unlocked'] == true && m['enabled'] == true)
        .map((m) => '${m['code']}')
        .toSet();
    final selectedNames = _effectiveSelectedModules().map((m) => '${m['name']}').toList();
    final compiled = compileLegoStrategy(
      archetypeName: _currentDna.name,
      regimeFilter: _currentDna.regimeFilter,
      entrySignal: _currentDna.entrySignal,
      sizingMode: _currentDna.sizingMode,
      exitRule: _currentDna.exitRule,
      enabledModuleNames: selectedNames,
      enabledModuleCodes: enabledCodes,
    );
    _currentDna.prompt = compiled.promptDna;
    _currentDna.strategyKind = compiled.strategyKind;
    _strategyKind = compiled.strategyKind;
    _defaultLookback = compiled.defaultLookback;
    _defaultStopLoss = compiled.defaultStopLoss;
    if (updateCode) {
      _codeCtrl.text = compiled.pythonCode;
    }
  }

  void _bindStoreCallbacks() {
    widget.store.onSavePromptTemplate = () {
      unawaited(
        _persistCustomPromptTemplates(
          toastMsg: '✓ 已将当前策略基因模板「${_currentDna.name}」持久化保存至本机 SQLite',
        ),
      );
    };
    widget.store.onTriggerLabForge = _dispatchPrimaryRun;
    widget.store.onStartBoundedResearch = _dispatchPrimaryRun;
  }

  Future<void> _dispatchPrimaryRun() async {
    if (_dnaMode == 'handcraft') {
      await _runHandcraftEvaluate(widget.store);
      return;
    }
    if (_dnaMode == 'portfolio') {
      await _runPortfolioBacktest(widget.store);
      return;
    }
    await _startBoundedResearch();
  }

  @override
  void didUpdateWidget(covariant AiLabPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      oldWidget.store.removeListener(_syncFromActiveBoundedJob);
      widget.store.addListener(_syncFromActiveBoundedJob);
    }
    _consumePendingLabTransfer();
    _bindStoreCallbacks();
  }

  @override
  void dispose() {
    widget.store.removeListener(_syncFromActiveBoundedJob);
    widget.store.onSavePromptTemplate = null;
    if (widget.store.onTriggerLabForge == _dispatchPrimaryRun) {
      widget.store.onTriggerLabForge = null;
    }
    if (widget.store.onStartBoundedResearch == _dispatchPrimaryRun) {
      widget.store.onStartBoundedResearch = null;
    }
    _beamCtrl.dispose();
    _celebrateCtrl.dispose();
    _shakeCtrl.dispose();
    _chatCtrl.dispose();
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _hcNameCtrl.dispose();
    _hcCodeCtrl.dispose();
    _pfNameCtrl.dispose();
    _pfCodeCtrl.dispose();
    _pfSearchCtrl.dispose();
    _btStartCtrl.dispose();
    _btEndCtrl.dispose();
    super.dispose();
  }

  List<JsonMap> _hubModules() {
    final mods = objects(widget.store.dataHub['modules']);
    return mods.isNotEmpty ? mods : _officialModulesFallback;
  }

  /// 仅返回「既在数据枢纽已开通启用、又被当前基因勾选」的真实有效原料模块。
  List<JsonMap> _effectiveSelectedModules() {
    final mods = _hubModules();
    final enabledMods = mods.where((m) => m['unlocked'] == true && m['enabled'] == true).toList();
    final picked = enabledMods.where((m) => _currentDna.dataTags.contains('${m['code']}')).toList();
    if (picked.isNotEmpty) return picked;
    if (enabledMods.isNotEmpty) return [enabledMods.first];
    return const [];
  }

  String _formatEffectiveDataDeps() {
    final eff = _effectiveSelectedModules();
    if (eff.isEmpty) return '本机缓存切片（未启用数据枢纽模块）';
    return 'SparkData (${eff.map((m) => '${m['name']}').join(' · ')})';
  }

  String _resolveModelName(StudioStore s, String? routeVal, String localVal, String fallbackHint) {
    final models = s.availableModelNames;
    final raw = (routeVal ?? '').trim().isNotEmpty ? routeVal!.trim() : localVal.trim();
    if (raw.isNotEmpty) {
      if (models.contains(raw)) return raw;
      final lower = raw.toLowerCase();
      for (final m in models) {
        final ml = m.toLowerCase();
        if (ml == lower || ml.startsWith(lower) || lower.startsWith(ml)) return m;
      }
      return raw;
    }
    for (final m in models) {
      if (m.toLowerCase().contains(fallbackHint.toLowerCase())) return m;
    }
    return models.isNotEmpty ? models.first : fallbackHint;
  }

  String get _effectiveWriter => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['writer']?.toString(),
        _writerModel,
        'DeepSeek',
      );

  String get _effectiveAudit => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['reviewer']?.toString(),
        _auditModel,
        'Qwen',
      );

  String get _effectiveOpt => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['optimizer']?.toString(),
        _optModel,
        'Qwen',
      );

  String _modelsLabel() {
    if (_orchMode == 'single') return '$_effectiveWriter 单模型';
    if (_orchMode == 'dual') return '$_effectiveWriter × $_effectiveAudit';
    return '$_effectiveWriter × $_effectiveAudit × $_effectiveOpt';
  }

  /// 将后端 SQLite 持久化的异步有界研发任务状态无缝同步到本地游戏化动效与日志流（切页/刷新断点续看）。
  void _syncFromActiveBoundedJob({bool initialRestore = false}) {
    if (!mounted) return;
    final job = widget.store.activeBoundedJob;
    if (job == null) return;
    final jobId = '${job['id'] ?? ''}';
    final status = '${job['status'] ?? ''}';
    final phase = '${job['phase'] ?? ''}';
    final running = status == 'running';
    final curRound = (job['current_round'] as num?)?.toInt() ?? 0;
    final jobMaxRounds = (job['max_rounds'] as num?)?.toInt() ?? _maxRounds;
    final promoted = (job['promoted_count'] as num?)?.toInt() ?? 0;
    final statusLine = '${job['status_line'] ?? _boundedStatusLine}';
    final defeatStr = '${job['last_defeat_summary'] ?? ''}'.trim();
    final events = objects(job['events']);
    final isNewJob = jobId.isNotEmpty && jobId != _syncedJobId;

    if (isNewJob) {
      _syncedJobId = jobId;
      _syncedEventCount = 0;
      _syncedOutcomeRound = 0;
    }

    // 同步新增的后台演化/红队/过闸事件气泡
    if (events.length > _syncedEventCount) {
      for (int i = _syncedEventCount; i < events.length; i++) {
        final ev = events[i];
        final diffList = objects(ev['code_diff']);
        if (diffList.isNotEmpty) {
          _latestCodeDiff = diffList;
        }
        _chatLog.add(
          _ChatEntry(
            role: '${ev['role'] ?? 'system'}',
            text: '${ev['text'] ?? ''}',
            llmMode: ev['llm_mode']?.toString(),
            providerUsed: ev['provider_used']?.toString(),
            reviewerNotes: ev['reviewer_notes']?.toString(),
            familyWarning: ev['family_warning']?.toString(),
            memoryCount: (ev['memory_count'] as num?)?.toInt() ?? 0,
            codeDiff: diffList,
            addedLines: (ev['added_lines'] as num?)?.toInt() ?? 0,
            removedLines: (ev['removed_lines'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      _syncedEventCount = events.length;
    }

    final codeFromJob = '${job['current_code'] ?? ''}'.trim();
    if (codeFromJob.isNotEmpty && _codeCtrl.text != codeFromJob && (running || isNewJob)) {
      _codeCtrl.text = codeFromJob;
    }

    final reduceAnim = mounted ? (MediaQuery.maybeDisableAnimationsOf(context) ?? false) : false;
    if (running && !reduceAnim) {
      if (!_beamCtrl.isAnimating) _beamCtrl.repeat();
    } else {
      if (_beamCtrl.isAnimating) _beamCtrl.stop();
    }

    final hasNewRoundOutcome = job['last_outcome'] is JsonMap && curRound > _syncedOutcomeRound;
    final outcome = job['last_outcome'] is JsonMap ? job['last_outcome'] as JsonMap : null;
    final allPassed = outcome?['all_gates_passed'] == true;

    if (hasNewRoundOutcome) {
      _syncedOutcomeRound = curRound;
      if (allPassed) {
        if (!reduceAnim && !_celebrateCtrl.isAnimating) _celebrateCtrl.repeat();
      } else if (!initialRestore) {
        final gates = objects(outcome?['gate_results']);
        final firstFail = gates.where((g) => g['skipped'] != true && g['passed'] != true).firstOrNull;
        _lastFailedGateId = firstFail?['id']?.toString();
        _shakeCtrl.forward(from: 0);
      }
    }

    final gateCnt = widget.store.ensureGatesInitialized().length;
    final nextActiveIdx = running
        ? (phase == 'backtesting' ? (curRound % math.max(1, gateCnt)).toInt() : 0)
        : (allPassed ? gateCnt : -1);

    setState(() {
      _boundedRunning = running;
      _currentRound = curRound;
      if (jobMaxRounds > 0) _maxRounds = jobMaxRounds;
      _promotedCount = promoted;
      _lastPromotedName = '${job['last_promoted_name'] ?? _lastPromotedName}';
      _lastPromotedTier = '${job['last_promoted_tier'] ?? _lastPromotedTier}';
      _lastRunSssCapped = job['sss_eligible'] == false;
      _celebratingPass = allPassed && promoted > 0;
      _lastDefeatSummary = (!allPassed && defeatStr.isNotEmpty) ? defeatStr : null;
      _boundedStatusLine = statusLine;
      _activeGateIndex = nextActiveIdx;
      _revealedGateCount = -1;
    });
  }

  /// 启动或中止后端持久化「有界研发」任务（切页或刷新浏览器后自动恢复进度，不丢轮次）。
  Future<void> _startBoundedResearch() async {
    final s = widget.store;
    if (_boundedRunning || s.isBoundedJobRunning) {
      await s.cancelBoundedJob();
      return;
    }
    final userMsg = _chatCtrl.text.trim();
    if (userMsg.isNotEmpty) {
      setState(() {
        _chatLog.add(_ChatEntry(role: 'user', text: userMsg));
        _chatCtrl.clear();
      });
    }

    final activeModCodes = _effectiveSelectedModules()
        .map((m) => '${m['code'] ?? 'basic'}')
        .toList();
    if (activeModCodes.isEmpty) {
      activeModCodes.add('basic');
    }

    final activeGates = s.ensureGatesInitialized();
    final closedGateCnt = activeGates.where((g) => g['enabled'] != false || g['locked'] == true).length;

    setState(() {
      _boundedRunning = true;
      _currentRound = 0;
      _activeGateIndex = 0;
      _revealedGateCount = 0;
      _celebratingPass = false;
      _lastFailedGateId = null;
      _lastDefeatSummary = null;
      _lastRunSssCapped = false;
      _boundedStatusLine = '后台任务引擎蓄力中（最多 $_maxRounds 轮 · $closedGateCnt/${activeGates.length} 道闭合闸门 · 切页/刷新不中断）…';
    });
    _celebrateCtrl.stop();
    _shakeCtrl.stop();
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _beamCtrl.repeat();
    }

    final baseName = _nameCtrl.text.trim().isEmpty ? _currentDna.name : _nameCtrl.text.trim();
    final started = await s.startBoundedJob(
      symbol: _selectedSymbol,
      strategyName: baseName,
      promptDna: s.compilePromptDna(_currentDna.prompt),
      userInstruction: userMsg,
      currentCode: _codeCtrl.text,
      strategyKind: _strategyKind,
      dataModules: activeModCodes,
      orchMode: _orchMode,
      writerModel: _effectiveWriter,
      reviewerModel: _effectiveAudit,
      optimizerModel: _orchMode == 'multi' ? _effectiveOpt : '',
      modelsLabel: _modelsLabel(),
      dataDeps: _formatEffectiveDataDeps(),
      maxRounds: _maxRounds,
      stopOnPass: _stopOnPass,
      lookback: _defaultLookback,
      stopLoss: _defaultStopLoss,
      timeframe: _btTimeframe,
      stressPreset: _btStressPreset,
      startDate: _btStartCtrl.text.trim(),
      endDate: _btEndCtrl.text.trim(),
    );
    if (started == null && mounted) {
      _beamCtrl.stop();
      setState(() {
        _boundedRunning = false;
        _activeGateIndex = -1;
        _revealedGateCount = -1;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final bt = s.lastBacktest;
    final hasRun = bt != null;
    final allPassed = bt?['all_gates_passed'] == true;

    final cagrNum = bt != null ? (bt['cagr_pct'] as num).toDouble() : null;
    final cagr = cagrNum != null ? '${cagrNum >= 0 ? '+' : ''}${cagrNum.toStringAsFixed(1)}%' : '--';
    final oos = bt != null ? (bt['oos_sharpe'] as num).toStringAsFixed(2) : '--';
    final maxDd = bt != null ? '${(bt['max_drawdown_pct'] as num).toStringAsFixed(1)}%' : '--';
    final rawCurvePts = objects(bt?['curve']);
    final curve = rawCurvePts.isNotEmpty
        ? rawCurvePts.map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList()
        : (bt?['equity_curve'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];
    final bench = rawCurvePts.isNotEmpty
        ? rawCurvePts.map((pt) => (pt['benchmark_nav'] as num? ?? 1.0).toDouble()).toList()
        : (bt?['benchmark_curve'] as List?)?.map((e) => (e as num).toDouble()).toList() ?? const <double>[];

    final gateResults = bt != null ? objects(bt['gate_results']) : <JsonMap>[];
    final displayGates = s.ensureGatesInitialized();
    final fair = s.evaluateGatesFairness();
    final closedGateCnt = displayGates.where((g) => g['enabled'] != false || g['locked'] == true).length;
    final openGateCnt = displayGates.length - closedGateCnt;
    final closedGateResults = gateResults.where((g) => g['skipped'] != true).toList();
    final passedClosedCnt = closedGateResults.where((g) => g['passed'] == true).length;
    final hubModules = _hubModules();
    final effectiveDeps = _effectiveSelectedModules();
    final enabledCodes = hubModules
        .where((m) => m['unlocked'] == true && m['enabled'] == true)
        .map((m) => '${m['code']}')
        .toSet();

    // 动态同步交易标的池 + 免 Key 模式优先保证公开白名单标的（XSHG:600519）可选且默认选中
    final symbolOptions = <String, String>{};
    if (!s.marketConfigured) {
      symbolOptions['XSHG:600519'] = '贵州茅台';
      symbolOptions['XSHG:600036'] = '招商银行';
      symbolOptions['XSHG:600900'] = '长江电力';
    }
    for (final item in s.symbolPool) {
      final sym = '${item['symbol'] ?? ''}';
      final nm = '${item['name'] ?? sym}';
      if (sym.isNotEmpty) symbolOptions[sym] = nm;
    }
    _extraLabSymbols.forEach((sym, nm) => symbolOptions.putIfAbsent(sym, () => nm));
    if (symbolOptions.isEmpty) {
      symbolOptions.addAll(const {
        'XSHG:600519': '贵州茅台',
        'XSHG:600036': '招商银行',
        'XSHG:600900': '长江电力',
        'XSHG:510300': '沪深300ETF',
        'XSHE:159915': '创业板ETF',
      });
    }
    if (!symbolOptions.containsKey(_selectedSymbol)) {
      _selectedSymbol = (!s.marketConfigured && symbolOptions.containsKey('XSHG:600519'))
          ? 'XSHG:600519'
          : symbolOptions.keys.first;
    }

    final isDefeatState = !_boundedRunning && hasRun && !allPassed && _lastDefeatSummary != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 34),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1380),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部 4 步结构化导流条（以版面引导步骤，零文字噪音） ====================
              _buildStepProgressRail(p, hasRun: hasRun, allPassed: allPassed),
              const SizedBox(height: 14),

              // ==================== STEP 01：AI 模型协作编排栏 ====================
              Container(
                key: _stepKey1,
                padding: const EdgeInsets.fromLTRB(20, 15, 20, 15),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.55, 0),
                    radius: 1.05,
                    colors: [p.violetSoft.withValues(alpha: p.isDark ? 0.56 : 0.40), p.surface],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _stepBadge(p, '01'),
                        const SizedBox(width: 9),
                        Text('AI 模型协作编排', style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        const SizedBox(width: 10),
                        MiniTag.tone(p, '同步设置页网关', 'muted'),
                        const Spacer(),
                        MiniTag.tone(p, '支持 Ollama 本地免费模型', 'muted'),
                      ],
                    ),
                    const SizedBox(height: 13),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: p.input,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.borderSubtle),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _modeTab(p, 'single', '单模型'),
                              _modeTab(p, 'dual', '双模型攻防'),
                              _modeTab(p, 'multi', '多模型协作'),
                            ],
                          ),
                        ),
                        _agentChip(p, s, '策略撰稿', _effectiveWriter, p.violet, p.violetLine, (v) {
                          setState(() => _writerModel = v);
                          s.saveRoleRoutes({...s.roleRoutes, 'writer': v});
                        }),
                        if (_orchMode != 'single') ...[
                          Text('→', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textMuted)),
                          _agentChip(p, s, '红队挑刺', _effectiveAudit, p.emerald, p.emeraldLine, (v) {
                            setState(() => _auditModel = v);
                            s.saveRoleRoutes({...s.roleRoutes, 'reviewer': v});
                          }),
                        ],
                        if (_orchMode == 'multi') ...[
                          Text('→', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textMuted)),
                          _agentChip(p, s, '精简压参', _effectiveOpt, p.cyan, p.cyanLine, (v) {
                            setState(() => _optModel = v);
                            s.saveRoleRoutes({...s.roleRoutes, 'optimizer': v});
                          }),
                        ],
                        InkWell(
                          onTap: () => s.selectNav(7),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7.5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: p.borderStrong),
                            ),
                            child: Text('＋ 配置模型网关', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _stepFlowDivider(p, active: true),

              // ==================== STEP 02：100% 全页通栏策略共创工坊（固定三区顶栏零跳位、无代号徽章） ====================
              KeyedSubtree(
                key: _stepKey2,
                child: StudioPanel(
                  p: p,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildSection2Header(p, s),
                      const SizedBox(height: 16),

                      if (_dnaMode == 'handcraft') ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 52,
                              child: _buildHandcraftLeftBody(p, s, symbolOptions, hubModules, enabledCodes, effectiveDeps),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              flex: 48,
                              child: _buildHandcraftRightPanel(p, s, embedded: true),
                            ),
                          ],
                        ),
                      ] else if (_dnaMode == 'portfolio') ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 52,
                              child: _buildPortfolioLeftBody(p, s, symbolOptions),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              flex: 48,
                              child: _buildPortfolioRightPanel(p, s, embedded: true),
                            ),
                          ],
                        ),
                      ] else ...[
                        // 全宽等分 5 列流派原型卡（自创基因规整续排）
                        _buildArchetypeGrid(p, s, enabledCodes),
                        const SizedBox(height: 14),

                        // 4 槽乐高工坊（宽屏 4 列一字排开） OR 自由 Prompt 基因宽画布
                        if (_dnaMode == 'lego') ...[
                          _buildLegoFourSlotGrid(p, s, enabledCodes),
                          const SizedBox(height: 12),
                          InkWell(
                            onTap: () => setState(() => _dnaMode = 'prompt'),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                              decoration: BoxDecoration(
                                color: p.input,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  MiniTag.tone(p, '实时编译 DNA', 'violet'),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      s.compilePromptDna(_currentDna.prompt),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11.6, color: p.textSecondary, height: 1.45),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text('查看全文 ›', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.brandAccent)),
                                ],
                              ),
                            ),
                          ),
                        ] else ...[
                          InkWell(
                            onTap: () => _openPromptDnaDialog(context, p, createNew: false),
                            borderRadius: BorderRadius.circular(11),
                            child: Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(minHeight: 116),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: p.input,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: p.borderStrong),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      MiniTag.tone(p, '📜 实时宪法编译 DNA（零占位符残留）', 'violet'),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '已将个人交易宪法、风控红线与生效市场规则注入 Prompt 上下文',
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, color: p.textMuted),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    s.compilePromptDna(_currentDna.prompt),
                                    style: TextStyle(fontSize: 12.6, color: p.textPrimary, height: 1.58),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: StudioBtn(
                              p: p,
                              label: '✎ 编辑 Prompt 正文',
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                              onTap: () => _openPromptDnaDialog(context, p, createNew: false),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),

                        // ★ 100% 真实同步数据枢纽 8 大 SparkData 数据原料卡（通栏舒展排布） ★
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '绑定 SparkData 数据原料（实时同步数据枢纽 · 已选 ${effectiveDeps.length}/${enabledCodes.length} 可用模块）：',
                                style: TextStyle(fontSize: 11.6, color: p.textMuted),
                              ),
                            ),
                            InkWell(
                              onTap: () => s.selectNav(1),
                              child: Text('管理原料卡 ↗', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.brandAccent)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 7,
                          children: hubModules.map((m) {
                            final code = '${m['code'] ?? ''}';
                            final name = '${m['name'] ?? code}';
                            final unlocked = m['unlocked'] == true;
                            final enabled = m['enabled'] == true;
                            final isUsable = unlocked && enabled;
                            final selected = isUsable && _currentDna.dataTags.contains(code);

                            final label = !unlocked
                                ? '🔒 $name'
                                : (!enabled
                                    ? '○ $name (未点亮)'
                                    : (selected ? '✓ $name' : '＋ $name'));
                            final tone = !unlocked
                                ? 'amber'
                                : (!enabled ? 'muted' : (selected ? 'green' : 'cyan'));

                            return InkWell(
                              onTap: () {
                                if (!unlocked) {
                                  s.showToast('🔒「$name」在数据枢纽尚未开通，请先前往数据枢纽或设置页配置 API Key 解锁');
                                  return;
                                }
                                if (!enabled) {
                                  s.showToast('「$name」已在数据枢纽停用，请先前往数据枢纽点亮启用后再绑定');
                                  return;
                                }
                                setState(() {
                                  if (_currentDna.dataTags.contains(code)) {
                                    final remaining = _currentDna.dataTags.where((c) => enabledCodes.contains(c)).length;
                                    if (remaining > 1) {
                                      _currentDna.dataTags.remove(code);
                                    } else {
                                      s.showToast('至少需保留 1 个已启用的 SparkData 数据原料');
                                    }
                                  } else {
                                    _currentDna.dataTags.add(code);
                                  }
                                });
                              },
                              borderRadius: BorderRadius.circular(99),
                              child: MiniTag.tone(p, label, tone),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // 挪至共创区正下方的 100% 通栏「💬 对话共创与研发反馈」（仅积木/Prompt 共创模式展示）
              if (_dnaMode == 'lego' || _dnaMode == 'prompt') ...[
                const SizedBox(height: 12),
                _buildCoCreationFeedbackPanel(p, symbolOptions),
              ],

              _stepFlowDivider(p, active: _boundedRunning || hasRun),

              // ==================== STEP 03：高燃「策略闯关」蛇形双向流水线（支持大门敞开、拆除、恢复默认、SSS公平性） ====================
              AnimatedContainer(
                key: _stepKey3,
                duration: const Duration(milliseconds: 280),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.82, 0.08),
                    radius: 1.05,
                    colors: [
                      _celebratingPass
                          ? const Color(0x40EAB308)
                          : (_boundedRunning
                              ? p.cyanSoft.withValues(alpha: p.isDark ? 0.45 : 0.36)
                              : (isDefeatState
                                  ? p.coralSoft.withValues(alpha: p.isDark ? 0.34 : 0.28)
                                  : p.goldSoft.withValues(alpha: p.isDark ? 0.32 : 0.25))),
                      p.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: _celebratingPass
                        ? const Color(0xCCEAB308)
                        : (_boundedRunning
                            ? p.cyan.withValues(alpha: 0.78)
                            : (isDefeatState ? p.coralLine : p.borderSubtle)),
                    width: (_celebratingPass || _boundedRunning || isDefeatState) ? 1.6 : 1.0,
                  ),
                  boxShadow: _celebratingPass
                      ? const [BoxShadow(color: Color(0x3AEAB308), blurRadius: 26, offset: Offset(0, 6))]
                      : (_boundedRunning
                          ? [BoxShadow(color: p.cyan.withValues(alpha: 0.20), blurRadius: 22, offset: const Offset(0, 5))]
                          : null),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶条：流水线标题 + SSS 公平性考场徽章 + 有界研发控制条 + 增删/恢复默认闸门
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 9,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _stepBadge(p, '03'),
                            Text('策略闯关', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                            Tooltip(
                              message: fair.sssEligible
                                  ? '保留并闭合全部 6 道官方基准闸门（新增闭合自创闸门属加严考场），全过闸保底定 S 级，高夏普低回撤可直晋 SS / SSS 级'
                                  : fair.reason,
                              child: MiniTag.tone(
                                p,
                                fair.sssEligible
                                    ? (displayGates.length > 6
                                        ? '🏅 加严考场 · 过闸定 S · 可冲刺 SS / SSS ($closedGateCnt/${displayGates.length})'
                                        : '🏅 标准考场 · 过闸定 S · 可冲刺 SS / SSS ($closedGateCnt/${displayGates.length})')
                                    : '⚖ 降级考场 · 最高 A 级 ($closedGateCnt 闭合${openGateCnt > 0 ? ' / $openGateCnt 敞开' : ''})',
                                fair.sssEligible ? 'gold' : 'amber',
                              ),
                            ),
                          ],
                        ),

                        // 有界研发控制条
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // 最多 ( N ) 轮
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: p.input,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: p.borderStrong),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('最多', style: TextStyle(fontSize: 11.8, color: p.textSecondary)),
                                  const SizedBox(width: 6),
                                  DropdownButtonHideUnderline(
                                    child: DropdownButton<int>(
                                      value: _maxRounds,
                                      isDense: true,
                                      dropdownColor: p.surface,
                                      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                                      items: const [1, 2, 3, 5, 10, 15, 20]
                                          .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                                          .toList(),
                                      onChanged: _boundedRunning
                                          ? null
                                          : (v) {
                                              if (v != null) {
                                                setState(() => _maxRounds = v);
                                                if (v >= 10) {
                                                  s.showToast('已设定最多 $v 轮策略闯关，建议保持勾选「过闸即停」以节省模型额度');
                                                }
                                              }
                                            },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text('轮', style: TextStyle(fontSize: 11.8, color: p.textSecondary)),
                                ],
                              ),
                            ),

                            // ☑ 过闸即停
                            InkWell(
                              onTap: _boundedRunning ? null : () => setState(() => _stopOnPass = !_stopOnPass),
                              borderRadius: BorderRadius.circular(9),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _stopOnPass ? p.violetSoft : p.input,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: _stopOnPass ? p.violetLine : p.borderStrong),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _stopOnPass ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                      size: 15,
                                      color: _stopOnPass ? p.violet : p.textMuted,
                                    ),
                                    const SizedBox(width: 5),
                                    Text('过闸即停', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  ],
                                ),
                              ),
                            ),

                            // ▶ 启动有界研发 / ⏹ 中止
                            StudioBtn(
                              p: p,
                              label: _boundedRunning ? '⏹ 中止（第 $_currentRound/$_maxRounds 轮）' : '▶ 启动有界研发',
                              variant: _boundedRunning ? 'coral' : 'cta',
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7.5),
                              onTap: _startBoundedResearch,
                            ),

                            Tooltip(
                              message: displayGates.length >= 10
                                  ? '已达 10 道闸门上限，请先拆除任意闸门或恢复默认'
                                  : '新增自定义硬闸门（上限 10 道，超出当前行自动折行向右下方反向衔接）',
                              child: StudioBtn(
                                p: p,
                                label: '＋ 自创闸门 (${displayGates.length}/10)',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                onTap: _boundedRunning ? null : () => _openAddGateDialog(context, p),
                              ),
                            ),

                            Tooltip(
                              message: '一键还原全部 6 道官方标准闭合闸门，防止误删并重开 S / SS / SSS 冲刺资格',
                              child: StudioBtn(
                                p: p,
                                label: '↺ 恢复默认闸门',
                                variant: fair.isModifiedFromDefault ? 'gold' : 'ghost',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                onTap: _boundedRunning
                                    ? null
                                    : () {
                                        s.resetDefaultGates();
                                        setState(() {
                                          _lastFailedGateId = null;
                                          _lastDefeatSummary = null;
                                        });
                                      },
                              ),
                            ),

                            MiniTag.tone(
                              p,
                              '🏆 过闸晋级 $_promotedCount 项',
                              _promotedCount > 0 ? 'gold' : 'muted',
                            ),
                          ],
                        ),
                      ],
                    ),

                    // 当公平性封顶 S 级时，给出清晰诚实的单行提示与快捷恢复入口
                    if (!fair.sssEligible) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7.5),
                        decoration: BoxDecoration(
                          color: p.amberSoft.withValues(alpha: p.isDark ? 0.38 : 0.65),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: p.amberLine),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.balance_rounded, size: 15, color: p.amber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '公平性规则：${fair.reason}',
                                style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w700, color: p.textPrimary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            InkWell(
                              onTap: _boundedRunning ? null : () => s.resetDefaultGates(),
                              child: Text(
                                '↺ 一键恢复默认重开 S / SS / SSS 资格',
                                style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w800, color: p.amber),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 11),

                    // 有界研发状态横条（冲刺态激活霓虹脉冲边框与进度感知）
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8.5),
                      decoration: BoxDecoration(
                        color: _boundedRunning
                            ? p.cyanSoft.withValues(alpha: p.isDark ? 0.34 : 0.55)
                            : p.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _boundedRunning
                              ? p.cyanLine
                              : (_celebratingPass ? p.emeraldLine : (isDefeatState ? p.coralLine : p.borderSubtle)),
                        ),
                      ),
                      child: Row(
                        children: [
                          _boundedRunning
                              ? PulsingBeacon(color: p.cyan, size: 7.5)
                              : StudioDot(
                                  color: _celebratingPass ? p.emerald : (isDefeatState ? p.coral : p.textMuted),
                                  size: 7.5,
                                ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              '闯关态势：$_boundedStatusLine',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                            ),
                          ),
                          if (_boundedRunning) ...[
                            const SizedBox(width: 8),
                            ThinkingPulseDots(color: p.cyan, size: 4.8),
                          ],
                        ],
                      ),
                    ),

                    // 🏆 过闸胜利喜报条（成功入库策略资产库时高光呈现）
                    if (_celebratingPass && _lastPromotedName.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [p.emeraldSoft, p.goldSoft],
                          ),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: p.goldLine, width: 1.4),
                          boxShadow: const [BoxShadow(color: Color(0x28EAB308), blurRadius: 16, offset: Offset(0, 4))],
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '🏆 破闸胜利！「$_lastPromotedName」评定「${StrategyTierSpec.shortLabel(_lastPromotedTier)}」${_lastRunSssCapped ? '（自定义放宽考场公平性封顶最高 A 级）' : ''}已自动铸卡入库策略资产库！',
                                style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w900, color: p.textPrimary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            StudioBtn(
                              p: p,
                              label: '前往策略资产库查看 →',
                              variant: 'gold',
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              onTap: () => s.selectNav(3),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // 💥 未过闸挫败拦截条（带物理震动反馈与快速调优入口）
                    if (isDefeatState) ...[
                      const SizedBox(height: 10),
                      AnimatedBuilder(
                        animation: _shakeCtrl,
                        builder: (context, child) {
                          final t = _shakeCtrl.value;
                          final dx = t > 0 && t < 1 ? math.sin(t * 5 * math.pi) * (1 - t) * 7.0 : 0.0;
                          return Transform.translate(offset: Offset(dx, 0), child: child);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [p.coralSoft, p.elevated],
                            ),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: p.coralLine, width: 1.35),
                          ),
                          child: Row(
                            children: [
                              PulsingBeacon(color: p.coral, size: 7.5),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '💥 闯关受阻：$_lastDefeatSummary · 禁止铸卡入库（可调整积木参数，或将非关键自创闸门设为「大门敞开」再试）',
                                  style: TextStyle(fontSize: 12.1, fontWeight: FontWeight.w800, color: p.textPrimary),
                                ),
                              ),
                              const SizedBox(width: 10),
                              StudioBtn(
                                p: p,
                                label: '↑ 回 02 调积木',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                                onTap: () => _scrollToStep(_stepKey2),
                              ),
                              const SizedBox(width: 6),
                              StudioBtn(
                                p: p,
                                label: '▶ 再冲一轮',
                                variant: 'coral',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                                onTap: _startBoundedResearch,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),

                    // ★ 蛇形双向折行游戏式闯关赛道（每行固定槽位，右侧/左侧 U 型流光弯道无缝衔接，永不顶出视野！） ★
                    _buildSnakePipeline(
                      p: p,
                      s: s,
                      displayGates: displayGates,
                      gateResults: gateResults,
                      hasRun: hasRun,
                      allPassed: allPassed,
                      passedClosedCnt: passedClosedCnt,
                      closedTotalCnt: closedGateCnt,
                      openGateCnt: openGateCnt,
                      sssEligible: fair.sssEligible,
                      cagr: cagr,
                      oos: oos,
                      maxDd: maxDd,
                      tier: _celebratingPass
                          ? _lastPromotedTier
                          : '${bt?['suggested_tier'] ?? (fair.sssEligible ? 'S' : 'A')}',
                    ),
                  ],
                ),
              ),
              _stepFlowDivider(p, active: hasRun),

              // ==================== STEP 04：本地沙箱实测表现（100% 通栏高清宽幅回测仪表） ====================
              KeyedSubtree(
                key: _stepKey4,
                child: StudioPanel(
                p: p,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _stepBadge(p, '04'),
                              Text('本地沙箱实测表现（0 额度消耗）', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                              MiniTag.tone(p, '${symbolOptions[_selectedSymbol] ?? _selectedSymbol} ($_selectedSymbol)', 'cyan'),
                              _dataSourceBadge(p, bt?['data_source'] as String?),
                              _signalEngineBadge(p, bt),
                              if (bt != null)
                                MiniTag.tone(
                                  p,
                                  bt['lookahead_clean'] == false ? '✕ 拦截未来函数' : '✓ 因果无未来函数',
                                  bt['lookahead_clean'] == false ? 'red' : 'green',
                                ),
                              ConceptTooltip(p: p, term: 'DSR'),
                              ConceptTooltip(p: p, term: 'Holdout 盲测'),
                              ConceptTooltip(p: p, term: '证据等级'),
                              ConceptTooltip(p: p, term: 'PIT'),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            StudioBtn(
                              p: p,
                              label: _ablationExpanded ? '▾ 收起原料消融 A/B' : '⚗ 原料消融 A/B 对比',
                              variant: _ablationExpanded ? 'gold' : 'cta',
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                              onTap: () => setState(() => _ablationExpanded = !_ablationExpanded),
                            ),
                            StudioBtn(
                              p: p,
                              label: '</> 查看 / 编辑策略源码',
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                              onTap: () => _openCodeEditorDialog(context, p, symbolOptions),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // 频率切换（日线 / 60m / 30m） + 区间压力测试（全样本 / 近1年 / 熊市压测 / 高波震荡 / 自定义起止日期）
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: p.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.borderSubtle),
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('频率：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textMuted)),
                              for (final tf in const [('daily', '日线 1D'), ('intraday_60m', '60分钟'), ('intraday_30m', '30分钟')])
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: InkWell(
                                    onTap: () => setState(() => _btTimeframe = tf.$1),
                                    borderRadius: BorderRadius.circular(99),
                                    child: MiniTag.tone(p, tf.$2, _btTimeframe == tf.$1 ? 'cyan' : 'muted'),
                                  ),
                                ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('区间压测：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textMuted)),
                              for (final wp in const [
                                ('full', '全样本'),
                                ('recent_1y', '近1年'),
                                ('bear_stress', '熊市回撤段'),
                                ('volatile_stress', '高波震荡段'),
                                ('custom', '自定义日期'),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: InkWell(
                                    onTap: () => setState(() => _btStressPreset = wp.$1),
                                    borderRadius: BorderRadius.circular(99),
                                    child: MiniTag.tone(p, wp.$2, _btStressPreset == wp.$1 ? 'violet' : 'muted'),
                                  ),
                                ),
                            ],
                          ),
                          if (_btStressPreset == 'custom') ...[
                            SizedBox(
                              width: 112,
                              child: TextField(
                                controller: _btStartCtrl,
                                style: TextStyle(fontSize: 11.4, color: p.textPrimary),
                                decoration: InputDecoration(
                                  hintText: '2024-06-01',
                                  hintStyle: TextStyle(fontSize: 11, color: p.textMuted),
                                  isDense: true,
                                  filled: true,
                                  fillColor: p.input,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                                ),
                              ),
                            ),
                            Text('~', style: TextStyle(fontSize: 12, color: p.textMuted)),
                            SizedBox(
                              width: 112,
                              child: TextField(
                                controller: _btEndCtrl,
                                style: TextStyle(fontSize: 11.4, color: p.textPrimary),
                                decoration: InputDecoration(
                                  hintText: '2026-12-01',
                                  hintStyle: TextStyle(fontSize: 11, color: p.textMuted),
                                  isDense: true,
                                  filled: true,
                                  fillColor: p.input,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                                ),
                              ),
                            ),
                          ],
                          StudioBtn(
                            p: p,
                            label: s.busy ? '压测计算中…' : '▶ 按此区间实测',
                            variant: 'emerald',
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                            onTap: s.busy
                                ? null
                                : () {
                                    final activeMods = _effectiveSelectedModules()
                                        .map((m) => '${m['code'] ?? 'basic'}')
                                        .toList();
                                    s.runBacktest(
                                      symbol: _selectedSymbol,
                                      strategyKind: _strategyKind,
                                      code: _codeCtrl.text,
                                      lookback: _defaultLookback,
                                      stopLoss: _defaultStopLoss,
                                      slippageBps: 5.0,
                                      dataModules: activeMods.isEmpty ? const ['basic'] : activeMods,
                                      timeframe: _btTimeframe,
                                      stressPreset: _btStressPreset,
                                      startDate: _btStartCtrl.text.trim(),
                                      endDate: _btEndCtrl.text.trim(),
                                    );
                                  },
                          ),
                          if (bt != null && '${bt['window_label'] ?? ''}'.isNotEmpty)
                            Builder(
                              builder: (_) {
                                final tfLabel = '${bt['timeframe_label'] ?? '日线 1D'}';
                                final synced = _btTimeframe == 'daily'
                                    ? tfLabel.startsWith('日线')
                                    : tfLabel.contains(_btTimeframe == 'intraday_60m' ? '60' : '30');
                                return MiniTag.tone(
                                  p,
                                  synced
                                      ? '$tfLabel · ${bt['window_label']} (${bt['bar_count'] ?? curve.length}根)'
                                      : '上次结果：$tfLabel · 已切频率请点击重测',
                                  synced ? 'muted' : 'amber',
                                );
                              },
                            ),
                          if (bt != null && '${bt['corr_method'] ?? ''}'.isNotEmpty)
                            MiniTag.tone(
                              p,
                              bt['corr_method'] == 'pearson_daily_returns'
                                  ? '相关性：皮尔逊日收益矩阵 (${bt['corr_peer_count'] ?? 0}卡)'
                                  : '相关性：主动超额独立度',
                              'cyan',
                            ),
                        ],
                      ),
                    ),
                    if (_ablationExpanded) ...[
                      const SizedBox(height: 14),
                      _buildAblationPanel(p, s, symbolOptions),
                    ],
                    if (bt != null) ...[
                      const SizedBox(height: 12),
                      _buildEvidenceChainStrip(p, bt),
                      if (!_isResultMintable(bt)) ...[
                        const SizedBox(height: 10),
                        _buildMintBlockedBanner(p, s, bt),
                      ],
                    ],
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: _miniKpi(
                            p,
                            '年化收益',
                            cagr,
                            cagrNum == null ? p.textMuted : (cagrNum >= 0 ? p.emerald : p.coral),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: _miniKpi(p, '样本外 OOS 夏普', oos, hasRun ? p.textPrimary : p.textMuted)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _miniKpi(
                            p,
                            '历史最大回撤',
                            maxDd,
                            !hasRun
                                ? p.textMuted
                                : (((bt['max_drawdown_pct'] as num? ?? 0).abs() > 15)
                                    ? p.coral
                                    : (((bt['max_drawdown_pct'] as num? ?? 0).abs() > 10) ? p.amber : p.emerald)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _miniKpi(
                            p,
                            'DSR 防过拟合 / 参数',
                            bt != null
                                ? '${((bt['dsr_prob'] as num?) ?? 0.0).toStringAsFixed(2)} · ${bt['param_count'] ?? 2} 参'
                                : '-- · 待实测',
                            bt == null
                                ? p.textMuted
                                : (((bt['dsr_prob'] as num?) ?? 0.0) >= 0.55 ? p.emerald : p.amber),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (bt != null) ...[
                      Builder(
                        builder: (_) {
                          final btTierReport = bt['tier_report'] is JsonMap
                              ? bt['tier_report'] as JsonMap
                              : StrategyTierSpec.resolveTierReport({
                                  ...bt,
                                  'tier': bt['suggested_tier'] ?? (allPassed ? (fair.sssEligible ? 'S' : 'A') : 'B'),
                                  'cagr': bt['cagr_pct'],
                                  'max_dd': bt['max_drawdown_pct'],
                                });
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: TierPromotionRadar(
                              p: p,
                              compact: true,
                              tierReport: btTierReport,
                              onSprintUpgrade: () {
                                final nextTier = '${btTierReport['next_tier'] ?? ''}'.trim();
                                if (nextTier == '👑 王冠 SSS') {
                                  s.showToast('当前回测已达 SSS 传说上限！前往策略资产库启动满 30 交易日孵化即可加冕王冠 SSS');
                                  return;
                                }
                                final hint = '${btTierReport['upgrade_prompt_hint'] ?? ''}'.trim();
                                final missing = (btTierReport['missing_requirements'] as List?)
                                        ?.map((e) => '$e')
                                        .join('；') ??
                                    '';
                                setState(() {
                                  _dnaMode = 'lego';
                                  _chatCtrl.text = hint.isNotEmpty
                                      ? hint
                                      : '请基于当前策略源码定向攻克晋升 $nextTier 级的差值短板：$missing。严禁引入未来函数，自由参数 ≤ 5 个。';
                                });
                                _scrollToStep(_stepKey2);
                                s.showToast('🔥 已自动填入冲刺 $nextTier 级的定向优化指令，点击「▶ 送入闯关」即可冲刺升阶');
                              },
                            ),
                          );
                        },
                      ),
                    ],
                    if (hasRun && curve.length >= 2) ...[
                      Builder(
                        builder: (_) {
                          final rawDates = rawCurvePts
                              .map((pt) => '${pt['date'] ?? ''}')
                              .where((d) => d.isNotEmpty)
                              .toList();
                          List<String> xLabels;
                          if (rawDates.length >= 4) {
                            String fmtD(String s) => s.length >= 10 ? s.substring(2, 10) : s;
                            xLabels = [
                              fmtD(rawDates.first),
                              fmtD(rawDates[rawDates.length ~/ 3]),
                              fmtD(rawDates[(rawDates.length * 2) ~/ 3]),
                              fmtD(rawDates.last),
                            ];
                          } else if (rawDates.isNotEmpty) {
                            xLabels = rawDates.take(4).toList();
                          } else {
                            xLabels = const ['起点', '中段', '末端'];
                          }
                          return LineCurveChart(
                            p: p,
                            values: curve,
                            benchmark: bench,
                            labels: xLabels,
                            lineColor: p.emerald,
                            height: 256,
                          );
                        },
                      ),
                      if (objects(bt['regime_stress']).isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            for (int i = 0; i < objects(bt['regime_stress']).length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(
                                child: Builder(
                                  builder: (_) {
                                    final item = objects(bt['regime_stress'])[i];
                                    final sr = (item['strategy_return_pct'] as num? ?? 0).toDouble();
                                    final br = (item['benchmark_return_pct'] as num? ?? 0).toDouble();
                                    final dd = (item['max_dd_pct'] as num? ?? 0).toDouble();
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: p.elevated,
                                        borderRadius: BorderRadius.circular(9),
                                        border: Border.all(color: p.borderSubtle),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  '${item['regime']} (${item['bars']}根)',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                                                ),
                                                Text(
                                                  '基准 ${br >= 0 ? '+' : ''}${br.toStringAsFixed(1)}% · 回撤 ${dd.toStringAsFixed(1)}%',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 10.2, color: p.textMuted),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Text(
                                            '${sr >= 0 ? '+' : ''}${sr.toStringAsFixed(1)}%',
                                            style: TextStyle(
                                              fontSize: 13.2,
                                              fontWeight: FontWeight.w800,
                                              color: sr >= 0 ? p.emerald : p.coral,
                                              fontFeatures: const [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ] else
                      Container(
                        height: 224,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          color: p.elevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.borderSubtle),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.science_outlined, size: 32, color: p.textMuted),
                            const SizedBox(height: 10),
                            Text(
                              '尚未运行本地沙箱实测（拒绝展示预设假曲线）',
                              style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w800, color: p.textPrimary),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '完成上方策略拼装后点击启动，隔离 Python 沙箱与 Rust 确定性撮合将即时输出真实收益曲线与基准对比',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11.6, color: p.textMuted),
                            ),
                            const SizedBox(height: 12),
                            StudioBtn(
                              p: p,
                              label: '▶ 立即启动策略闯关实测',
                              variant: 'cta',
                              onTap: _boundedRunning ? null : _startBoundedResearch,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              ),
              const SizedBox(height: 6),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  void _update(VoidCallback fn) => setState(fn);

  /// 顶部 4 步结构化导流条：用清晰视觉步骤引导用户自上而下完成「选模型 → 配策略 → 策略闯关 → 沙箱实测」。
  Widget _buildStepProgressRail(
    StudioPalette p, {
    required bool hasRun,
    required bool allPassed,
  }) {
    final activeStep = _boundedRunning ? 3 : (hasRun ? 4 : 2);
    final steps = <(int, String, String, GlobalKey)>[
      (1, '01', '选模型', _stepKey1),
      (2, '02', '配策略', _stepKey2),
      (3, '03', '策略闯关', _stepKey3),
      (4, '04', '沙箱实测', _stepKey4),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        children: [
          for (int i = 0; i < steps.length; i++) ...[
            Expanded(
              child: InkWell(
                onTap: () => _scrollToStep(steps[i].$4),
                borderRadius: BorderRadius.circular(9),
                child: Builder(
                  builder: (_) {
                    final idx = steps[i].$1;
                    final done = idx == 1 ||
                        (idx == 2 && (hasRun || _boundedRunning)) ||
                        (idx == 3 && hasRun && allPassed) ||
                        (idx == 4 && hasRun);
                    final current = idx == activeStep;
                    final accent = done ? p.emerald : (current ? p.brandAccent : p.textMuted);
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                      decoration: BoxDecoration(
                        color: current
                            ? p.violetSoft.withValues(alpha: p.isDark ? 0.55 : 0.72)
                            : (done ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.28 : 0.42) : p.elevated),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: current ? p.violetLine : (done ? p.emeraldLine : p.borderSubtle),
                          width: current ? 1.25 : 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 22,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: done
                                  ? p.emerald
                                  : (current ? p.brandAccent : p.input),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              done && !current ? '✓' : steps[i].$2,
                              style: TextStyle(
                                fontSize: 10.2,
                                fontWeight: FontWeight.w900,
                                color: (done || current) ? Colors.white : p.textMuted,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              steps[i].$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.2,
                                fontWeight: current ? FontWeight.w900 : FontWeight.w700,
                                color: current ? p.textPrimary : (done ? p.textPrimary : accent),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            if (i < steps.length - 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: i + 1 < activeStep ? p.emerald : p.borderStrong,
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// 步骤区块间极简垂直导流连接线（强化自上而下的视觉步骤感，不堆砌提示文字）。
  Widget _stepFlowDivider(StudioPalette p, {required bool active}) {
    final col = active ? p.violetLine : p.borderStrong;
    return SizedBox(
      height: 22,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(width: 2, height: 8, color: col),
            Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: active ? p.brandAccent : p.textMuted),
          ],
        ),
      ),
    );
  }

  /// 第 2 段固定三区顶栏：左侧「02 策略共创工坊」+ 紧随其后的固定锚点 4 模式切换（切换绝不跳位）+ 右侧上下文动作区（零 #P-0** 徽章）。
  Widget _buildSection2Header(StudioPalette p, StudioStore s) {
    final modeSwitcher = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.input,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _dnaModeBtn(p, 'lego', '🧩 积木共创'),
          _dnaModeBtn(p, 'prompt', '🧬 自由 Prompt'),
          _dnaModeBtn(p, 'handcraft', '🛠 手搓卡牌'),
          _dnaModeBtn(p, 'portfolio', '🌐 多标的轮动'),
        ],
      ),
    );

    final Widget rightAction = switch (_dnaMode) {
      'handcraft' => StudioBtn(
          p: p,
          label: '📋 填入标准模板',
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          onTap: _hcRunning
              ? null
              : () {
                  setState(() {
                    _hcCodeCtrl.text = _handcraftTemplate;
                    _hcError = null;
                    _hcResult = null;
                  });
                  s.showToast('✓ 已填入 20 行标准因果策略模板');
                },
        ),
      'portfolio' => StudioBtn(
          p: p,
          label: '📋 恢复动量模板',
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          onTap: _pfRunning
              ? null
              : () {
                  setState(() {
                    _pfCodeCtrl.text = _portfolioTemplate;
                    _pfError = null;
                  });
                  s.showToast('✓ 已恢复多标的动量低波轮动标准模板');
                },
        ),
      _ => StudioBtn(
          p: p,
          label: '＋ 空白自创',
          variant: 'cta',
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          onTap: () => _openPromptDnaDialog(context, p, createNew: true),
        ),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 860) {
          return Row(
            children: [
              _stepBadge(p, '02'),
              const SizedBox(width: 9),
              Text(
                '策略共创工坊',
                softWrap: false,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(width: 18),
              modeSwitcher,
              const Spacer(),
              rightAction,
            ],
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _stepBadge(p, '02'),
                const SizedBox(width: 9),
                Text('策略共创工坊', softWrap: false, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
              ],
            ),
            modeSwitcher,
            rightAction,
          ],
        );
      },
    );
  }

  /// 全宽对称 5 列策略流派原型卡网格（消除 4+1 参差折行，自创基因自动规整续排）。
  Widget _buildArchetypeGrid(StudioPalette p, StudioStore s, Set<String> enabledCodes) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 900 ? 5 : (constraints.maxWidth >= 600 ? 3 : 2);
        const gap = 10.0;
        final rowCount = (_dnaList.length / cols).ceil();

        return Column(
          children: [
            for (int r = 0; r < rowCount; r++) ...[
              if (r > 0) const SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      Expanded(
                        child: r * cols + c < _dnaList.length
                            ? _archetypeCardItem(p, s, r * cols + c, enabledCodes)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _archetypeCardItem(StudioPalette p, StudioStore s, int i, Set<String> enabledCodes) {
    final item = _dnaList[i];
    final on = _activePreset == i;
    final paidHint = item.paidModuleHint;
    final paidUnlocked = paidHint == null || item.dataTags.every((c) => c == 'basic' || enabledCodes.contains(c));

    return InkWell(
      onTap: () {
        setState(() {
          _activePreset = i;
          _strategyKind = item.strategyKind;
          _nameCtrl.text = item.isCustom ? item.name : '${item.name} v2';
          if (!item.isCustom) {
            _compileCurrentLego(updateCode: true);
          }
        });
        if (paidHint != null && !paidUnlocked) {
          s.showToast('已载入「${item.name}」免费量价骨架；开通「$paidHint」原料卡可注入真因子提升过闸率');
        }
      },
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: on ? p.ctaBg : p.elevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: on
                ? Colors.transparent
                : (item.isCustom ? p.violetLine : (!paidUnlocked ? p.amberLine : p.borderSubtle)),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${item.icon} ${item.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: on ? p.ctaText : p.textPrimary),
                  ),
                ),
                if (paidHint != null && !paidUnlocked) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.lock_outline_rounded, size: 12, color: on ? p.ctaText : p.amber),
                ],
                if (item.isCustom) ...[
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () {
                      setState(() {
                        _dnaList.removeAt(i);
                        _activePreset = _activePreset.clamp(0, _dnaList.length - 1);
                        _strategyKind = _currentDna.strategyKind;
                      });
                      s.showToast('已删除自定义基因「${item.name}」');
                    },
                    child: Icon(Icons.close, size: 14, color: on ? p.ctaText : p.textMuted),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 3),
            Text(
              item.tagline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.6,
                color: on ? p.ctaText.withValues(alpha: 0.84) : p.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 挪至共创区正下方的 100% 通栏「💬 对话共创与研发反馈」面板。
  Widget _buildCoCreationFeedbackPanel(StudioPalette p, Map<String, String> symbolOptions) {
    return StudioPanel(
      p: p,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('💬 对话共创与研发反馈', style: TextStyle(fontSize: 14.4, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    MiniTag.tone(p, '失败记忆库自动避坑', 'muted'),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text('验真标的：', style: TextStyle(fontSize: 11.8, color: p.textMuted)),
              SizedBox(
                width: 178,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedSymbol,
                  isExpanded: true,
                  isDense: true,
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    filled: true,
                    fillColor: p.input,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: p.borderSubtle),
                    ),
                  ),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary),
                  items: symbolOptions.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedSymbol = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 通栏横向 3 段多模型协作流水摘要条（充分利用全页宽，大幅压缩纵向高度）
          LayoutBuilder(
            builder: (context, constraints) {
              final items = [
                ('① $_effectiveWriter · 原料生成', _formatEffectiveDataDeps(), p.emerald),
                ('② $_effectiveAudit · 沙箱安审', 'AST 白名单 + 无未来函数', p.emerald),
                ('③ $_effectiveOpt · 有界压参', '最多 $_maxRounds 轮自动进化', p.cyan),
              ];
              if (constraints.maxWidth >= 820) {
                return Row(
                  children: [
                    for (int i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: p.elevated,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: p.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              StudioDot(color: items[i].$3, size: 6.5),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  '${items[i].$1} · ${items[i].$2}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              }
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  children: [
                    _traceRow(p, '1. $_effectiveWriter 按绑定原料（${_formatEffectiveDataDeps()}）生成主干逻辑', '就绪', p.emerald),
                    const SizedBox(height: 6),
                    _traceRow(p, '2. $_effectiveAudit 静态 AST 沙箱 + 无未来函数审查', '强锁止', p.emerald),
                    const SizedBox(height: 6),
                    _traceRow(p, '3. $_effectiveOpt 按有界轮次上限自动迭代压参直至过闸', '最多 $_maxRounds 轮', p.cyan),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 11),

          // 最近 3 条对话与研发反馈流（全宽展示，代码 Diff 舒展易读）
          ...List.generate(_chatLog.length, (i) => i).reversed.take(3).toList().reversed.map(
            (idx) {
              final m = _chatLog[idx];
              final isSys = m.role == 'system';
              final hasDiff = m.codeDiff.isNotEmpty;
              final diffOpen = _expandedDiffIndices.contains(idx);
              return Align(
                alignment: isSys ? Alignment.centerLeft : Alignment.centerRight,
                child: Container(
                  width: isSys ? double.infinity : null,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8.5),
                  decoration: BoxDecoration(
                    color: isSys ? p.emeraldSoft.withValues(alpha: 0.42) : p.elevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isSys ? p.emeraldLine : p.borderStrong),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isSys && (m.llmMode != null || m.memoryCount > 0 || hasDiff)) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (m.llmMode == 'live_llm')
                              MiniTag.tone(p, '✦ 真模型改写 · ${m.providerUsed ?? ''}', 'violet')
                            else if (m.llmMode == 'offline_heuristic')
                              MiniTag.tone(p, '⚙ 离线示范推演（配 Key 激活 AI 真改写）', 'amber'),
                            if (m.memoryCount > 0)
                              MiniTag.tone(p, '🧠 召回 ${m.memoryCount} 条避坑记忆', 'cyan'),
                            if (hasDiff)
                              InkWell(
                                onTap: () => setState(() {
                                  if (diffOpen) {
                                    _expandedDiffIndices.remove(idx);
                                  } else {
                                    _expandedDiffIndices.add(idx);
                                  }
                                }),
                                child: MiniTag.tone(
                                  p,
                                  diffOpen
                                      ? '▾ 收起代码 Diff (+${m.addedLines}/-${m.removedLines})'
                                      : '± 查看代码 Diff (+${m.addedLines}/-${m.removedLines})',
                                  'green',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 5),
                      ],
                      Text(m.text, style: TextStyle(fontSize: 12.1, color: p.textPrimary, height: 1.46)),
                      if (m.reviewerNotes != null && m.reviewerNotes!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(m.reviewerNotes!, style: TextStyle(fontSize: 11.1, color: p.textSecondary)),
                      ],
                      if (m.familyWarning != null && m.familyWarning!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text('⚠ ${m.familyWarning!}', style: TextStyle(fontSize: 11, color: p.amber)),
                      ],
                      if (hasDiff && diffOpen) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(maxHeight: 165),
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: p.codeBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.borderStrong),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: m.codeDiff.map((d) {
                                final kind = '${d['kind'] ?? 'ctx'}';
                                final prefix = kind == 'add' ? '+ ' : (kind == 'del' ? '- ' : '  ');
                                final col = kind == 'add'
                                    ? const Color(0xFF6EE7B7)
                                    : (kind == 'del' ? const Color(0xFFFCA5A5) : const Color(0xFF94A3B8));
                                return Text(
                                  '$prefix${d['line'] ?? ''}',
                                  style: TextStyle(fontFamily: 'Consolas', fontSize: 11, color: col, height: 1.38),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),

          // 通栏共创指令输入框
          Container(
            padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
            decoration: BoxDecoration(
              color: p.input,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: p.borderStrong),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chatCtrl,
                    style: TextStyle(fontSize: 12.6, color: p.textPrimary),
                    decoration: InputDecoration(
                      hintText: '输入策略改写指令、止损约束或风控要求，直接送入下方「03 策略闯关」…',
                      hintStyle: TextStyle(fontSize: 12.2, color: p.textMuted),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _startBoundedResearch(),
                  ),
                ),
                const SizedBox(width: 10),
                StudioBtn(
                  p: p,
                  label: _boundedRunning ? '闯关中...' : '▶ 送入闯关',
                  variant: 'cta',
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  onTap: _boundedRunning ? null : _startBoundedResearch,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepBadge(StudioPalette p, String numText) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: p.violetSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.violetLine),
      ),
      child: Text(
        numText,
        style: TextStyle(
          fontSize: 10.6,
          fontWeight: FontWeight.w800,
          color: p.isDark ? const Color(0xFFDDD6FE) : p.violet,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _dnaModeBtn(StudioPalette p, String key, String label) {
    final on = _dnaMode == key;
    return InkWell(
      onTap: () => setState(() => _dnaMode = key),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: on ? p.violetSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: on ? p.violetLine : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w700,
            color: on ? (p.isDark ? const Color(0xFFDDD6FE) : p.violet) : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _dataSourceBadge(StudioPalette p, String? source) {
    return switch (source) {
      'sparkdata_authenticated' => MiniTag.tone(p, '✓ SparkData 鉴权前复权行情', 'green'),
      'sparkdata_public_preview' => MiniTag.tone(p, '✓ SparkData 公开白名单真实日线', 'cyan'),
      'byod_local' => MiniTag.tone(p, '📂 本地 BYOD 自有行情序列', 'cyan'),
      'local_sqlite_cache' => MiniTag.tone(p, '💾 本地 SQLite 已缓存真实行情', 'cyan'),
      'synthetic_demo' => MiniTag.tone(p, '⚙ 离线合成演示序列（禁止铸卡 · 切换白名单标的或配 Key 拉取真日线）', 'amber'),
      _ => MiniTag.tone(p, 'Rust rust_decimal 确定性撮合 · T+1 / 滑点', 'muted'),
    };
  }

  Widget _signalEngineBadge(StudioPalette p, JsonMap? bt) {
    if (bt == null) return const SizedBox.shrink();
    final eng = '${bt['signal_engine'] ?? ''}';
    final ms = bt['sandbox_runtime_ms'] ?? 0;
    return switch (eng) {
      'python_sandbox' => MiniTag.tone(p, '🐍 Python 隔离沙箱 ${ms}ms', 'violet'),
      'python_missing' => MiniTag.tone(p, '✕ 未检出本机 Python 运行时（禁止铸卡）', 'red'),
      'python_sandbox_error' => MiniTag.tone(p, '✕ Python 沙箱拦截（禁止铸卡）', 'red'),
      _ => MiniTag.tone(p, '⚙ Rust 原生确定性信号轨', 'muted'),
    };
  }

  bool _isResultMintable(JsonMap? data, {JsonMap? outerRes}) {
    if (data == null && outerRes == null) return false;
    if (outerRes != null && outerRes['can_mint'] == false) return false;
    if (data != null && data['can_mint'] == false) return false;
    final src = '${data?['data_source'] ?? outerRes?['data_source'] ?? ''}'.trim();
    if (src == 'synthetic_demo') return false;
    final eng = '${data?['signal_engine'] ?? outerRes?['signal_engine'] ?? ''}'.trim();
    if (eng == 'python_missing' || eng == 'python_sandbox_error') return false;
    if (data?['lookahead_clean'] == false || outerRes?['lookahead_clean'] == false) return false;
    if (data?['blacklist_blocked'] == true || outerRes?['blacklist_blocked'] == true) return false;
    return true;
  }

  String _resolveMintBlockReason(JsonMap? data, {JsonMap? outerRes}) {
    for (final cand in [
      outerRes?['reject_reason'],
      outerRes?['mint_block_reason'],
      data?['reject_reason'],
      data?['mint_block_reason'],
    ]) {
      final txt = '${cand ?? ''}'.trim();
      if (txt.isNotEmpty) return txt;
    }
    final src = '${data?['data_source'] ?? outerRes?['data_source'] ?? ''}'.trim();
    if (src == 'synthetic_demo') {
      return '当前回测落入离线合成演示数据（synthetic_demo），为守护研究证据真实性已禁止铸卡；请切换公开白名单标的（如 XSHG:600519）、挂载本地 BYOD 行情或配置 SPARKDATA_API_KEY。';
    }
    final eng = '${data?['signal_engine'] ?? outerRes?['signal_engine'] ?? ''}'.trim();
    if (eng == 'python_missing') {
      return '本机未检测到可用 Python 3 运行时（python_missing），策略脚本未经真实沙箱执行验证，已禁止铸卡。';
    }
    if (eng == 'python_sandbox_error') {
      return 'Python 隔离沙箱执行报错或被 AST 白名单拦截（python_sandbox_error），已禁止铸卡。';
    }
    if (data?['lookahead_clean'] == false || outerRes?['lookahead_clean'] == false) {
      return '因果截断复算检测到疑似未来函数（lookahead_clean=false），已禁止铸卡。';
    }
    if (data?['blacklist_blocked'] == true || outerRes?['blacklist_blocked'] == true) {
      return '当前回测标的命中你的个人交易宪法禁买黑名单或能力圈限制，已禁止铸卡。';
    }
    final cap = '${outerRes?['cap_reason'] ?? data?['cap_reason'] ?? ''}'.trim();
    if (cap.isNotEmpty) return cap;
    return '未满足真实历史行情与隔离沙箱验真条件（can_mint=false），已禁止铸卡。';
  }

  String _formatEvidenceLevelLabel(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return '待评定';
    return switch (v) {
      'verified_python_real' || 'L3' || 'L3_VERIFIED' => 'L3 真实行情+Python沙箱实证',
      'holdout_pit_verified' || 'L4' || 'L4_HOLDOUT_PIT' => 'L4 冻结盲测+PIT多模块实证',
      'shadow_incubated_30d' || 'L5' => 'L5 30交易日影子盘模拟实证',
      'public_whitelist_real' || 'L2' => 'L2 公开白名单真实日线',
      'rust_fallback_real' || 'L1' => 'L1 真实日线·原生信号轨',
      'synthetic_demo' || 'L0' => 'L0 离线演示合成（禁铸卡）',
      _ => v,
    };
  }

  Widget _buildEvidenceChainStrip(StudioPalette p, JsonMap data, {JsonMap? outerRes}) {
    final evRaw = '${data['evidence_level'] ?? outerRes?['evidence_level'] ?? data['evidence_tier'] ?? ''}'.trim();
    final curvePts = objects(data['curve']);
    final barCnt = (data['bar_count'] as num?)?.toInt() ??
        (outerRes?['bar_count'] as num?)?.toInt() ??
        curvePts.length;
    var dateRange = '${data['date_range'] ?? outerRes?['date_range'] ?? ''}'.trim();
    if (dateRange.isEmpty && curvePts.length >= 2) {
      final d0 = '${curvePts.first['date'] ?? ''}'.trim();
      final d1 = '${curvePts.last['date'] ?? ''}'.trim();
      if (d0.isNotEmpty && d1.isNotEmpty) dateRange = '$d0 ~ $d1';
    }
    if (dateRange.isEmpty) {
      dateRange = '${data['window_label'] ?? '—'}'.trim();
    }
    final trialCnt = (data['server_trial_count'] as num?)?.toInt() ??
        (outerRes?['server_trial_count'] as num?)?.toInt() ??
        (data['trial_count'] as num?)?.toInt();
    final capReason = '${data['cap_reason'] ?? outerRes?['cap_reason'] ?? ''}'.trim();
    final holdoutSharpe = data['holdout_sharpe'] ?? outerRes?['holdout_sharpe'];
    final mintable = _isResultMintable(data, outerRes: outerRes);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: mintable ? p.cyanLine : p.amberLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('🔎 证据链核验：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w800, color: p.textPrimary)),
              MiniTag.tone(
                p,
                '证据强度：${_formatEvidenceLevelLabel(evRaw)}',
                mintable ? 'cyan' : 'amber',
              ),
              MiniTag.tone(p, '样本 ${barCnt > 0 ? '$barCnt 根 K 线' : '—'}', barCnt >= 180 ? 'green' : 'amber'),
              MiniTag.tone(p, '区间 ${dateRange.isEmpty ? '—' : dateRange}', 'muted'),
              if (trialCnt != null && trialCnt > 0)
                MiniTag.tone(p, '累计第 $trialCnt 次试验', 'violet'),
              if (holdoutSharpe is num)
                MiniTag.tone(p, 'Holdout 盲测夏普 ${holdoutSharpe.toStringAsFixed(2)}', 'cyan'),
            ],
          ),
          if (capReason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '⚖ 证据评级上限说明：$capReason',
              style: TextStyle(fontSize: 11.1, fontWeight: FontWeight.w600, color: p.amber, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMintBlockedBanner(StudioPalette p, StudioStore s, JsonMap data, {JsonMap? outerRes}) {
    final reason = _resolveMintBlockReason(data, outerRes: outerRes);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: p.coralSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.coralLine, width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.gpp_bad_outlined, size: 17, color: p.coral),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '禁止铸卡：$reason',
                  style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.42),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            children: [
              StudioBtn(
                p: p,
                label: '🚫 铸卡已禁用',
                onTap: null,
              ),
              if (!s.marketConfigured && _selectedSymbol != 'XSHG:600519')
                StudioBtn(
                  p: p,
                  label: '切换免 Key 真日线白名单 (600519)',
                  variant: 'emerald',
                  onTap: () => setState(() => _selectedSymbol = 'XSHG:600519'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _modeTab(StudioPalette p, String key, String label) {
    final on = _orchMode == key;
    return InkWell(
      onTap: () => setState(() => _orchMode = key),
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: on ? p.violetSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: on ? p.violetLine : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: on ? (p.isDark ? const Color(0xFFDDD6FE) : p.violet) : p.textSecondary),
        ),
      ),
    );
  }

  Widget _agentChip(StudioPalette p, StudioStore s, String role, String model, Color dotCol, Color borderCol, ValueChanged<String> onPick) {
    final models = s.availableModelNames;
    final curSt = s.resolveModelNameStatus(model);
    final statusDotCol = curSt.status == 'passed'
        ? p.emerald
        : (curSt.status == 'failed' ? p.coral : p.amber);
    return PopupMenuButton<String>(
      tooltip: '$role · ${curSt.message.isNotEmpty ? curSt.message : curSt.shortTag}',
      color: p.surface,
      onSelected: onPick,
      itemBuilder: (_) => models.map((m) {
        final mst = s.resolveModelNameStatus(m);
        final dCol = mst.status == 'passed'
            ? p.emerald
            : (mst.status == 'failed' ? p.coral : p.amber);
        return PopupMenuItem(
          value: m,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioDot(color: dCol, size: 7),
                    const SizedBox(width: 7),
                    Flexible(child: Text(m, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.2, color: p.textPrimary))),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              MiniTag.tone(p, mst.shortTag, mst.tone),
            ],
          ),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: p.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderCol),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudioDot(color: dotCol, size: 7.5),
            const SizedBox(width: 6),
            Text(role, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: p.input,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StudioDot(color: statusDotCol, size: 6.2),
                  const SizedBox(width: 5),
                  Text('$model ▾', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.textPrimary)),
                  const SizedBox(width: 5),
                  Text(
                    curSt.shortTag,
                    style: TextStyle(
                      fontSize: 10.2,
                      fontWeight: FontWeight.w800,
                      color: statusDotCol,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _varToken(StudioPalette p, String label, {required bool isData}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: isData ? p.emeraldSoft : p.violetSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isData ? p.emeraldLine : p.violetLine),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.4,
          fontWeight: FontWeight.w700,
          color: isData ? (p.isDark ? const Color(0xFF6EE7B7) : p.emerald) : (p.isDark ? const Color(0xFFDDD6FE) : p.violet),
        ),
      ),
    );
  }

  Widget _traceRow(StudioPalette p, String text, String tag, Color col) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: Text(text, style: TextStyle(fontSize: 11.8, color: p.textSecondary))),
        const SizedBox(width: 10),
        Text(tag, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: col)),
      ],
    );
  }

  Widget _miniKpi(StudioPalette p, String k, String v, Color vc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(fontSize: 11.2, color: p.textMuted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              v,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: vc,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

}
