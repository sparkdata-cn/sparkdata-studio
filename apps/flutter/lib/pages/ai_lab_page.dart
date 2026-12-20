import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/ai_staff_status.dart';
import '../widgets/manual_ai_helper_dialog.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/station_persona_dialog.dart';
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
  String _dnaMode = 'lego'; // lego | prompt
  int _activePreset = 2; // 默认「🛡 红利守卫」
  int _nextDnaSeq = 20;
  // 默认对准公开免 Key 示例标的池（贵州茅台），零 Key 冷启动首次实测即可直接拉取真实日线
  String _selectedSymbol = 'XSHG:600519';
  String _strategyKind = 'dividend_defense';
  int _defaultLookback = 20;
  double _defaultStopLoss = 0.06;

  // 定位锚点（仅用于平滑滚到验真区）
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
  String _boundedStatusLine = '准备就绪 · 点击「启动策略生成」按 A 股真实行情跑完 6 项过关检查';
  String? _syncedJobId;
  int _syncedEventCount = 0;
  int _syncedOutcomeRound = 0;
  // ignore: unused_field
  List<JsonMap> _latestCodeDiff = const [];
  List<JsonMap> _latestReviewTrace = const [];
  JsonMap? _hardBlockCard;
  bool _showReviewTrace = false;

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

  final _hcNameCtrl = TextEditingController(text: '均线守卫策略 v1');
  late final TextEditingController _hcCodeCtrl;
  final FocusNode _hcCodeFocusNode = FocusNode();
  bool _hcCodeUnlocked = false;
  bool _hcCodeWasFocused = false;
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
  final FocusNode _pfCodeFocusNode = FocusNode();
  bool _pfCodeUnlocked = false;
  bool _pfCodeWasFocused = false;
  int _pfLookback = 20;
  int _pfTopK = 2;
  int _pfRebalDays = 5;
  bool _pfAutoMint = true;
  bool _pfRunning = false;
  String? _pfError;
  JsonMap? _pfResult;
  int _pfRevealNonce = 0;

  late final AnimationController _beamCtrl;
  late final AnimationController _idleCableCtrl;
  late final AnimationController _celebrateCtrl;
  late final AnimationController _shakeCtrl;

  final _chatCtrl = TextEditingController();
  final _nameCtrl = TextEditingController(text: '稳健高分红策略 v1');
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
      text: '按上面选好的买卖条件生成策略，并按 A 股真实行情检查抗跌与稳定性。',
    ),
  ];

  String _lastCollabMode = '';

  @override
  void initState() {
    super.initState();
    _lastCollabMode = widget.store.collabMode;
    _beamCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
    _idleCableCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200))..repeat();
    _celebrateCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1450));
    _shakeCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _codeCtrl = TextEditingController();
    _hcCodeCtrl = TextEditingController(text: _handcraftTemplate);
    _pfCodeCtrl = TextEditingController(text: _portfolioTemplate);
    _hcCodeFocusNode.addListener(_onHcCodeFocusChange);
    _pfCodeFocusNode.addListener(_onPfCodeFocusChange);
    if (!widget.store.marketConfigured) {
      _selectedSymbol = 'XSHG:600519';
      _pfSelectedSymbols
        ..clear()
        ..addAll(const ['XSHG:600519', 'XSHG:600036', 'XSHE:300750']);
      _pfNameCtrl.text = '白名单蓝筹红利轮动 v1';
    }
    _hydrateSavedPromptTemplates();
    _syncAllArchetypePrompts();
    if (widget.store.collabMode == 'manual' && widget.store.pendingLabMode == null) {
      _dnaMode = 'handcraft';
    }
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
    if (s.pendingLabArchetypeIndex != null) {
      final idx = s.pendingLabArchetypeIndex!.clamp(0, _dnaList.length - 1);
      s.pendingLabArchetypeIndex = null;
      _activePreset = idx;
      final item = _dnaList[idx];
      _strategyKind = item.strategyKind;
      _nameCtrl.text = item.isCustom ? item.name : '${item.name} v1';
      if (!item.isCustom) {
        _compileCurrentLego(updateCode: true);
      }
    }
    if (s.pendingLabMode != null && s.pendingLabMode!.isNotEmpty) {
      final rawMode = s.pendingLabMode!;
      _dnaMode = (rawMode == 'ai' || rawMode == 'lego') ? 'lego' : rawMode;
      s.pendingLabMode = null;
    }
    final shouldAutoRun = s.pendingLabAutoRun;
    if (shouldAutoRun) {
      s.pendingLabAutoRun = false;
    }
    if (s.pendingLabFocusCode) {
      s.pendingLabFocusCode = false;
      _dnaMode = 'handcraft';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToStep(_stepKey2);
        if (!_hcCodeLocked) {
          _hcCodeFocusNode.requestFocus();
          if (_hcCodeCtrl.text == _handcraftTemplate) {
            _hcCodeCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _hcCodeCtrl.text.length);
          }
        }
        if (shouldAutoRun) {
          _runHandcraftEvaluate(widget.store);
        }
      });
    } else if (shouldAutoRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollToStep(_stepKey3);
        _dispatchPrimaryRun();
      });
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
    _syncCollabModeChange();
    _consumePendingLabTransfer();
    _bindStoreCallbacks();
  }

  void _syncCollabModeChange() {
    final cur = widget.store.collabMode;
    if (cur == _lastCollabMode) return;
    _lastCollabMode = cur;
    if (cur == 'ai_full') {
      _hcCodeUnlocked = false;
      _hcCodeWasFocused = false;
      _pfCodeUnlocked = false;
      _pfCodeWasFocused = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      if (_idleCableCtrl.isAnimating) _idleCableCtrl.stop();
      if (_beamCtrl.isAnimating) _beamCtrl.stop();
    } else {
      if (!_idleCableCtrl.isAnimating) _idleCableCtrl.repeat();
    }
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
    _idleCableCtrl.dispose();
    _celebrateCtrl.dispose();
    _shakeCtrl.dispose();
    _chatCtrl.dispose();
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _hcNameCtrl.dispose();
    _hcCodeCtrl.dispose();
    _hcCodeFocusNode.removeListener(_onHcCodeFocusChange);
    _hcCodeFocusNode.dispose();
    _pfNameCtrl.dispose();
    _pfCodeCtrl.dispose();
    _pfCodeFocusNode.removeListener(_onPfCodeFocusChange);
    _pfCodeFocusNode.dispose();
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

  String _resolveModelName(StudioStore s, String? routeVal) {
    final models = s.availableModelNames;
    final raw = (routeVal ?? '').trim();
    if (raw.isEmpty) return '';
    if (models.contains(raw)) return raw;
    final lower = raw.toLowerCase();
    for (final m in models) {
      final ml = m.toLowerCase();
      if (ml == lower || ml.startsWith(lower) || lower.startsWith(ml)) return m;
    }
    return raw;
  }

  String get _orchMode {
    final saved = '${widget.store.roleRoutes['orch_mode'] ?? 'dual'}'.trim();
    return (saved == 'single' || saved == 'dual' || saved == 'multi') ? saved : 'dual';
  }

  String get _effectiveWriter => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['writer']?.toString(),
      );

  String get _effectiveAudit => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['reviewer']?.toString(),
      );

  String get _effectiveOpt => _resolveModelName(
        widget.store,
        widget.store.roleRoutes['optimizer']?.toString(),
      );

  String _modelsLabel() {
    final w = _effectiveWriter.isEmpty ? '待安排' : _effectiveWriter;
    final r = _effectiveAudit.isEmpty ? '待安排' : _effectiveAudit;
    final o = _effectiveOpt.isEmpty ? '待安排' : _effectiveOpt;
    if (_orchMode == 'single') return '$w 单工位';
    if (_orchMode == 'dual') return '$w × $r';
    return '$w × $r × $o';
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
    final isVerifyOnlyJob = job['verify_only'] == true;
    if (!isVerifyOnlyJob && codeFromJob.isNotEmpty && _codeCtrl.text != codeFromJob && (running || isNewJob)) {
      _codeCtrl.text = codeFromJob;
    }

    final hasNewRoundOutcome = job['last_outcome'] is JsonMap && curRound > _syncedOutcomeRound;
    final outcome = job['last_outcome'] is JsonMap ? job['last_outcome'] as JsonMap : null;
    final allPassed = outcome?['all_gates_passed'] == true;
    final hasBlockedGate = !running && outcome != null && !allPassed;

    final reduceAnim = initialRestore
        ? false
        : (mounted ? (MediaQuery.maybeDisableAnimationsOf(context) ?? false) : false);
    if ((running || hasBlockedGate) && !reduceAnim) {
      if (!_beamCtrl.isAnimating) _beamCtrl.repeat();
    } else {
      if (_beamCtrl.isAnimating) _beamCtrl.stop();
    }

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

    final reviewTrace = objects(job['review_trace']);
    final hardBlockCard = job['hard_block_card'] is JsonMap
        ? Map<String, dynamic>.from(job['hard_block_card'] as JsonMap)
        : null;

    setState(() {
      _boundedRunning = running;
      _currentRound = curRound;
      if (jobMaxRounds > 0) _maxRounds = jobMaxRounds;
      _promotedCount = promoted;
      _lastPromotedName = '${job['last_promoted_name'] ?? _lastPromotedName}';
      _latestReviewTrace = reviewTrace;
      _hardBlockCard = hardBlockCard;
      _lastPromotedTier = '${job['last_promoted_tier'] ?? _lastPromotedTier}';
      _lastRunSssCapped = job['sss_eligible'] == false;
      _celebratingPass = allPassed && promoted > 0;
      _lastDefeatSummary = (!allPassed && defeatStr.isNotEmpty) ? defeatStr : null;
      _boundedStatusLine = statusLine;
      _activeGateIndex = nextActiveIdx;
      _revealedGateCount = -1;
    });
  }

  /// 启动或中止后端持久化「有界研发」任务：
  /// - AI 为主模式（或人工模式临时召唤 AI）：点下按钮先静默快测在岗 AI 员工连通性（60 秒内已测通零等待直过；全通无弹窗直接开跑；空位或不通立刻弹窗点名提示）；
  /// - 人工为主模式纯 6 关验真：零延迟直接开跑。
  Future<void> _startBoundedResearch() async {
    final s = widget.store;
    if (_boundedRunning || s.isBoundedJobRunning) {
      await s.cancelBoundedJob();
      return;
    }
    if (s.aiPreflightChecking) return;

    final isManual = s.collabMode == 'manual';
    final manualTempAi = isManual && _dnaMode == 'prompt';
    bool forceVerifyOnly = isManual && !manualTempAi;

    if (!forceVerifyOnly) {
      final slots = manualTempAi
          ? <({String role, String modelName, bool required})>[
              (
                role: '临时 AI 员工',
                modelName: _effectiveWriter.isNotEmpty
                    ? _effectiveWriter
                    : s.tempAiAssistModel.trim(),
                required: true,
              ),
            ]
          : <({String role, String modelName, bool required})>[
              (role: '1号工位：策略编辑员', modelName: _effectiveWriter, required: true),
              if (_orchMode != 'single')
                (role: '2号工位：策略审查员', modelName: _effectiveAudit, required: false),
              if (_orchMode == 'multi')
                (role: '3号工位：优化精简员', modelName: _effectiveOpt, required: false),
            ];
      final preflight = await s.preflightCheckAssignedAi(slots);
      if (!mounted) return;
      if (!preflight.passed) {
        final choice = await showAiPreflightBlockedDialog(
          context,
          StudioPalette.of(s.isDark),
          s,
          result: preflight,
          fallbackLabel: '仅用本机数据先跑',
        );
        if (!mounted) return;
        if (choice == 'config_ai') {
          s.reopenJourney(stage: 2);
          return;
        }
        if (choice == 'fallback_local') {
          forceVerifyOnly = true;
        } else {
          return;
        }
      }
    }

    await _launchBoundedJobWithMode(forceVerifyOnly: forceVerifyOnly, manualTempAi: manualTempAi);
  }

  Future<void> _launchBoundedJobWithMode({
    required bool forceVerifyOnly,
    required bool manualTempAi,
  }) async {
    final s = widget.store;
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
      _hardBlockCard = null;
      _latestReviewTrace = const [];
      _showReviewTrace = false;
      _boundedStatusLine = '后台运行中（最多 ${forceVerifyOnly ? 1 : _maxRounds} 轮 · $closedGateCnt/${activeGates.length} 闸门）…';
    });
    _celebrateCtrl.stop();
    _shakeCtrl.stop();
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _beamCtrl.repeat();
    }

    final baseName = _nameCtrl.text.trim().isEmpty ? _currentDna.name : _nameCtrl.text.trim();
    final isManual = s.collabMode == 'manual';
    final verifyOnly = forceVerifyOnly;
    final writerForJob = verifyOnly
        ? ''
        : (manualTempAi
            ? (_effectiveWriter.isNotEmpty
                ? _effectiveWriter
                : (s.tempAiAssistModel.isNotEmpty ? s.tempAiAssistModel : '__any__'))
            : _effectiveWriter);
    final reviewerForJob = verifyOnly ? '' : (manualTempAi ? '' : _effectiveAudit);
    final optimizerForJob = (!verifyOnly && !isManual && _orchMode == 'multi') ? _effectiveOpt : '';
    final started = await s.startBoundedJob(
      symbol: _selectedSymbol,
      strategyName: baseName,
      promptDna: s.compilePromptDna(_currentDna.prompt),
      userInstruction: verifyOnly ? '' : userMsg,
      currentCode: _codeCtrl.text,
      strategyKind: _strategyKind,
      dataModules: activeModCodes,
      orchMode: (isManual || verifyOnly) ? 'single' : _orchMode,
      writerModel: writerForJob,
      reviewerModel: reviewerForJob,
      optimizerModel: optimizerForJob,
      modelsLabel: verifyOnly
          ? '本机原样 6 关检验'
          : (manualTempAi ? '临时召唤 AI（${s.tempAiAssistModel.isNotEmpty ? s.tempAiAssistModel : '自动选用'}）' : _modelsLabel()),
      dataDeps: _formatEffectiveDataDeps(),
      maxRounds: verifyOnly ? 1 : _maxRounds,
      stopOnPass: _stopOnPass,
      lookback: _defaultLookback,
      stopLoss: _defaultStopLoss,
      timeframe: _btTimeframe,
      stressPreset: _btStressPreset,
      startDate: _btStartCtrl.text.trim(),
      endDate: _btEndCtrl.text.trim(),
      verifyOnly: verifyOnly,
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

  /// 无论当前是否正在运行或已通过/未通过，一键重置过关赛道与进度回到初始静默黄灯态。
  Future<void> _resetBoundedArena() async {
    _beamCtrl.stop();
    _celebrateCtrl.stop();
    _shakeCtrl.stop();
    await widget.store.resetBoundedArena();
    if (!mounted) return;
    setState(() {
      _boundedRunning = false;
      _currentRound = 0;
      _activeGateIndex = -1;
      _revealedGateCount = -1;
      _celebratingPass = false;
      _lastFailedGateId = null;
      _lastDefeatSummary = null;
      _lastRunSssCapped = false;
      _syncedJobId = null;
      _syncedEventCount = 0;
      _syncedOutcomeRound = 0;
      _latestReviewTrace = const [];
      _hardBlockCard = null;
      _showReviewTrace = false;
      _boundedStatusLine = '准备就绪 · 点击「启动策略生成」按 A 股真实行情跑完 6 项过关检查';
    });
    widget.store.showToast('✓ 已重置过关状态，可重新启动策略生成');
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

    // 动态同步「我的股票池」（仅已确认加入股票池的标的联动策略执行）
    final symbolOptions = <String, String>{};
    for (final item in s.stockPoolSymbols) {
      final sym = '${item['symbol'] ?? ''}';
      final nm = '${item['name'] ?? sym}';
      if (sym.isNotEmpty) symbolOptions[sym] = nm;
    }
    _extraLabSymbols.forEach((sym, nm) => symbolOptions.putIfAbsent(sym, () => nm));
    if (symbolOptions.isEmpty) {
      symbolOptions.addAll(const {
        'XSHG:600519': '贵州茅台',
        'XSHE:300750': '宁德时代',
        'XSHE:002594': '比亚迪',
        'XSHG:601318': '中国平安',
        'XSHG:600036': '招商银行',
        'XSHG:688981': '中芯国际',
        'XSHG:600276': '恒瑞医药',
        'XSHE:300059': '东方财富',
      });
    }
    if (!symbolOptions.containsKey(_selectedSymbol)) {
      _selectedSymbol = (!s.marketConfigured && symbolOptions.containsKey('XSHG:600519'))
          ? 'XSHG:600519'
          : symbolOptions.keys.first;
    }

    final isFocusedSingleTool = _dnaMode == 'handcraft' || _dnaMode == 'portfolio';
    final isDefeatState = !_boundedRunning && hasRun && !allPassed && _lastDefeatSummary != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 30),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1360),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部策略工坊 AI 员工只读卡片（与前面旅程工位配置拉齐 + 更换员工跳转） ====================
              _buildWorkshopStaffBar(p, s),
              const SizedBox(height: 16),

              // ==================== 主专注工作区（粘代码 / 轮动独享纯净一屏；AI 写策略保留招牌蛇形过关动画！） ====================
              KeyedSubtree(
                key: _stepKey2,
                child: StudioPanel(
                  p: p,
                  padding: const EdgeInsets.all(22),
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
                          StudioDisclosure(
                            p: p,
                            title: '查看发给 AI 的完整策略说明',
                            summary: '已自动带入你的交易铁律',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.compilePromptDna(_currentDna.prompt),
                                  style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.5),
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: InkWell(
                                    onTap: () => setState(() => _dnaMode = 'prompt'),
                                    child: Text('切去「给AI说要求」自己改 ›', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          InkWell(
                            onTap: () => _openPromptDnaDialog(context, p, createNew: false),
                            borderRadius: BorderRadius.circular(11),
                            child: Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(minHeight: 112),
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
                                      Text('我的买卖规则说明', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.violet)),
                                      const SizedBox(width: 6),
                                      StudioInfoTip(p: p, message: '已自动把你定好的止损红线、禁买黑名单和 A 股规则带给 AI。'),
                                      const Spacer(),
                                      Text('点击修改 ›', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    s.compilePromptDna(_currentDna.prompt),
                                    style: TextStyle(fontSize: 13, color: p.textPrimary, height: 1.58),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),

                        // ★ 100% 真实同步数据枢纽 8 大 SparkData 数据原料卡（通栏舒展排布） ★
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Text(
                                    '用到的行情数据包（${effectiveDeps.length}/${enabledCodes.length}）',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary),
                                  ),
                                  const SizedBox(width: 5),
                                  StudioInfoTip(p: p, message: '自动同步「数据采集」页已开通并开启的数据包。'),
                                ],
                              ),
                            ),
                            InkWell(
                              onTap: () => s.selectNav(1),
                              child: Text('去数据采集开通 ↗', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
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
                                    ? '○ $name'
                                    : (selected ? '✓ $name' : '＋ $name'));
                            final accent = !unlocked
                                ? p.amber
                                : (!enabled ? p.textMuted : (selected ? p.emerald : p.cyan));

                            return _choiceChip(p, label, selected, accent, () {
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
                            });
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // 仅在「AI 写策略 · 闯关」模式下展示核心蛇形过关拓扑与回测成绩单（已移除「跟 AI 说怎么改」卡片）
              if (!isFocusedSingleTool) ...[
                const SizedBox(height: 16),

                // ==================== 核心区：开始加工策略并进行过关检查（球形蛇形节点 + 加粗加长四态光缆） ====================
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
                              ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.45 : 0.36)
                              : (isDefeatState
                                  ? p.coralSoft.withValues(alpha: p.isDark ? 0.34 : 0.28)
                                  : p.amberSoft.withValues(alpha: p.isDark ? 0.22 : 0.18))),
                      p.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: _celebratingPass
                        ? const Color(0xCCEAB308)
                        : (_boundedRunning
                            ? p.emerald.withValues(alpha: 0.82)
                            : (isDefeatState ? p.coralLine : p.borderSubtle)),
                    width: (_celebratingPass || _boundedRunning || isDefeatState) ? 1.6 : 1.0,
                  ),
                  boxShadow: _celebratingPass
                      ? const [BoxShadow(color: Color(0x3AEAB308), blurRadius: 26, offset: Offset(0, 6))]
                      : (_boundedRunning
                          ? [BoxShadow(color: p.emerald.withValues(alpha: 0.24), blurRadius: 24, offset: const Offset(0, 5))]
                          : null),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶条：核心标题 + 测试标的 + 参数控制 + 核心大按钮「启动策略生成」
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '开始加工策略并进行过关检查',
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: p.textPrimary),
                              ),
                              Tooltip(
                                message: fair.sssEligible
                                    ? '全部 6 道标准检查开启：全过至少评 S 级，表现优异可冲 SS / SSS 级'
                                    : fair.reason,
                                child: MiniTag.tone(
                                  p,
                                  fair.sssEligible
                                      ? '🏅 标准过关 ($closedGateCnt/${displayGates.length})'
                                      : '⚖ 放宽标准 · 最高 A 级 ($closedGateCnt/${displayGates.length})',
                                  fair.sssEligible ? 'gold' : 'amber',
                                ),
                              ),
                              // 测试标的下拉（联动「我的股票池」）
                              SizedBox(
                                width: 150,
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
                                      borderSide: BorderSide(color: p.borderStrong),
                                    ),
                                  ),
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                  items: symbolOptions.entries
                                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))
                                      .toList(),
                                  onChanged: _boundedRunning
                                      ? null
                                      : (v) {
                                          if (v != null) setState(() => _selectedSymbol = v);
                                        },
                                ),
                              ),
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
                                    const SizedBox(width: 5),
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
                                                }
                                              },
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text('轮', style: TextStyle(fontSize: 11.8, color: p.textSecondary)),
                                  ],
                                ),
                              ),
                              // ☑ 全过就停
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
                                      Text('全过就停', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                    ],
                                  ),
                                ),
                              ),
                              StudioBtn(
                                p: p,
                                label: '＋ 加检查项 (${displayGates.length}/10)',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                                onTap: _boundedRunning ? null : () => _openAddGateDialog(context, p),
                              ),
                              StudioBtn(
                                p: p,
                                label: '↺ 恢复标准 6 关',
                                variant: fair.isModifiedFromDefault ? 'gold' : 'ghost',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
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
                              if (_promotedCount > 0)
                                Text(
                                  '🏆 已晋级 $_promotedCount',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.gold),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        // 核心大按钮：启动策略生成 + 紧跟其后的「重置」按钮
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: _boundedRunning ? 218 : 196,
                              child: SheenHeroButton(
                                key: const Key('lab_start_generate_hero_btn'),
                                height: 46,
                                padding: const EdgeInsets.symmetric(horizontal: 18),
                                enabled: !s.aiPreflightChecking,
                                showSheen: !_boundedRunning && !s.aiPreflightChecking,
                                gradientColors: _boundedRunning
                                    ? const [Color(0xFFDC2626), Color(0xFFEF4444), Color(0xFFF97316)]
                                    : const [Color(0xFF10B981), Color(0xFF059669), Color(0xFF0284C7)],
                                borderColor: _boundedRunning
                                    ? const Color(0xCCFDA4AF)
                                    : const Color(0xCC6EE7B7),
                                shadowColor: _boundedRunning
                                    ? const Color(0x77EF4444)
                                    : const Color(0x8810B981),
                                onTap: s.aiPreflightChecking ? null : _startBoundedResearch,
                                child: Text(
                                  s.aiPreflightChecking
                                      ? '测通 AI 中…'
                                      : (_boundedRunning
                                          ? (s.collabMode == 'manual'
                                              ? '⏹ 停止检验'
                                              : '⏹ 停止生成（第 $_currentRound/$_maxRounds 轮）')
                                          : (s.collabMode == 'manual' ? '⚡ 启动 6 关防坑检验' : '🚀 启动策略生成')),
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.4,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              height: 46,
                              child: InkWell(
                                key: const Key('lab_reset_arena_btn'),
                                onTap: _resetBoundedArena,
                                borderRadius: BorderRadius.circular(11),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 15),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: p.elevated,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: p.borderStrong, width: 1.25),
                                  ),
                                  child: Text(
                                    '↺ 重置',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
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
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            InkWell(
                              onTap: _boundedRunning ? null : () => s.resetDefaultGates(),
                              child: Text(
                                '↺ 恢复默认',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.amber),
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
                              '测试进度：$_boundedStatusLine',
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

                    // 策略过关阶段的数据原因清晰提示（区别于运行启动的数据校验）
                    if (_hardBlockCard != null) ...[
                      const SizedBox(height: 10),
                      _buildHardBlockCardBanner(p, _hardBlockCard!),
                    ],
                    if (_latestReviewTrace.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _buildCollapsibleReviewTrace(p, _latestReviewTrace),
                    ],
                    Builder(
                      builder: (_) {
                        final dataIssue = s.diagnoseLabPassDataIssue(
                          outcome: bt,
                          outerRes: s.lastBacktest,
                          errorText: _lastDefeatSummary,
                          desiredModules: _currentDna.dataTags,
                        );
                        if (dataIssue == null) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _buildLabPassDataNoticeBanner(p, s, dataIssue),
                        );
                      },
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
                                '🏆 全部通过！「$_lastPromotedName」评为 ${StrategyTierSpec.shortLabel(_lastPromotedTier)}${_lastRunSssCapped ? '（封顶 A 级）' : ''}，已存入运行中心',
                                style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w900, color: p.textPrimary),
                              ),
                            ),
                            const SizedBox(width: 10),
                            StudioBtn(
                              p: p,
                              label: '去运行中心查看 →',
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
                                  '未全部通过：$_lastDefeatSummary · 暂未存入运行中心',
                                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                                ),
                              ),
                              const SizedBox(width: 10),
                              StudioBtn(
                                p: p,
                                label: '↑ 回去改条件',
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                                onTap: () => _scrollToStep(_stepKey2),
                              ),
                              const SizedBox(width: 6),
                              StudioBtn(
                                p: p,
                                label: '▶ 再测一轮',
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
                              Text('回测成绩单', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                              StudioInfoTip(p: p, message: '完全在本机按 A 股 T+1、涨跌停和真实手续费算账（不扣额度）；包含新行情盲考与防多次试错蒙对检验（DSR）。'),
                              MiniTag.tone(p, '${symbolOptions[_selectedSymbol] ?? _selectedSymbol}', 'cyan'),
                              _dataSourceBadge(p, bt?['data_source'] as String?),
                              if (bt != null && bt['lookahead_clean'] == false)
                                MiniTag.tone(p, '✕ 发现马后炮作弊', 'red'),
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
                              label: _ablationExpanded ? '▾ 收起加数据对比' : '⚗ 加数据前后对比',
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
                              Text('频率：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textMuted)),
                              for (final tf in const [('daily', '日线 1D'), ('intraday_60m', '60分钟'), ('intraday_30m', '30分钟')])
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: _choiceChip(p, tf.$2, _btTimeframe == tf.$1, p.cyan, () => setState(() => _btTimeframe = tf.$1)),
                                ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('挑哪段时间测：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textMuted)),
                              for (final wp in const [
                                ('full', '全部历史'),
                                ('recent_1y', '最近 1 年'),
                                ('bear_stress', '大跌熊市考验'),
                                ('volatile_stress', '大起大落震荡'),
                                ('custom', '自己选日期'),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: _choiceChip(p, wp.$2, _btStressPreset == wp.$1, p.violet, () => setState(() => _btStressPreset = wp.$1)),
                                ),
                            ],
                          ),
                          if (_btStressPreset == 'custom') ...[
                            SizedBox(
                              width: 112,
                              child: TextField(
                                controller: _btStartCtrl,
                                style: TextStyle(fontSize: 12, color: p.textPrimary),
                                decoration: InputDecoration(
                                  hintText: '2024-06-01',
                                  hintStyle: TextStyle(fontSize: 11.5, color: p.textMuted),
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
                                style: TextStyle(fontSize: 12, color: p.textPrimary),
                                decoration: InputDecoration(
                                  hintText: '2026-12-01',
                                  hintStyle: TextStyle(fontSize: 11.5, color: p.textMuted),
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
                                return Text(
                                  synced
                                      ? '$tfLabel · ${bt['window_label']} (${bt['bar_count'] ?? curve.length}根)'
                                      : '上次：$tfLabel · 请重测',
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: synced ? p.textMuted : p.amber),
                                );
                              },
                            ),
                          if (bt != null && '${bt['corr_method'] ?? ''}'.isNotEmpty)
                            Text(
                              bt['corr_method'] == 'pearson_daily_returns'
                                  ? '跟已有 ${bt['corr_peer_count'] ?? 0} 个策略对比独立度'
                                  : '独立度检查已启用',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.cyan),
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
                            '平均一年赚多少（历史）',
                            cagr,
                            cagrNum == null ? p.textMuted : (cagrNum >= 0 ? p.emerald : p.coral),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: _miniKpi(p, '新行情盲考抗震分', oos, hasRun ? p.textPrimary : p.textMuted)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _miniKpi(
                            p,
                            '史上最惨跌多少（回撤）',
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
                            '防凑巧蒙对分 / 参数',
                            bt != null
                                ? '${((bt['dsr_prob'] as num?) ?? 0.0).toStringAsFixed(2)} · ${bt['param_count'] ?? 2} 个条件'
                                : '-- · 待验真',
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
                                  s.showToast('当前回测已达 SSS 传说上限！前往运行中心启动满 30 交易日孵化即可加冕王冠 SSS');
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
                                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary),
                                                ),
                                                Text(
                                                  '基准 ${br >= 0 ? '+' : ''}${br.toStringAsFixed(1)}% · 回撤 ${dd.toStringAsFixed(1)}%',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 11.5, color: p.textMuted),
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
                              '还没跑过测试（这里只展示真实算出来的结果，绝不画假曲线）',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  bool get _isAiPrimaryMode => widget.store.collabMode != 'manual';
  bool get _hcCodeLocked => _isAiPrimaryMode && !_hcCodeUnlocked;
  bool get _pfCodeLocked => _isAiPrimaryMode && !_pfCodeUnlocked;

  void _onHcCodeFocusChange() {
    if (_hcCodeFocusNode.hasFocus) {
      _hcCodeWasFocused = true;
    } else if (_hcCodeWasFocused) {
      _hcCodeWasFocused = false;
      if (_isAiPrimaryMode && _hcCodeUnlocked && mounted) {
        setState(() => _hcCodeUnlocked = false);
      }
    }
  }

  void _onPfCodeFocusChange() {
    if (_pfCodeFocusNode.hasFocus) {
      _pfCodeWasFocused = true;
    } else if (_pfCodeWasFocused) {
      _pfCodeWasFocused = false;
      if (_isAiPrimaryMode && _pfCodeUnlocked && mounted) {
        setState(() => _pfCodeUnlocked = false);
      }
    }
  }

  void _relockCodeEditors({bool unfocus = false}) {
    if (unfocus) {
      if (_hcCodeFocusNode.hasFocus) _hcCodeFocusNode.unfocus();
      if (_pfCodeFocusNode.hasFocus) _pfCodeFocusNode.unfocus();
    }
    _hcCodeWasFocused = false;
    _pfCodeWasFocused = false;
    if (_hcCodeUnlocked || _pfCodeUnlocked) {
      setState(() {
        _hcCodeUnlocked = false;
        _pfCodeUnlocked = false;
      });
    }
  }

  /// AI 为主模式下，每次手动编辑策略代码前的二次确认开锁弹窗。
  Future<bool> _confirmUnlockCodeEditor(
    BuildContext context,
    StudioPalette p, {
    required bool isPortfolio,
    bool focusAfterUnlock = true,
  }) async {
    final areaName = isPortfolio ? '多只股轮着买代码区' : '策略代码加工区';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('ai_mode_code_unlock_dialog'),
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.amberLine, width: 1.2),
        ),
        title: Row(
          children: [
            Icon(Icons.lock_open_rounded, color: p.amber, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '确认解锁$areaName？',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 430,
          child: Text(
            'AI为主模式下，策略代码默认由 AI 员工统一生成与修改，已自动锁定以防误改语法或破坏交易规则。\n\n确认要临时开锁并手动修改当前代码吗？本次编辑完成（点击代码框外或运行测试）后将自动重新上锁，下次手动修改需再次确认开锁。',
            style: TextStyle(fontSize: 13.2, color: p.textSecondary, height: 1.6),
          ),
        ),
        actions: [
          TextButton(
            key: const Key('cancel_unlock_code_btn'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保持锁定'),
          ),
          FilledButton.icon(
            key: const Key('confirm_unlock_code_btn'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.lock_open_rounded, size: 16),
            label: const Text('确认开锁'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    if (focusAfterUnlock) {
      setState(() {
        if (isPortfolio) {
          _pfCodeUnlocked = true;
          _pfCodeWasFocused = false;
        } else {
          _hcCodeUnlocked = true;
          _hcCodeWasFocused = false;
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (isPortfolio) {
          _pfCodeFocusNode.requestFocus();
        } else {
          _hcCodeFocusNode.requestFocus();
        }
      });
    }
    return true;
  }

  void _update(VoidCallback fn) => setState(fn);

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

  /// 第 2 段固定三区顶栏：左侧「01 选一种方式打造策略」+ 高辨识度 4 模式选项卡 + 右侧上下文动作区。
  Widget _buildSection2Header(StudioPalette p, StudioStore s) {
    final modeSwitcher = Container(
      key: const Key('lab_mode_tabs_bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF0A192F) : p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: p.isDark ? const Color(0x7838BDF8) : p.cyanLine,
          width: 1.15,
        ),
        boxShadow: p.isDark
            ? const [BoxShadow(color: Color(0x2A0284C7), blurRadius: 12, offset: Offset(0, 2))]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _dnaModeBtn(p, 'lego', '🧩 策略模板'),
          const SizedBox(width: 4),
          _dnaModeBtn(p, 'handcraft', '🛠 策略代码加工'),
          const SizedBox(width: 4),
          _dnaModeBtn(p, 'prompt', '✍️ 给AI说要求'),
          const SizedBox(width: 4),
          _dnaModeBtn(p, 'portfolio', '🌐 多只股轮着买'),
        ],
      ),
    );

    final Widget? rightAction = switch (_dnaMode) {
      'handcraft' || 'portfolio' => null,
      _ => StudioBtn(
          p: p,
          label: '＋ 新建我的思路',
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
              _stepBadge(p, '01'),
              const SizedBox(width: 9),
              Text(
                '选一种方式打造策略',
                softWrap: false,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(width: 18),
              modeSwitcher,
              const Spacer(),
              if (rightAction != null) rightAction,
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
                _stepBadge(p, '01'),
                const SizedBox(width: 9),
                Text('选一种方式打造策略', softWrap: false, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
              ],
            ),
            modeSwitcher,
            if (rightAction != null) rightAction,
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
                fontSize: 11.5,
                color: on ? p.ctaText.withValues(alpha: 0.84) : p.textMuted,
              ),
            ),
          ],
        ),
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
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: p.isDark ? const Color(0xFFDDD6FE) : p.violet,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _buildLabPassDataNoticeBanner(
    StudioPalette p,
    StudioStore s,
    ({String title, String detail, List<String> missingModules}) issue,
  ) {
    final isBlocked = issue.title.contains('受阻');
    return Container(
      key: const Key('lab_pass_data_issue_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9.5),
      decoration: BoxDecoration(
        color: isBlocked
            ? p.coralSoft.withValues(alpha: p.isDark ? 0.36 : 0.62)
            : p.amberSoft.withValues(alpha: p.isDark ? 0.36 : 0.62),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isBlocked ? p.coralLine : p.amberLine, width: 1.2),
      ),
      child: Row(
        children: [
          Icon(
            isBlocked ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
            size: 18,
            color: isBlocked ? p.coral : p.amber,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  issue.title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: isBlocked ? p.coral : p.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  issue.detail,
                  style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          StudioBtn(
            p: p,
            label: '⇶ 去数据采集接通 →',
            variant: 'gold',
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
            onTap: () => s.selectNav(1),
          ),
        ],
      ),
    );
  }

  Widget _dnaModeBtn(StudioPalette p, String key, String label) {
    final on = _dnaMode == key;
    return InkWell(
      key: Key('lab_mode_tab_$key'),
      onTap: () async {
        if (key == 'prompt' && widget.store.collabMode == 'manual' && !on) {
          final ok = await confirmOrSetupTempAiAssist(
            context,
            p,
            widget.store,
            taskLabel: '让 AI 按你的要求生成策略',
          );
          if (!ok || !mounted) return;
        }
        if (_hcCodeFocusNode.hasFocus) _hcCodeFocusNode.unfocus();
        if (_pfCodeFocusNode.hasFocus) _pfCodeFocusNode.unfocus();
        setState(() {
          _dnaMode = key;
          _hcCodeUnlocked = false;
          _hcCodeWasFocused = false;
          _pfCodeUnlocked = false;
          _pfCodeWasFocused = false;
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7.5),
        decoration: BoxDecoration(
          gradient: on
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0284C7), Color(0xFF0D9488)],
                )
              : null,
          color: on ? null : (p.isDark ? const Color(0x241E3A5F) : p.surface),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: on
                ? const Color(0xCC7DD3FC)
                : (p.isDark ? const Color(0x4538BDF8) : p.borderStrong),
            width: on ? 1.25 : 0.9,
          ),
          boxShadow: on
              ? const [BoxShadow(color: Color(0x550EA5E9), blurRadius: 10, offset: Offset(0, 2))]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: on ? FontWeight.w900 : FontWeight.w700,
            color: on ? Colors.white : (p.isDark ? const Color(0xFFE2E8F0) : p.textPrimary),
          ),
        ),
      ),
    );
  }

  Widget _dataSourceBadge(StudioPalette p, String? source) {
    final pair = switch (source) {
      'sparkdata_authenticated' => ('✓ 鉴权真实行情', 'green'),
      'sparkdata_public_preview' => ('✓ 公开白名单真日线', 'cyan'),
      'byod_local' => ('📂 本地 BYOD 行情', 'cyan'),
      'local_sqlite_cache' => ('💾 本地缓存行情', 'cyan'),
      'synthetic_demo' => ('⚙ 合成演示（禁铸卡）', 'amber'),
      _ => null,
    };
    if (pair == null) return const SizedBox.shrink();
    return MiniTag.tone(p, pair.$1, pair.$2);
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
      'verified_python_real' || 'L3' || 'L3_VERIFIED' => '真实行情 · 本机实算',
      'holdout_pit_verified' || 'L4' || 'L4_HOLDOUT_PIT' => '真实行情 + 盲考复核',
      'shadow_incubated_30d' || 'L5' => '30 天模拟盘实证',
      'public_whitelist_real' || 'L2' => '公开真实日线',
      'rust_fallback_real' || 'L1' => '真实日线基础测算',
      'synthetic_demo' || 'L0' => '演示数据（不能存库）',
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
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MiniTag.tone(
                p,
                '数据来源：${_formatEvidenceLevelLabel(evRaw)}',
                mintable ? 'cyan' : 'amber',
              ),
              _inlineKv(p, '测算天数', barCnt > 0 ? '$barCnt 个交易日' : '—', barCnt >= 180 ? p.emerald : p.amber),
              _inlineKv(p, '时间段', dateRange.isEmpty ? '—' : dateRange, p.textSecondary),
              if (trialCnt != null && trialCnt > 0)
                _inlineKv(p, '测试次数', '第 $trialCnt 次', p.violet),
              if (holdoutSharpe is num)
                _inlineKv(p, '盲考稳健分', holdoutSharpe.toStringAsFixed(2), p.cyan),
            ],
          ),
          if (capReason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '⚖ 评级上限：$capReason',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.amber, height: 1.4),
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

  /// 顶部策略工坊工位卡片：AI为主展示 AI 员工机器人 +「更换员工」；人工为主收起为极简静默条 +「临时召唤 AI 帮改」。
  Widget _buildWorkshopStaffBar(StudioPalette p, StudioStore s) {
    if (s.collabMode == 'manual') {
      return Container(
        key: const Key('lab_staff_bar'),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.amberLine),
        ),
        child: Row(
          children: [
            StudioDot(color: p.amber, size: 7.5),
            const SizedBox(width: 9),
            Text(
              '人工为主模式',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '代码区已自由解锁 · 本机按 A 股真实行情执行 6 关检验',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.6, color: p.textSecondary),
              ),
            ),
            const SizedBox(width: 10),
            StudioBtn(
              key: const Key('lab_temp_wake_ai_btn'),
              p: p,
              label: '🤖 临时召唤 AI 帮改',
              variant: 'violet',
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              onTap: () async {
                final ok = await confirmOrSetupTempAiAssist(
                  context,
                  p,
                  s,
                  taskLabel: '让 AI 协助编写或优化策略',
                );
                if (!ok || !mounted) return;
                setState(() => _dnaMode = 'prompt');
              },
            ),
          ],
        ),
      );
    }

    final mode = _orchMode;
    final modeLabel = mode == 'single' ? '单工位' : (mode == 'multi' ? '三工位' : '红蓝对抗');
    final routes = s.roleRoutes;
    final slots = <({String key, String role, String assigned})>[
      (key: 'writer', role: '1号工位：策略编辑员', assigned: '${routes['writer'] ?? ''}'.trim()),
      if (mode != 'single')
        (key: 'reviewer', role: '2号工位：策略审查员', assigned: '${routes['reviewer'] ?? ''}'.trim()),
      if (mode == 'multi')
        (key: 'optimizer', role: '3号工位：优化精简员', assigned: '${routes['optimizer'] ?? ''}'.trim()),
    ];

    return Container(
      key: const Key('lab_staff_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            '策略工坊工位',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
          ),
          const SizedBox(width: 8),
          MiniTag.tone(p, modeLabel, 'violet'),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (int i = 0; i < slots.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Builder(
                      builder: (_) {
                        final slot = slots[i];
                        final assigned = slot.assigned;
                        final st = assigned.isEmpty ? null : s.resolveModelNameStatus(assigned);
                        final isPinging =
                            st != null && st.providerId.isNotEmpty && s.pingingProviderIds.contains(st.providerId);
                        return ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 245, maxWidth: 320),
                          child: AiStationCard(
                            p: p,
                            roleName: slot.role,
                            assignedModel: assigned,
                            isPinging: isPinging,
                            status: st?.status ?? 'unassigned',
                            latencyMs: st?.latencyMs ?? 0,
                            message: st?.message ?? '',
                            hasCustomPersona: s.workshopSlotHasCustomPersona(slot.key),
                            configButtonKey: Key('lab_persona_btn_${slot.key}'),
                            onConfigurePersona: () => showWorkshopStationPersonaDialog(
                              context,
                              p,
                              s,
                              slot: slot.key,
                              roleName: slot.role,
                              assignedModel: assigned,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          StudioBtn(
            key: const Key('lab_change_staff_btn'),
            p: p,
            label: '更换员工',
            variant: 'cta',
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            onTap: () => s.reopenJourney(stage: 2),
          ),
        ],
      ),
    );
  }

  Widget _buildHardBlockCardBanner(StudioPalette p, JsonMap card) {
    final reason = '${card['reason'] ?? '触发安全或交易铁律硬拦截'}';
    final issues = (card['issues'] as List?)?.map((e) => '$e').where((e) => e.trim().isNotEmpty).toList() ?? const [];
    final outcome = '${card['review_outcome'] ?? 'hard_blocked'}';
    final title = outcome == 'ast_blocked' ? '🛡 本地安全沙箱已拦截违规源码' : '🛑 红队二审已硬拦截本次改写';
    return Container(
      key: const Key('lab_hard_block_card'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: p.coralSoft.withValues(alpha: p.isDark ? 0.36 : 0.72),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.coralLine, width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: p.coral),
                ),
              ),
              MiniTag.tone(p, '原安全源码已保留 · 未扣试错账本', 'coral'),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            reason,
            style: TextStyle(fontSize: 12.2, color: p.textPrimary, height: 1.45),
          ),
          if (issues.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final item in issues.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: 2.5),
                child: Text(
                  '• $item',
                  style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.4),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildCollapsibleReviewTrace(StudioPalette p, List<JsonMap> trace) {
    return Container(
      key: const Key('lab_review_trace_box'),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('lab_review_trace_toggle'),
            onTap: () => setState(() => _showReviewTrace = !_showReviewTrace),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7.5),
              child: Row(
                children: [
                  Icon(Icons.fact_check_outlined, size: 15, color: p.cyan),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '查看本轮蓝红内审记录（${trace.length} 步）',
                      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textSecondary),
                    ),
                  ),
                  Icon(
                    _showReviewTrace ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 18,
                    color: p.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_showReviewTrace)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(height: 1, color: p.borderSubtle),
                  const SizedBox(height: 7),
                  for (final step in trace) ...[
                    Builder(
                      builder: (_) {
                        final approved = step['approved'] == true;
                        final sev = '${step['severity'] ?? 'none'}';
                        final stepName = switch ('${step['step'] ?? ''}') {
                          'ast_precheck_1' => '本地安全预检',
                          'blue_ast_fix_passed' => '蓝队安全自修',
                          'ast_precheck_after_fix' => '修复后预检拦截',
                          'red_review_1' => '红队一审',
                          'blue_rework_1' => '蓝队按意见返工',
                          'blue_rework_ast_blocked' => '返工预检拦截',
                          'blue_rework_error' => '蓝队返工受阻',
                          'writer_call_error' => '蓝队调用受阻',
                          'red_review_2' => '红队二审',
                          'optimizer_prune' => '3号优化精简',
                          _ => '${step['step'] ?? '审查节点'}',
                        };
                        final model = '${step['model'] ?? ''}'.trim();
                        final persona = '${step['persona_label'] ?? ''}'.trim();
                        final notes = '${step['notes'] ?? ''}'.trim();
                        final issues = (step['issues'] as List?)?.map((e) => '$e').where((e) => e.trim().isNotEmpty).toList() ?? const [];
                        final tone = approved
                            ? 'green'
                            : (sev == 'blocker' ? 'coral' : 'amber');
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.borderSubtle),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  MiniTag.tone(p, stepName, tone),
                                  if (model.isNotEmpty)
                                    Text(
                                      persona.isNotEmpty ? '$model · $persona' : model,
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                                    ),
                                ],
                              ),
                              if (notes.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(notes, style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.42)),
                              ],
                              if (issues.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                for (final iss in issues.take(3))
                                  Text('• $iss', style: TextStyle(fontSize: 11.4, color: p.textMuted, height: 1.38)),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _choiceChip(StudioPalette p, String label, bool active, Color accent, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: p.isDark ? 0.22 : 0.14) : p.elevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? accent.withValues(alpha: 0.65) : p.borderSubtle),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? accent : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _inlineKv(StudioPalette p, String k, String v, Color vc) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$k ', style: TextStyle(fontSize: 12, color: p.textMuted)),
        Text(
          v,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: vc,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _varToken(StudioPalette p, String label, {required bool isData}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: isData ? p.emeraldSoft : p.violetSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isData ? p.emeraldLine : p.violetLine),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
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
        Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: p.textSecondary))),
        const SizedBox(width: 10),
        Text(tag, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: col)),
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
          Text(k, style: TextStyle(fontSize: 12, color: p.textMuted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              v,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 17,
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
