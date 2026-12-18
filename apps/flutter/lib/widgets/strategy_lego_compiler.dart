/// 乐高式 4 槽可视化策略积木定义与确定性 Prompt / Python 双向编译器。
library;

class LegoSlotOption {
  final String id;
  final String label;
  final String desc;
  final String? requiredModule; // null 表示仅需免费「基础行情」
  final String? fallbackId;

  const LegoSlotOption({
    required this.id,
    required this.label,
    required this.desc,
    this.requiredModule,
    this.fallbackId,
  });
}

class StrategyArchetypeSpec {
  final String code;
  final String icon;
  final String name;
  final String tagline;
  final String strategyKind;
  final String regimeFilter;
  final String entrySignal;
  final String sizingMode;
  final String exitRule;
  final List<String> dataTags;
  final String? paidModuleHint;

  const StrategyArchetypeSpec({
    required this.code,
    required this.icon,
    required this.name,
    required this.tagline,
    required this.strategyKind,
    required this.regimeFilter,
    required this.entrySignal,
    required this.sizingMode,
    required this.exitRule,
    required this.dataTags,
    this.paidModuleHint,
  });
}

class CompiledLegoResult {
  final String promptDna;
  final String pythonCode;
  final String strategyKind;
  final int defaultLookback;
  final double defaultStopLoss;

  const CompiledLegoResult({
    required this.promptDna,
    required this.pythonCode,
    required this.strategyKind,
    required this.defaultLookback,
    required this.defaultStopLoss,
  });
}

const legoRegimeOptions = <LegoSlotOption>[
  LegoSlotOption(id: 'all_weather', label: '不挑行情，有信号就买', desc: '不管大盘好坏，只要触发买点就按规则出手'),
  LegoSlotOption(id: 'ma60_bull', label: '站稳 60 日线才多买', desc: '股价在 60 日均线上才正常买，跌破缩成轻仓'),
  LegoSlotOption(id: 'low_vol_zone', label: '走势平稳时才重仓', desc: '股价大起大落时自动减半仓，少挨打'),
  LegoSlotOption(id: 'defensive_switch', label: '走弱自动缩到轻仓', desc: '跌破 40 日均线自动降到 25% 轻仓防守'),
];

const legoEntryOptions = <LegoSlotOption>[
  LegoSlotOption(id: 'mom_20', label: '近 20 天越走越强买', desc: '免费基础行情 · 价格走强且成交顺畅就跟进'),
  LegoSlotOption(id: 'ma_cross', label: '短线均线上穿长线买', desc: '免费基础行情 · 10 日线上穿 30 日线顺势买'),
  LegoSlotOption(id: 'oversold_dip', label: '大势向上时回踩低吸', desc: '免费基础行情 · 中期趋势没坏时逢回调低买'),
  LegoSlotOption(id: 'dividend_guard', label: '稳健股守着均线拿', desc: '免费基础行情 · 趋势不破就稳稳拿着，少折腾'),
  LegoSlotOption(
    id: 'fin_pit_shield',
    label: '看真财报避开雷股',
    desc: '需「财报基本面」· 只用当时已公开财报，不搞马后炮',
    requiredModule: 'financial',
    fallbackId: 'dividend_guard',
  ),
  LegoSlotOption(
    id: 'val_pe_quantile',
    label: '股价便宜时多买点',
    desc: '需「贵不贵与波动」· 市盈率/市净率偏低时加仓',
    requiredModule: 'valuation',
    fallbackId: 'oversold_dip',
  ),
  LegoSlotOption(
    id: 'cap_flow_confirm',
    label: '主力资金流入确认买',
    desc: '需「主力资金与两融」· 放量且大资金流入才买',
    requiredModule: 'capital',
    fallbackId: 'ma_cross',
  ),
  LegoSlotOption(
    id: 'res_consensus_up',
    label: '机构上调业绩预期买',
    desc: '需「机构预期与评级」· 机构看好业绩上调时顺势买',
    requiredModule: 'research',
    fallbackId: 'mom_20',
  ),
];

