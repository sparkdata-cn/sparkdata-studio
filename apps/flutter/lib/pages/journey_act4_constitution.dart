import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_fx.dart';

/// 第 4 幕：「定好我的交易铁律」精简大画幅风控舞台
/// - 顶部：系统底层安全锁（始终生效、不可关闭）
/// - 主体（4 列对齐大画幅）：
///   1) 核心保命数字（本金 / 总回撤刹车 / 单笔止损 / 单票上限）+ 3 档一键风险偏好
///   2) 8 项引擎 100% 硬拦截避雷开关（4 列 × 2 行舒展大卡）
///   3) 个人拉黑股票黑名单（输入代码一键永久禁买，支持随时移除）
class JourneyAct4Constitution extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final VoidCallback onBack;
  final VoidCallback onSkipNext;
  final VoidCallback onSignedNext;
  final VoidCallback onReturnCockpit;

  const JourneyAct4Constitution({
    super.key,
    required this.store,
    required this.p,
    required this.onBack,
    required this.onSkipNext,
    required this.onSignedNext,
    required this.onReturnCockpit,
  });

  @override
  State<JourneyAct4Constitution> createState() => _JourneyAct4ConstitutionState();
}

class _JourneyAct4ConstitutionState extends State<JourneyAct4Constitution> {
  late final TextEditingController _ddCtrl;
  late final TextEditingController _stopCtrl;
  late final TextEditingController _posCapCtrl;
  final TextEditingController _blacklistCtrl = TextEditingController();

  bool _saving = false;
  bool _addingBlacklist = false;
  Timer? _numAutoSaveTimer;
  bool _numDirty = false;
  String? _activePresetId;