const legoSizingOptions = <LegoSlotOption>[
  LegoSlotOption(id: 'inv_vol', label: '稳股多买 · 波动大少买', desc: '按近期涨跌幅度自动调仓，波动越剧烈买得越轻'),
  LegoSlotOption(id: 'fixed_80', label: '看好就买 8 成仓', desc: '触发买点稳定买 8 成仓，留 2 成备用金'),
  LegoSlotOption(id: 'half_kelly', label: '最多只买半仓 (55%)', desc: '仓位封顶 55%，永远留足现金防突然大跌'),
  LegoSlotOption(id: 'step_scale', label: '分批慢慢加仓', desc: '信号强买 8.5 成，信号一般只买 4.5 成'),
];

const legoExitOptions = <LegoSlotOption>[
  LegoSlotOption(id: 'sl_8', label: '跌超 8% 立刻止损', desc: '从高点回落超 8% 果断降仓止损'),
  LegoSlotOption(id: 'sl_5', label: '跌超 5% 快速止损', desc: '苗头不对立刻认赔，绝不深套'),
  LegoSlotOption(id: 'atr_trail', label: '赚了往上移保护线', desc: '股价创新高后自动上移止损线，锁住利润'),
  LegoSlotOption(id: 'ma20_exit', label: '跌破 20 日线就撤', desc: '短线走势走坏无条件减仓防守'),
];

/// 5 张鲜明策略流派原型卡（100% 适配中国 A 股与 ETF 中性研究口径）。
const builtInArchetypes = <StrategyArchetypeSpec>[
  StrategyArchetypeSpec(
    code: '#P-015',
    icon: '⚡',
    name: '追涨强趋势',
    tagline: '走强跟进 · 走弱就撤',
    strategyKind: 'cross_asset_momentum',
    regimeFilter: 'ma60_bull',
    entrySignal: 'mom_20',
    sizingMode: 'inv_vol',
    exitRule: 'sl_8',
    dataTags: ['basic'],
  ),
  StrategyArchetypeSpec(
    code: '#P-016',
    icon: '🐢',
    name: '回调低吸派',
    tagline: '跌回均线买 · 少亏稳拿',
    strategyKind: 'mean_reversion',
    regimeFilter: 'low_vol_zone',
    entrySignal: 'oversold_dip',
    sizingMode: 'half_kelly',
    exitRule: 'sl_5',
    dataTags: ['basic'],
  ),
  StrategyArchetypeSpec(
    code: '#P-018',
    icon: '🛡',
    name: '稳健高分红',
    tagline: '趋势向上拿 · 跌破就减仓',
    strategyKind: 'dividend_defense',
    regimeFilter: 'defensive_switch',
    entrySignal: 'dividend_guard',
    sizingMode: 'fixed_80',
    exitRule: 'ma20_exit',
    dataTags: ['basic'],
  ),
  StrategyArchetypeSpec(
    code: '#P-017',
    icon: '🔍',
    name: '避雷挑好公司',
    tagline: '看真实财报 · 避开绩差股',
    strategyKind: 'dividend_defense',
    regimeFilter: 'ma60_bull',
    entrySignal: 'fin_pit_shield',
    sizingMode: 'inv_vol',
    exitRule: 'atr_trail',
    dataTags: ['basic', 'financial'],
    paidModuleHint: '财报基本面',
  ),
  StrategyArchetypeSpec(
    code: '#P-019',
    icon: '🌊',
    name: '跟着大资金买',
    tagline: '资金进场买 · 流出就躲',
    strategyKind: 'cross_asset_momentum',
    regimeFilter: 'all_weather',
    entrySignal: 'cap_flow_confirm',
    sizingMode: 'step_scale',
    exitRule: 'sl_8',
    dataTags: ['basic', 'capital'],
    paidModuleHint: '主力资金与两融',
  ),
];

LegoSlotOption _findOpt(List<LegoSlotOption> list, String id) =>
    list.firstWhere((e) => e.id == id, orElse: () => list.first);

String _fmtNum(dynamic v, {num fallback = 0, int fractionDigits = 0}) {
  final n = v is num ? v : num.tryParse('$v');
  final val = n ?? fallback;
  if (fractionDigits <= 0 || val == val.roundToDouble()) {
    return val.round().toString();
  }
  return val.toStringAsFixed(fractionDigits);
}

/// 将包含 `{{交易宪法}}`、`{{风控红线}}`、`{{市场规则}}` 及 `{{SparkData:...}}` 的 Prompt DNA 模板
/// 动态编译替换为当前用户真实个人交易宪法与生效市场规则数值（零残留未替换花括号占位符）。
String compilePromptWithConstitution(
  String rawTemplate, {
  Map<String, dynamic>? constitution,
  Map<String, dynamic>? marketProfile,
}) {
  final c = constitution ?? const <String, dynamic>{};
  final mp = marketProfile ?? const <String, dynamic>{};

  final mpName = '${mp['name'] ?? '中国 A 股标准规则'}'.trim();
  final tPlusOne = mp['t_plus_one'] != false;
  final lotSize = (mp['lot_size'] as num?)?.toInt() ?? 100;
  final limitPct = _fmtNum(mp['main_limit_pct'], fallback: 10, fractionDigits: 1);
  final marketRulesText =
      '$mpName（${tPlusOne ? 'T+1 交割' : 'T+0 交割'} · $lotSize股整手 · 主板±$limitPct%/双创±20%/北交所±30%/ST±5%涨跌停 · 场内ETF免印花税）';

  final capStr = _fmtNum(c['capital_yuan'], fallback: 1000000);
  final maxDdStr = _fmtNum((c['max_drawdown_limit_pct'] as num?)?.abs(), fallback: 12, fractionDigits: 1);
  final singleStopStr = _fmtNum((c['single_trade_stop_pct'] as num?)?.abs(), fallback: 6, fractionDigits: 1);
  final singleCapStr = _fmtNum(c['single_position_cap_pct'], fallback: 25, fractionDigits: 1);
  final maxHoldings = (c['max_holdings'] as num?)?.toInt() ?? 5;

  final riskRedlineText =
      '参考本金 ¥$capStr · 账户最大回撤 ≤ $maxDdStr% · 单笔止损 ≤ $singleStopStr% · 单票仓位 ≤ $singleCapStr% · 最多持仓 $maxHoldings 只';

  final forbids = <String>[];
  if (c['ban_st'] != false && c['forbid_st'] != false) forbids.add('禁买ST/*ST');
  if (c['ban_bse'] == true || c['forbid_bse'] == true || c['forbid_beijing'] == true) forbids.add('禁买北交所');
  if (c['ban_star'] == true) forbids.add('禁买科创板(688)');
  if (c['ban_chinext'] == true) forbids.add('禁买创业板(300)');
  if (((c['ban_new_ipo_days'] as num?)?.toInt() ?? 60) > 0 && c['forbid_sub_new_60d'] != false) {
    final days = (c['ban_new_ipo_days'] as num?)?.toInt() ?? 60;
    forbids.add('禁买上市不满$days日次新股');
  }
  if (c['ban_penny_stock'] == true) forbids.add('禁买2元以下低价股');
  if (c['ban_low_liquidity'] == true) forbids.add('禁买日均成交低于5000万冷门股');
  if (c['ban_limit_chase'] == true) forbids.add('涨停不追买/跌停不买');

  final rawBlacklist = c['blacklist'];
  if (rawBlacklist is List && rawBlacklist.isNotEmpty) {
    final blSyms = rawBlacklist
        .whereType<Map>()
        .map((e) => '${e['symbol'] ?? ''}'.trim())
        .where((s) => s.isNotEmpty)
        .take(6)
        .toList();
    if (blSyms.isNotEmpty) {
      forbids.add('禁买黑名单[${blSyms.join(',')}]');
    }
  }

  final rawRules = c['rules'] ?? c['constitution_rules'];
  final activeRules = <String>[];
  if (rawRules is List) {
    for (final item in rawRules) {
      if (item is Map && item['enabled'] != false) {
        final txt = '${item['text'] ?? item['rule_text'] ?? item['content'] ?? ''}'.trim();
        if (txt.isNotEmpty) activeRules.add(txt);
      }
    }
  }

  final horizon = '${c['holding_horizon'] ?? c['horizon'] ?? ''}'.trim();
  final rawStyles = c['style_tags'];
  final styles = rawStyles is List
      ? rawStyles.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
      : const <String>[];

  final parts = <String>[riskRedlineText];
  if (horizon.isNotEmpty) parts.add('周期:$horizon');
  if (styles.isNotEmpty) parts.add('主场:${styles.join('/')}');
  if (forbids.isNotEmpty) parts.add('能力圈:${forbids.join('、')}');
  if (activeRules.isNotEmpty) {
    parts.add('实战铁律:${activeRules.take(3).join('；')}');
  }
  final constitutionText = parts.join(' ｜ ');

  var out = rawTemplate
      .replaceAll('{{市场规则}}', marketRulesText)
      .replaceAll('{{风控红线}}', riskRedlineText)
      .replaceAll('{{交易宪法}}', constitutionText);

  out = out.replaceAllMapped(
    RegExp(r'\{\{SparkData:([^}]+)\}\}'),
    (m) => 'SparkData(${m.group(1)?.trim() ?? '基础行情'})',
  );
  return out;
}