  @override
  void initState() {
    super.initState();
    final c = widget.store.constitution;
    _ddCtrl = TextEditingController(
      text: ((c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0).abs().toStringAsFixed(0),
    );
    _stopCtrl = TextEditingController(
      text: ((c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0).abs().toStringAsFixed(0),
    );
    _posCapCtrl = TextEditingController(
      text: ((c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0).toStringAsFixed(0),
    );
    _activePresetId = _detectPresetFromConstitution(c);
  }

  String? _detectPresetFromConstitution(JsonMap c) {
    final dd = ((c['max_drawdown_limit_pct'] as num?)?.toDouble() ?? -12.0).abs().round();
    final sl = ((c['single_trade_stop_pct'] as num?)?.toDouble() ?? -6.0).abs().round();
    final cap = ((c['single_position_cap_pct'] as num?)?.toDouble() ?? 25.0).abs().round();
    final banSt = (c['ban_st'] ?? c['forbid_st']) != false;
    final banSubNew = c['ban_new_ipo_days'] is num
        ? (c['ban_new_ipo_days'] as num) > 0
        : (c['forbid_sub_new_60d'] != false);
    final banBse = (c['ban_bse'] ?? c['forbid_bse'] ?? c['forbid_beijing']) == true;
    final banStar = (c['ban_star'] ?? c['forbid_star']) == true;
    final banChinext = (c['ban_chinext'] ?? c['forbid_chinext']) == true;
    final banPenny = (c['ban_penny_stock'] ?? c['forbid_penny_stock']) == true;
    final banLowLiq = (c['ban_low_liquidity'] ?? c['forbid_low_liquidity']) == true;
    final banLimitChase = (c['ban_limit_chase'] ?? c['forbid_limit_chase']) != false;

    if (dd == 8 && sl == 5 && cap == 20 && banSt && banSubNew && banBse && banStar && banChinext && banPenny && banLowLiq && banLimitChase) {
      return 'conservative';
    }
    if (dd == 12 && sl == 6 && cap == 25 && banSt && banSubNew && !banBse && !banStar && !banChinext && !banPenny && !banLowLiq && banLimitChase) {
      return 'balanced';
    }
    if (dd == 18 && sl == 9 && cap == 35 && banSt && !banSubNew && !banBse && !banStar && !banChinext && !banPenny && !banLowLiq && !banLimitChase) {
      return 'aggressive';
    }
    return null;
  }

  @override
  void dispose() {
    _numAutoSaveTimer?.cancel();
    if (_numDirty) {
      _flushNumAutoSave();
    }
    _ddCtrl.dispose();
    _stopCtrl.dispose();
    _posCapCtrl.dispose();
    _blacklistCtrl.dispose();
    super.dispose();
  }

  void _scheduleNumAutoSave() {
    _numDirty = true;
    if (_activePresetId != null) {
      setState(() => _activePresetId = null);
    }
    _numAutoSaveTimer?.cancel();
    _numAutoSaveTimer = Timer(const Duration(milliseconds: 450), _flushNumAutoSave);
  }

  void _flushNumAutoSave() {
    _numAutoSaveTimer?.cancel();
    _numDirty = false;
    final ddRaw = double.tryParse(_ddCtrl.text.trim());
    final slRaw = double.tryParse(_stopCtrl.text.trim());
    final posRaw = double.tryParse(_posCapCtrl.text.trim());
    if (ddRaw == null && slRaw == null && posRaw == null) return;
    final payload = <String, dynamic>{};
    if (ddRaw != null) payload['max_drawdown_limit_pct'] = -(ddRaw.abs().clamp(1.0, 60.0));
    if (slRaw != null) payload['single_trade_stop_pct'] = -(slRaw.abs().clamp(1.0, 40.0));
    if (posRaw != null) payload['single_position_cap_pct'] = posRaw.abs().clamp(5.0, 100.0);
    unawaited(widget.store.saveConstitution(payload, silentToast: true));
  }

  void _applyRiskPreset(
    StudioStore s, {
    required String gearId,
    required double dd,
    required double sl,
    required double cap,
    required bool banSt,
    required bool banBse,
    required bool banStar,
    required bool banChinext,
    required int banNewIpoDays,
    required bool banPenny,
    required bool banLowLiq,
    required bool banLimitChase,
  }) {
    _numAutoSaveTimer?.cancel();
    _numDirty = false;
    setState(() {
      _activePresetId = gearId;
      _ddCtrl.text = dd.toStringAsFixed(0);
      _stopCtrl.text = sl.toStringAsFixed(0);
      _posCapCtrl.text = cap.toStringAsFixed(0);
    });
    s.saveConstitution(
      {
        'max_drawdown_limit_pct': -dd,
        'single_trade_stop_pct': -sl,
        'single_position_cap_pct': cap,
        'ban_st': banSt,
        'ban_bse': banBse,
        'ban_star': banStar,
        'ban_chinext': banChinext,
        'ban_new_ipo_days': banNewIpoDays,
        'ban_penny_stock': banPenny,
        'ban_low_liquidity': banLowLiq,
        'ban_limit_chase': banLimitChase,
      },
      silentToast: true,
    );
    // 同步切换风控中心档位，消除第 4 幕交易铁律与风控中心仪表盘清仓线分裂
    s.selectRiskGear(gearId, silentToast: true);
  }

  Future<void> _submitBlacklist(StudioStore s) async {
    final raw = _blacklistCtrl.text.trim();
    if (raw.isEmpty || _addingBlacklist) return;
    setState(() => _addingBlacklist = true);
    final ok = await s.addConstitutionBlacklist(symbol: raw, name: '', reason: '个人定铁律拉黑');
    if (mounted) {
      setState(() {
        _addingBlacklist = false;
        if (ok) _blacklistCtrl.clear();
      });
    }
  }

  Future<void> _saveAndProceed(StudioStore s) async {
    _numAutoSaveTimer?.cancel();
    _numDirty = false;
    final dd = (double.tryParse(_ddCtrl.text.trim()) ?? 12).abs().clamp(1.0, 60.0);
    final sl = (double.tryParse(_stopCtrl.text.trim()) ?? 6).abs().clamp(1.0, 40.0);
    final pos = (double.tryParse(_posCapCtrl.text.trim()) ?? 25).abs().clamp(5.0, 100.0);
    setState(() => _saving = true);
    await s.saveConstitution(
      {
        'max_drawdown_limit_pct': -dd,
        'single_trade_stop_pct': -sl,
        'single_position_cap_pct': pos,
      },
      silentToast: true,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (s.isQuickReturnToCockpit) {
      widget.onReturnCockpit();
    } else {
      widget.onSignedNext();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final c = s.constitution;
    final isReturning = s.isQuickReturnToCockpit;

    final banSt = (c['ban_st'] ?? c['forbid_st']) != false;
    final banSubNew = c['ban_new_ipo_days'] is num
        ? (c['ban_new_ipo_days'] as num) > 0
        : (c['forbid_sub_new_60d'] != false);
    final banBse = (c['ban_bse'] ?? c['forbid_bse'] ?? c['forbid_beijing']) == true;
    final banStar = (c['ban_star'] ?? c['forbid_star']) == true;
    final banChinext = (c['ban_chinext'] ?? c['forbid_chinext']) == true;
    final banPenny = (c['ban_penny_stock'] ?? c['forbid_penny_stock']) == true;
    final banLowLiq = (c['ban_low_liquidity'] ?? c['forbid_low_liquidity']) == true;
    final banLimitChase = (c['ban_limit_chase'] ?? c['forbid_limit_chase']) != false;

    final blacklist = objects(c['blacklist']);

    void toggleSwitch(Map<String, dynamic> patch) {
      final numPatch = <String, dynamic>{};
      final ddRaw = double.tryParse(_ddCtrl.text.trim());
      final slRaw = double.tryParse(_stopCtrl.text.trim());
      final posRaw = double.tryParse(_posCapCtrl.text.trim());
      if (ddRaw != null) numPatch['max_drawdown_limit_pct'] = -(ddRaw.abs().clamp(1.0, 60.0));
      if (slRaw != null) numPatch['single_trade_stop_pct'] = -(slRaw.abs().clamp(1.0, 40.0));
      if (posRaw != null) numPatch['single_position_cap_pct'] = posRaw.abs().clamp(5.0, 100.0);

      final preview = <String, dynamic>{...c, ...numPatch, ...patch};
      final savePayload = <String, dynamic>{...patch};
      if (_numDirty) {
        _numAutoSaveTimer?.cancel();
        _numDirty = false;
        savePayload.addAll(numPatch);
      }
      setState(() => _activePresetId = _detectPresetFromConstitution(preview));
      s.saveConstitution(savePayload, silentToast: true);
    }

    final switches = <({String key, String title, String sub, bool active, VoidCallback onTap})>[
      (
        key: 'sw_st',
        title: '不买 ST 退市风险股',
        sub: '排除 *ST / ST 暴雷风险票',
        active: banSt,
        onTap: () => toggleSwitch({'ban_st': !banSt, 'forbid_st': !banSt}),
      ),
      (
        key: 'sw_subnew',
        title: '不买上市不满 60 天新股',
        sub: '躲开次新股剧烈涨跌波动',
        active: banSubNew,
        onTap: () => toggleSwitch({'ban_new_ipo_days': !banSubNew ? 60 : 0, 'forbid_sub_new_60d': !banSubNew}),
      ),
      (
        key: 'sw_bse',
        title: '不买北交所股票',
        sub: '避开 ±30% 高波动板块',
        active: banBse,
        onTap: () => toggleSwitch({'ban_bse': !banBse, 'forbid_bse': !banBse}),
      ),
      (
        key: 'sw_star',
        title: '不买科创板（688 开头）',
        sub: '没开科创权限一键屏蔽',
        active: banStar,
        onTap: () => toggleSwitch({'ban_star': !banStar}),
      ),
      (
        key: 'sw_chinext',
        title: '不买创业板（300 开头）',
        sub: '按自己交易权限过滤双创',
        active: banChinext,
        onTap: () => toggleSwitch({'ban_chinext': !banChinext}),
      ),
      (
        key: 'sw_penny',
        title: '不买 2 元以下低价股',
        sub: '远离面值退市高危区间',
        active: banPenny,
        onTap: () => toggleSwitch({'ban_penny_stock': !banPenny}),
      ),
      (
        key: 'sw_lowliq',
        title: '不买冷门小成交股',
        sub: '过滤日均成交低于 5000 万',
        active: banLowLiq,
        onTap: () => toggleSwitch({'ban_low_liquidity': !banLowLiq}),
      ),
      (
        key: 'sw_limit',
        title: '不追涨停 / 不接跌停',
        sub: '拒绝极端情绪盲目追杀',
        active: banLimitChase,
        onTap: () => toggleSwitch({'ban_limit_chase': !banLimitChase}),
      ),
    ];

    final activeCnt = switches.where((x) => x.active).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 10, 32, 14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 主标题与简洁副标题
                    ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFFFFFF), Color(0xFFE0F2FE), Color(0xFF93C5FD)],
                      ).createShader(bounds),
                      child: const Text(
                        '定好我的交易铁律',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 5.0,
                          height: 1.15,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      '先管住手再谈赚钱：全部由引擎 100% 硬拦截执行，帮你在实盘守住底线',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14.8, color: Color(0xFF94A3B8), letterSpacing: 0.4),
                    ),
                    const SizedBox(height: 14),

                    // =========================================================
                    // 系统底层安全锁（始终生效、不可关闭）
                    // =========================================================
                    Container(
                      key: const Key('act4_layer1_safety_locks'),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0x2810B981), Color(0x1E0284C7)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x5534D399)),
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_rounded, size: 16.5, color: Color(0xFF6EE7B7)),
                              SizedBox(width: 7),
                              Text(
                                '系统底层安全锁（始终生效、不可关闭）：',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFFD1FAE5)),
                              ),
                            ],
                          ),
                          _lockedPill('绝不托管券商密码'),
                          _lockedPill('禁止偷看后市行情'),
                          _lockedPill('真实 A 股 T+1 与涨跌停'),
                          _lockedPill('实盘防疯单总闸'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // =========================================================
                    // 主大画幅硬风控工作台：4 核心数字 + 4×2 共 8 项硬避雷开关 + 个人拉黑股票
                    // =========================================================
                    Container(
                      key: const Key('act4_layer2_hard_panel'),
                      padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
                      decoration: BoxDecoration(
                        color: const Color(0xB809142A),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0x4D38BDF8), width: 1.2),
                        boxShadow: const [
                          BoxShadow(color: Color(0x40020617), blurRadius: 26, offset: Offset(0, 10)),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. 顶部栏：核心保命数字 + 一键套用风险偏好
                          Row(
                            children: [
                              const Text(
                                '核心保命底线',
                                style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                              const SizedBox(width: 11),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                                decoration: BoxDecoration(
                                  color: const Color(0x2810B981),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0x7034D399)),
                                ),
                                child: const Text(
                                  '引擎 100% 硬拦截',
                                  style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: Color(0xFF6EE7B7)),
                                ),
                              ),
                              const Spacer(),
                              Wrap(
                                spacing: 8,
                                children: [
                                  _presetBtn(
                                    gearId: 'conservative',
                                    label: '🛡 保守稳健',
                                    active: _activePresetId == 'conservative',
                                    grad: const [Color(0xFF059669), Color(0xFF0D9488)],
                                    borderCol: const Color(0xCC6EE7B7),
                                    glowCol: const Color(0x5510B981),
                                    onTap: () => _applyRiskPreset(
                                      s,
                                      gearId: 'conservative',
                                      dd: 8,
                                      sl: 5,
                                      cap: 20,
                                      banSt: true,
                                      banBse: true,
                                      banStar: true,
                                      banChinext: true,
                                      banNewIpoDays: 60,
                                      banPenny: true,
                                      banLowLiq: true,
                                      banLimitChase: true,
                                    ),
                                  ),
                                  _presetBtn(
                                    gearId: 'balanced',
                                    label: '⚖ 均衡标准（推荐）',
                                    active: _activePresetId == 'balanced',
                                    grad: const [Color(0xFF2563EB), Color(0xFF0284C7)],
                                    borderCol: const Color(0xCC7DD3FC),
                                    glowCol: const Color(0x5538BDF8),
                                    onTap: () => _applyRiskPreset(
                                      s,
                                      gearId: 'balanced',
                                      dd: 12,
                                      sl: 6,
                                      cap: 25,
                                      banSt: true,
                                      banBse: false,
                                      banStar: false,
                                      banChinext: false,
                                      banNewIpoDays: 60,
                                      banPenny: false,
                                      banLowLiq: false,
                                      banLimitChase: true,
                                    ),
                                  ),
                                  _presetBtn(
                                    gearId: 'aggressive',
                                    label: '⚡ 积极进取',
                                    active: _activePresetId == 'aggressive',
                                    grad: const [Color(0xFFD97706), Color(0xFFEA580C)],
                                    borderCol: const Color(0xCCFCD34D),
                                    glowCol: const Color(0x55F59E0B),
                                    onTap: () => _applyRiskPreset(
                                      s,
                                      gearId: 'aggressive',
                                      dd: 18,
                                      sl: 9,
                                      cap: 35,
                                      banSt: true,
                                      banBse: false,
                                      banStar: false,
                                      banChinext: false,
                                      banNewIpoDays: 0,
                                      banPenny: false,
                                      banLowLiq: false,
                                      banLimitChase: false,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // 4 项核心保命数字（初始模拟资金固定 100 万元，不允许更改）
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _lockedCapitalField()),
                              const SizedBox(width: 14),
                              Expanded(child: _numField('总亏多少刹车 (%)', _ddCtrl, '1~60% · 跌破立刻降仓保命')),
                              const SizedBox(width: 14),
                              Expanded(child: _numField('单笔买错止损 (%)', _stopCtrl, '1~40% · 买错认赔绝不深套')),
                              const SizedBox(width: 14),
                              Expanded(child: _numField('单只股最多买 (%)', _posCapCtrl, '5~100% · 防止重仓押单票')),
                            ],
                          ),

                          const SizedBox(height: 16),
                          const Divider(color: Color(0x2294A3B8), height: 1),
                          const SizedBox(height: 14),

                          // 2. 8 项硬性避雷开关（宽屏 4×2 舒展对齐，窄屏自动 2×4）
                          Row(
                            children: [
                              const Text(
                                '硬性避雷开关',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                              const SizedBox(width: 11),
                              Text(
                                '已开启 $activeCnt/${switches.length} 项 · 命中即自动禁买，可随时开关',
                                style: const TextStyle(fontSize: 13.8, color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 11),
                          LayoutBuilder(
                            builder: (context, box) {
                              final cols = box.maxWidth >= 920 ? 4 : 2;
                              final rows = (switches.length / cols).ceil();
                              return Column(
                                children: [
                                  for (int r = 0; r < rows; r++) ...[
                                    if (r > 0) const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        for (int col = 0; col < cols; col++) ...[
                                          if (col > 0) const SizedBox(width: 12),
                                          Expanded(
                                            child: (r * cols + col < switches.length)
                                                ? _switchCard(switches[r * cols + col])
                                                : const SizedBox.shrink(),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),

                          const SizedBox(height: 16),
                          const Divider(color: Color(0x2294A3B8), height: 1),
                          const SizedBox(height: 14),

                          // 3. 个人拉黑股票区（横向舒展，干净零干扰）
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const Text(
                                '🚫 个人拉黑股票',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                              const SizedBox(width: 10),
                              const Text(
                                '伤过心的股票加入黑名单，引擎永久禁买',
                                style: TextStyle(fontSize: 13.8, color: Color(0xFF94A3B8)),
                              ),
                              const Spacer(),
                              SizedBox(
                                width: 280,
                                height: 42,
                                child: TextField(
                                  key: const Key('act4_blacklist_input'),
                                  controller: _blacklistCtrl,
                                  onSubmitted: (_) => _submitBlacklist(s),
                                  style: const TextStyle(fontSize: 14, color: Colors.white),
                                  decoration: InputDecoration(
                                    hintText: '输入 6 位股票代码（如 600000）…',
                                    hintStyle: const TextStyle(fontSize: 13.2, color: Color(0xFF64748B)),
                                    filled: true,
                                    fillColor: const Color(0x88040A17),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(color: Color(0x3694A3B8)),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      borderSide: const BorderSide(color: Color(0xAAFB7185)),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                              InkWell(
                                key: const Key('act4_add_blacklist_btn'),
                                onTap: _addingBlacklist ? null : () => _submitBlacklist(s),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  height: 42,
                                  padding: const EdgeInsets.symmetric(horizontal: 15),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0x28F43F5E),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0x80FB7185)),
                                  ),
                                  child: Text(
                                    _addingBlacklist ? '拉黑中…' : '＋ 加入黑名单',
                                    style: const TextStyle(fontSize: 13.8, fontWeight: FontWeight.w800, color: Color(0xFFFFE4E6)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (blacklist.isEmpty)
                            const Text(
                              '当前黑名单为空（以后遇到不想再碰的股票，随时输入代码即可拉黑）',
                              style: TextStyle(fontSize: 13.2, color: Color(0xFF94A3B8)),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 7,
                              children: blacklist.map((b) {
                                final sym = '${b['symbol'] ?? ''}';
                                final nm = '${b['name'] ?? sym}';
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0x28F43F5E),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0x70FB7185)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        nm == sym ? sym : '$nm ($sym)',
                                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFFFFE4E6)),
                                      ),
                                      const SizedBox(width: 6),
                                      InkWell(
                                        onTap: () => s.removeConstitutionBlacklist(sym),
                                        child: const Icon(Icons.close_rounded, size: 15.5, color: Color(0xFFFDA4AF)),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // =====================================================================
        // 底部固定操作栏
        // =====================================================================
        Container(
          padding: const EdgeInsets.fromLTRB(32, 11, 32, 13),
          decoration: const BoxDecoration(
            color: Color(0xD9050B18),
            border: Border(top: BorderSide(color: Color(0x2238BDF8))),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1640),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _ghostBtn(
                    isReturning ? '← 返回主控台' : '← 返回上一步',
                    isReturning ? widget.onReturnCockpit : widget.onBack,
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isReturning)
                        _ghostBtn(
                          '沿用默认，进入主控台 →',
                          widget.onSkipNext,
                          key: const Key('journey_const_skip_btn'),
                        ),
                      SizedBox(
                        width: isReturning ? 228 : 246,
                        child: SheenHeroButton(
                          key: const Key('journey_const_next_btn'),
                          height: 44,
                          enabled: !_saving,
                          showSheen: !_saving,
                          gradientColors: const [Color(0xFF2563EB), Color(0xFF0284C7), Color(0xFF10B981)],
                          borderColor: const Color(0xB87DD3FC),
                          shadowColor: const Color(0x662563EB),
                          onTap: _saving ? null : () => _saveAndProceed(s),
                          child: Text(
                            _saving
                                ? '保存铁律中…'
                                : (isReturning ? '✓ 保存铁律并返回主控台' : '🛡 签下铁律，进入主控台 →'),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.8, fontWeight: FontWeight.w900, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _lockedPill(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: const Color(0x26064E3B),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: const Color(0x5534D399)),
      ),
      child: Text(
        '✓ $text',
        style: const TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: Color(0xFFA7F3D0)),
      ),
    );
  }

  Widget _presetBtn({
    required String gearId,
    required String label,
    required bool active,
    required List<Color> grad,
    required Color borderCol,
    required Color glowCol,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: Key('act4_preset_$gearId'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          gradient: active
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: grad,
                )
              : null,
          color: active ? null : const Color(0x16FFFFFF),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active ? borderCol : const Color(0x3694A3B8),
            width: active ? 1.4 : 1.0,
          ),
          boxShadow: active
              ? [BoxShadow(color: glowCol, blurRadius: 12, offset: const Offset(0, 2))]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              const Icon(Icons.check_circle_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13.8,
                fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                color: active ? Colors.white : const Color(0xFFCBD5E1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lockedCapitalField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Flexible(
              child: Text(
                '初始模拟资金 (¥)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1)),
              ),
            ),
            SizedBox(width: 6),
            Icon(Icons.lock_rounded, size: 14, color: Color(0xFF6EE7B7)),
          ],
        ),
        const SizedBox(height: 7),
        Container(
          key: const Key('act4_locked_capital_box'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0x66040A17),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0x4D34D399)),
          ),
          child: const Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '1,000,000',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFD1FAE5),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              SizedBox(width: 10),
              Text(
                '100万元',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6EE7B7)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          '固定 100 万元模拟盘本金',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
        ),
      ],
    );
  }

  Widget _numField(String label, TextEditingController ctrl, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1)),
        ),
        const SizedBox(height: 7),
        TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _scheduleNumAutoSave(),
          onEditingComplete: _flushNumAutoSave,
          onTapOutside: (_) {
            if (_numDirty) _flushNumAutoSave();
          },
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
            color: Colors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0x88040A17),
            contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0x3894A3B8)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xAA38BDF8)),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
        ),
      ],
    );
  }

  Widget _switchCard(({String key, String title, String sub, bool active, VoidCallback onTap}) item) {
    return InkWell(
      key: Key('act4_${item.key}'),
      onTap: item.onTap,
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        decoration: BoxDecoration(
          color: item.active ? const Color(0x2AF43F5E) : const Color(0x4A060D1E),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: item.active ? const Color(0x88FB7185) : const Color(0x3094A3B8),
            width: item.active ? 1.3 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              item.active ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: item.active ? const Color(0xFFFDA4AF) : const Color(0xFF64748B),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: item.active ? const Color(0xFFFFE4E6) : const Color(0xFFCBD5E1),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: item.active ? const Color(0xCCFDC4CE) : const Color(0xFF94A3B8),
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

  Widget _ghostBtn(String label, VoidCallback? onTap, {Key? key}) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0x18FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x3694A3B8)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.2,
            fontWeight: FontWeight.w700,
            color: onTap == null ? const Color(0xFF64748B) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
    );
  }
}