/// 将 4 槽乐高积木实时编译为结构化 Prompt DNA 与 100% 通过 AST/无未来函数检测的可运行 Python 源码。
CompiledLegoResult compileLegoStrategy({
  required String archetypeName,
  required String regimeFilter,
  required String entrySignal,
  required String sizingMode,
  required String exitRule,
  required List<String> enabledModuleNames,
  required Set<String> enabledModuleCodes,
  Map<String, dynamic>? constitution,
  Map<String, dynamic>? marketProfile,
  bool resolveVariables = false,
}) {
  final rOpt = _findOpt(legoRegimeOptions, regimeFilter);
  final rawEntry = _findOpt(legoEntryOptions, entrySignal);
  final entryUnlocked =
      rawEntry.requiredModule == null || enabledModuleCodes.contains(rawEntry.requiredModule);
  final eOpt = entryUnlocked
      ? rawEntry
      : _findOpt(legoEntryOptions, rawEntry.fallbackId ?? 'dividend_guard');
  final sOpt = _findOpt(legoSizingOptions, sizingMode);
  final xOpt = _findOpt(legoExitOptions, exitRule);

  final modsText = enabledModuleNames.isEmpty ? '基础行情' : enabledModuleNames.join(', ');
  final fallbackNote = entryUnlocked ? '' : '（未开通付费模块时已自动回退免费基础行情骨架）';

  final rawPromptDna =
      '角色：遵循{{市场规则}}的确定性量化策略工程师（流派：$archetypeName）。'
      '目标：基于数据枢纽已启用模块 {{SparkData:$modsText}}，组合四段式策略积木：'
      '【天气滤网】${rOpt.label} ＋ 【入场信号】${eOpt.label}$fallbackNote ＋ 【仓位定权】${sOpt.label} ＋ 【退出铁律】${xOpt.label}；'
      '严格保证因果无未来函数、自由参数 ≤ 3，并服从 {{交易宪法}} 与 {{风控红线}}。';
  final promptDna = (resolveVariables || constitution != null || marketProfile != null)
      ? compilePromptWithConstitution(
          rawPromptDna,
          constitution: constitution,
          marketProfile: marketProfile,
        )
      : rawPromptDna;

  final strategyKind = switch (eOpt.id) {
    'oversold_dip' || 'val_pe_quantile' => 'mean_reversion',
    'dividend_guard' || 'fin_pit_shield' => 'dividend_defense',
    _ => 'cross_asset_momentum',
  };

  final defaultLb = switch (eOpt.id) {
    'oversold_dip' => 15,
    'ma_cross' => 15,
    'dividend_guard' || 'fin_pit_shield' => 20,
    _ => 20,
  };
  final defaultSl = switch (xOpt.id) {
    'sl_5' => 0.05,
    'atr_trail' => 0.07,
    'ma20_exit' => 0.06,
    _ => 0.08,
  };

  final regimeCode = switch (rOpt.id) {
    'ma60_bull' => '''        m60 = mean(bars[j]["close"] for j in range(max(0, i - 59), i + 1))
        regime_scale = 1.0 if px >= m60 else 0.30''',
    'low_vol_zone' => '''        regime_scale = 1.0 if ann_vol < 0.28 else 0.50''',
    'defensive_switch' => '''        m40 = mean(bars[j]["close"] for j in range(max(0, i - 39), i + 1))
        regime_scale = 1.0 if px >= m40 else 0.32''',
    _ => '''        regime_scale = 1.0''',
  };

  final entryCode = switch (eOpt.id) {
    'ma_cross' => '''        m_fast = mean(bars[j]["close"] for j in range(max(0, i - 9), i + 1))
        m_slow = mean(bars[j]["close"] for j in range(max(0, i - lookback - 9), i + 1))
        raw_strength = 1.0 if m_fast >= m_slow else 0.25''',
    'cap_flow_confirm' => '''        m_fast = mean(bars[j]["close"] for j in range(max(0, i - 9), i + 1))
        m_slow = mean(bars[j]["close"] for j in range(max(0, i - lookback - 9), i + 1))
        v_avg = mean(float(bars[j].get("volume", 1.0)) for j in range(max(0, i - 19), i + 1))
        v_now = float(bars[i].get("volume", v_avg))
        net_in = bars[i].get("net_inflow")
        flow_ok = (net_in is not None and float(net_in) > 0.0) or (v_avg > 0 and v_now >= v_avg * 1.12)
        flow_out = net_in is not None and float(net_in) < 0.0 and px < bars[i - 1]["close"]
        if flow_out:
            raw_strength = 0.10
        elif m_fast >= m_slow and flow_ok:
            raw_strength = 1.0
        elif m_fast >= m_slow:
            raw_strength = 0.60
        else:
            raw_strength = 0.20''',
    'oversold_dip' => '''        m_short = mean(bars[j]["close"] for j in range(max(0, i - 9), i + 1))
        m_mid = mean(bars[j]["close"] for j in range(max(0, i - lookback * 2 + 1), i + 1))
        if px >= m_mid and px <= m_short * 1.005:
            raw_strength = 1.0
        elif px >= m_mid:
            raw_strength = 0.65
        else:
            raw_strength = 0.20''',
    'val_pe_quantile' => '''        m_mid = mean(bars[j]["close"] for j in range(max(0, i - lookback * 2 + 1), i + 1))
        pe_now = bars[i].get("pe_ttm")
        pb_now = bars[i].get("pb")
        if pe_now is not None and float(pe_now) > 0:
            pe_v = float(pe_now)
            pe_hist = [float(bars[j]["pe_ttm"]) for j in range(max(0, i - 59), i + 1) if bars[j].get("pe_ttm") is not None and float(bars[j]["pe_ttm"]) > 0]
            lo_pe, hi_pe = (min(pe_hist), max(pe_hist)) if len(pe_hist) >= 10 else (10.0, 45.0)
            pe_pct = (pe_v - lo_pe) / (hi_pe - lo_pe) if hi_pe > lo_pe else 0.5
            if pe_v > 55.0 or pe_pct > 0.85:
                raw_strength = 0.25
            elif (pe_pct <= 0.35 or (pb_now is not None and float(pb_now) < 1.3)) and px >= m_mid * 0.98:
                raw_strength = 1.0
            else:
                raw_strength = 0.60 if px >= m_mid else 0.30
        else:
            win_v = [bars[j]["close"] for j in range(max(0, i - 59), i + 1)]
            lo_v, hi_v = min(win_v), max(win_v)
            v_pos = (px - lo_v) / (hi_v - lo_v) if hi_v > lo_v else 0.5
            raw_strength = 1.0 if (v_pos <= 0.35 and px >= m_mid * 0.98) else (0.25 if v_pos >= 0.85 else 0.58)''',
    'dividend_guard' => '''        m_guard = mean(bars[j]["close"] for j in range(max(0, i - lookback * 2 + 1), i + 1))
        raw_strength = 0.95 if px >= m_guard else 0.30''',
    'fin_pit_shield' => '''        m_guard = mean(bars[j]["close"] for j in range(max(0, i - lookback * 2 + 1), i + 1))
        roe_pit = bars[i].get("roe_pit")
        rev_yoy = bars[i].get("rev_yoy_pit")
        if roe_pit is not None or rev_yoy is not None:
            roe_v = float(roe_pit) if roe_pit is not None else 10.0
            rev_v = float(rev_yoy) if rev_yoy is not None else 5.0
            if roe_v < 5.0 or rev_v < -12.0:
                raw_strength = 0.15
            elif roe_v >= 15.0 and rev_v >= 5.0 and px >= m_guard:
                raw_strength = 1.0
            elif roe_v >= 8.0 and px >= m_guard:
                raw_strength = 0.78
            else:
                raw_strength = 0.32
        else:
            raw_strength = 0.92 if (px >= m_guard and ann_vol < 0.30) else 0.28''',
    'res_consensus_up' => '''        base_px = bars[i - lookback]["close"]
        mom = (px / base_px - 1.0) if base_px > 0 else 0.0
        eps_rev = bars[i].get("consensus_eps_rev")
        roe_pit = bars[i].get("roe_pit")
        if eps_rev is not None and float(eps_rev) < -0.05:
            raw_strength = 0.12
        elif (eps_rev is not None and float(eps_rev) > 0.03) and mom > 0.0:
            raw_strength = 1.0
        elif roe_pit is not None and float(roe_pit) >= 12.0 and mom > 0.005:
            raw_strength = 0.88
        else:
            raw_strength = 0.90 if mom > 0.01 else (0.45 if mom > -0.02 else 0.12)''',
    _ => '''        base_px = bars[i - lookback]["close"]
        mom = (px / base_px - 1.0) if base_px > 0 else 0.0
        raw_strength = 1.0 if mom > 0.008 else (0.45 if mom > -0.02 else 0.10)''',
  };

  final sizingCode = switch (sOpt.id) {
    'fixed_80' => '''        sized = 0.80 * raw_strength''',
    'half_kelly' => '''        sized = min(0.55, 0.55 * raw_strength)''',
    'step_scale' => '''        sized = 0.85 if raw_strength >= 0.9 else (0.45 if raw_strength >= 0.4 else 0.15)''',
    _ => '''        vol_cap = min(0.92, max(0.35, 0.18 / max(ann_vol, 0.09)))
        sized = vol_cap * raw_strength''',
  };

  final exitCode = switch (xOpt.id) {
    'ma20_exit' => '''        m20 = mean(bars[j]["close"] for j in range(max(0, i - 19), i + 1))
        if px < m20 * (1.0 - stop_loss * 0.45):
            w = 0.15''',
    'atr_trail' => '''        trail_band = max(stop_loss, ann_vol * 0.45)
        if peak_px > 0 and (px / peak_px - 1.0) < -trail_band:
            w = 0.10
            peak_px = px''',
    _ => '''        if peak_px > 0 and (px / peak_px - 1.0) < -stop_loss * 1.35:
            w = 0.10
            peak_px = px''',
  };

  final pythonCode = '''# SparkData Studio 乐高积木编译源码（流派：$archetypeName · 严守 AST 隔离与无未来函数）
# 积木组合：${rOpt.label} + ${eOpt.label} + ${sOpt.label} + ${xOpt.label}
import math
from statistics import mean, stdev

def generate_signals(bars, params):
    """基于 SparkData($modsText) 的因果确定性策略（纯技术演示，非投资建议）"""
    lookback = int(params.get("lookback", $defaultLb))
    stop_loss = float(params.get("stop_loss", $defaultSl))
    warmup = max(20, lookback)
    signals = []
    peak_px = 0.0
    for i in range(len(bars)):
        px = bars[i]["close"]
        if px > peak_px:
            peak_px = px
        if i < warmup:
            signals.append(0.35)
            continue
        rets = [
            bars[k]["close"] / bars[k - 1]["close"] - 1.0
            for k in range(max(1, i - 19), i + 1)
            if bars[k - 1]["close"] > 0
        ]
        ann_vol = stdev(rets) * math.sqrt(252.0) if len(rets) > 2 else 0.16
$regimeCode
$entryCode
$sizingCode
        w = max(0.0, min(0.95, round(sized * regime_scale, 3)))
$exitCode
        signals.append(w)
    return signals
''';

  return CompiledLegoResult(
    promptDna: promptDna,
    pythonCode: pythonCode,
    strategyKind: strategyKind,
    defaultLookback: defaultLb,
    defaultStopLoss: defaultSl,
  );
}
