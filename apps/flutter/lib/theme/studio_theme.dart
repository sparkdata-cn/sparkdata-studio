import 'package:flutter/material.dart';

/// SparkData Studio V2 统一双主题色板：
/// - 深色主题：深空暗夜深蓝（Deep Space Midnight Navy）
/// - 浅色主题：SparkData 官方品牌配色（暖纸 #FAF8F3 × 金融信任蓝 #2456A6 × 旗舰香槟金 #8E6227）
class StudioPalette {
  final bool isDark;
  final Color canvas;
  final Color sidebar;
  final Color surface;
  final Color elevated;
  final Color hover;
  final Color input;
  final Color borderSubtle;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color ctaBg;
  final Color ctaText;
  final Color brandAccent;
  final Color brandAccentSoft;
  final Color brandAccentLine;
  final Color emerald;
  final Color emeraldSoft;
  final Color emeraldLine;
  final Color cyan;
  final Color cyanSoft;
  final Color cyanLine;
  final Color amber;
  final Color amberSoft;
  final Color amberLine;
  final Color coral;
  final Color coralSoft;
  final Color coralLine;
  final Color violet;
  final Color violetSoft;
  final Color violetLine;
  final Color gold;
  final Color goldSoft;
  final Color goldLine;
  final Color codeBg;
  final Color codeHeader;

  const StudioPalette({
    required this.isDark,
    required this.canvas,
    required this.sidebar,
    required this.surface,
    required this.elevated,
    required this.hover,
    required this.input,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.ctaBg,
    required this.ctaText,
    required this.brandAccent,
    required this.brandAccentSoft,
    required this.brandAccentLine,
    required this.emerald,
    required this.emeraldSoft,
    required this.emeraldLine,
    required this.cyan,
    required this.cyanSoft,
    required this.cyanLine,
    required this.amber,
    required this.amberSoft,
    required this.amberLine,
    required this.coral,
    required this.coralSoft,
    required this.coralLine,
    required this.violet,
    required this.violetSoft,
    required this.violetLine,
    required this.gold,
    required this.goldSoft,
    required this.goldLine,
    required this.codeBg,
    required this.codeHeader,
  });

  static const StudioPalette dark = StudioPalette(
    isDark: true,
    canvas: Color(0xFF070D19),
    sidebar: Color(0xFF0A1222),
    surface: Color(0xFF0F1A2F),
    elevated: Color(0xFF162440),
    hover: Color(0xFF1E3156),
    input: Color(0xFF0A1221),
    borderSubtle: Color(0x218AB4F8),
    borderStrong: Color(0x428AB4F8),
    textPrimary: Color(0xFFF1F5FF),
    textSecondary: Color(0xFFA5B8D6),
    textMuted: Color(0xFF7087AC),
    ctaBg: Color(0xFF2563EB),
    ctaText: Color(0xFFF8FAFC),
    brandAccent: Color(0xFF60A5FA),
    brandAccentSoft: Color(0x2960A5FA),
    brandAccentLine: Color(0x7060A5FA),
    emerald: Color(0xFF10B981),
    emeraldSoft: Color(0x2410B981),
    emeraldLine: Color(0x5C10B981),
    cyan: Color(0xFF38BDF8),
    cyanSoft: Color(0x2438BDF8),
    cyanLine: Color(0x6138BDF8),
    amber: Color(0xFFF59E0B),
    amberSoft: Color(0x24F59E0B),
    amberLine: Color(0x5CF59E0B),
    coral: Color(0xFFF43F5E),
    coralSoft: Color(0x24F43F5E),
    coralLine: Color(0x61F43F5E),
    violet: Color(0xFF8B5CF6),
    violetSoft: Color(0x248B5CF6),
    violetLine: Color(0x618B5CF6),
    gold: Color(0xFFEAB308),
    goldSoft: Color(0x29EAB308),
    goldLine: Color(0x7AEAB308),
    codeBg: Color(0xFF080F1E),
    codeHeader: Color(0xFF0F1A2F),
  );

  static const StudioPalette light = StudioPalette(
    isDark: false,
    canvas: Color(0xFFFAF8F3),
    sidebar: Color(0xFFF3EFE6),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFF7F5EE),
    hover: Color(0xFFEFF5FC),
    input: Color(0xFFFFFFFF),
    borderSubtle: Color(0xFFE6E0D4),
    borderStrong: Color(0xFFD5CDBE),
    textPrimary: Color(0xFF16181D),
    textSecondary: Color(0xFF545249),
    textMuted: Color(0xFF7A776C),
    ctaBg: Color(0xFF2456A6),
    ctaText: Color(0xFFFFFFFF),
    brandAccent: Color(0xFF2456A6),
    brandAccentSoft: Color(0xFFEFF5FC),
    brandAccentLine: Color(0xFFBDD1EE),
    emerald: Color(0xFF187648),
    emeraldSoft: Color(0xFFEDF7F1),
    emeraldLine: Color(0xFFA9D8BE),
    cyan: Color(0xFF2456A6),
    cyanSoft: Color(0xFFEFF5FC),
    cyanLine: Color(0xFFBDD1EE),
    amber: Color(0xFFA67428),
    amberSoft: Color(0xFFFBF5EA),
    amberLine: Color(0xFFE5D1AC),
    coral: Color(0xFFB3372C),
    coralSoft: Color(0xFFFDF2F2),
    coralLine: Color(0xFFF0B6B1),
    violet: Color(0xFF4F46E5),
    violetSoft: Color(0xFFEEF2FF),
    violetLine: Color(0xFFC7D2FE),
    gold: Color(0xFF8E6227),
    goldSoft: Color(0xFFFBF5EA),
    goldLine: Color(0xFFD4B275),
    codeBg: Color(0xFF17202D),
    codeHeader: Color(0xFF1E2939),
  );

  static StudioPalette of(bool isDark) => isDark ? dark : light;

  /// 全局涨跌色（与系统健康绿灯严格解耦）。
  Color pnlUp(bool intl) {
    if (isDark) return intl ? const Color(0xFF34D399) : const Color(0xFFFB7185);
    return intl ? const Color(0xFF187648) : const Color(0xFFB3372C);
  }

  Color pnlDown(bool intl) {
    if (isDark) return intl ? const Color(0xFFFB7185) : const Color(0xFF34D399);
    return intl ? const Color(0xFFB3372C) : const Color(0xFF187648);
  }
}

/// 策略卡典藏深色常驻配色（浅色主题下严格与深色主题保持一致！）。
class StrategyCardTheme {
  // 👑 王冠 SSS（紫金双辉神话卡底）
  static const Color crownBgTop = Color(0xFF211330);
  static const Color crownBgMid = Color(0xFF131120);
  static const Color crownBgBot = Color(0xFF0E1324);

  // ✦ SSS 传说（黑金全息流光卡底）
  static const Color sssBgTop = Color(0xFF1E1A11);
  static const Color sssBgMid = Color(0xFF121217);
  static const Color sssBgBot = Color(0xFF16131D);

  // ◆ SS 史诗（幻紫星云电镀卡底）
  static const Color ssBgTop = Color(0xFF1B1333);
  static const Color ssBgMid = Color(0xFF121428);
  static const Color ssBgBot = Color(0xFF0D182C);

  // ◈ S 稀有（翡翠晶钻深绿卡底）
  static const Color sBgTop = Color(0xFF0E2625);
  static const Color sBgBot = Color(0xFF0C1829);

  // A 精良（钴蓝冰晶金属卡底）
  static const Color aBgTop = Color(0xFF132542);
  static const Color aBgBot = Color(0xFF0E1A30);
  static const Color aBg = Color(0xFF162440);

  // B 原坯（冷钢磨砂灰暗蓝卡底）
  static const Color bBgTop = Color(0xFF161E2B);
  static const Color bBgBot = Color(0xFF0F1520);
  static const Color bBg = Color(0xFF131A26);

  static const Color archBg = Color(0xFF0D1628);
  static const Color artFrameDark = Color(0xA8070D19);
  static const Color sssTitle = Color(0xFFFEFCE8);
  static const Color sssGold = Color(0xFFFDE047);
  static const Color ssTitle = Color(0xFFF3E8FF);
  static const Color ssViolet = Color(0xFFD8B4FE);
  static const Color aIceBlue = Color(0xFF93C5FD);
  static const Color bSteel = Color(0xFF94A3B8);
  static const Color textPrimary = Color(0xFFF1F5FF);
  static const Color textSecondary = Color(0xFFA5B8D6);
  static const Color textMuted = Color(0xFF7087AC);
  static const Color emeraldBright = Color(0xFF34D399);
  static const Color amberBright = Color(0xFFFBBF24);
}

/// 全站统一 6 阶稀有度规范（`B / A / S / SS / SSS / 👑 王冠 SSS`），供全站 9 页面同源调用。
class StrategyTierSpec {
  static String normalize(dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    if (isArchived) return 'ARCH';
    final t = '${rawTier ?? 'B'}'.trim().toUpperCase();
    if (t == 'ARCH' || t == 'ARCHIVED') return 'ARCH';
    if (t == 'SSS' && isCrown) return 'CROWN';
    if (t == 'CROWN') return 'CROWN';
    if (t == 'SSS' || t == 'SS' || t == 'S' || t == 'A' || t == 'B') return t;
    return 'B';
  }

  static String fullLabel(dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    return switch (normalize(rawTier, isCrown: isCrown, isArchived: isArchived)) {
      'CROWN' => '👑 王冠 SSS（30天实证）',
      'SSS' => '✦ SSS 硬核全优',
      'SS' => '◆ SS 稳健抗跌',
      'S' => '◈ S 盲考过关',
      'A' => 'A 长线初检',
      'B' => 'B 初步试跑',
      _ => '已归档',
    };
  }

  static String shortLabel(dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    return switch (normalize(rawTier, isCrown: isCrown, isArchived: isArchived)) {
      'CROWN' => '👑 王冠 SSS',
      'SSS' => '✦ SSS',
      'SS' => '◆ SS',
      'S' => '◈ S',
      'A' => 'A 初检',
      'B' => 'B 试跑',
      _ => '已归档',
    };
  }

  static String miniTagTone(dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    return switch (normalize(rawTier, isCrown: isCrown, isArchived: isArchived)) {
      'CROWN' || 'SSS' => 'gold',
      'SS' => 'violet',
      'S' => 'green',
      'A' => 'cyan',
      _ => 'muted',
    };
  }

  static Color accentColor(StudioPalette p, dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    return switch (normalize(rawTier, isCrown: isCrown, isArchived: isArchived)) {
      'CROWN' => p.isDark ? const Color(0xFFE879F9) : p.violet,
      'SSS' => p.gold,
      'SS' => p.violet,
      'S' => p.emerald,
      'A' => p.cyan,
      _ => p.textMuted,
    };
  }

  static Color cardSparkColor(dynamic rawTier, {bool isCrown = false, bool isArchived = false}) {
    return switch (normalize(rawTier, isCrown: isCrown, isArchived: isArchived)) {
      'CROWN' => const Color(0xFFE879F9),
      'SSS' => const Color(0xFFFACC15),
      'SS' => const Color(0xFFC084FC),
      'S' => const Color(0xFF34D399),
      'A' => const Color(0xFF60A5FA),
      'B' => const Color(0xFF94A3B8),
      _ => const Color(0xFF64748B),
    };
  }

  static String unlockTooltip(String slotKey, {bool isCrown = false}) {
    final key = isCrown ? 'CROWN' : slotKey.toUpperCase();
    return switch (key) {
      'B' => 'B 初步试跑：通过代码安全检查且无“马后炮”作弊，但测试行情天数还短，或刚导入还没真测过（专业口径：AST 沙箱 + 无未来函数）',
      'A' => 'A 长线初检：6 道防坑检查过了至少 4 道，平均年赚 ≥ 5%、赚得稳(夏普) ≥ 0.70、最惨跌 ≤ 16%',
      'S' => '◈ S 盲考过关：6 道防坑检查全部通过（新行情盲考稳健分 ≥ 1.10、年赚 ≥ 8%、最惨跌 ≤ 12%、防凑巧蒙对 DSR ≥ 0.55、至少买卖 4 次）',
      'SS' => '◆ SS 稳健抗跌：真实历史行情 ≥ 180 天、买卖 ≥ 6 次、规则参数 ≤ 6 个、年赚 ≥ 14%、最惨跌 ≤ 9.5%、盲考夏普 ≥ 1.50、DSR ≥ 0.72',
      'SSS' => '✦ SSS 硬核全优：真实历史行情 ≥ 240 天、买卖 ≥ 10 次、参数 ≤ 5 个、年赚 ≥ 20%、最惨跌 ≤ 7.5%、盲考夏普 ≥ 1.95、DSR ≥ 0.85 且熊市抗跌',
      'CROWN' => '👑 王冠 SSS：SSS 策略放进模拟盘收盘连跟 30 个交易日、期间最惨跌守住 -12% 后自动加冕（S/SS 满 30 天获 🏅 30天模拟实证）',
      _ => '',
    };
  }

  /// 为缺少后端 `tier_report` 的既有卡片动态构建客观晋升雷达诊断数据。
  static Map<String, dynamic> resolveTierReport(Map<String, dynamic> card) {
    final existing = card['tier_report'];
    if (existing is Map<String, dynamic> && existing['tier'] != null) {
      return existing;
    }
    final isCrown = card['tier'] == 'SSS' && card['crown_verified'] == true;
    final norm = normalize(card['tier'], isCrown: isCrown, isArchived: card['status'] == 'ARCHIVED');
    final cagr = (card['cagr'] as num? ?? card['cagr_pct'] as num? ?? 0.0).toDouble();
    final sharpe = (card['oos_sharpe'] as num? ?? 0.0).toDouble();
    final ddAbs = (card['max_dd'] as num? ?? card['max_drawdown_pct'] as num? ?? 0.0).toDouble().abs();
    final corr = (card['corr'] as num? ?? card['corr_estimate'] as num? ?? 0.35).toDouble();
    final params = (card['params'] as num? ?? card['params_count'] as num? ?? card['param_count'] as num? ?? 3).toInt();
    final incDays = (card['incubation_days'] as num? ?? 0).toInt();

    final missing = <String>[];
    String nextTier = '';
    int score = 45;

    if (norm == 'B') {
      nextTier = 'A';
      score = 35;
      if (sharpe < 0.70) missing.add('盲考抗震分 ${sharpe.toStringAsFixed(2)} / 0.70（差 +${(0.70 - sharpe).toStringAsFixed(2)}）');
      if (cagr < 5.0) missing.add('平均年赚 ${cagr.toStringAsFixed(1)}% / 5.0%（差 +${(5.0 - cagr).toStringAsFixed(1)}%）');
      if (ddAbs > 16.0 || ddAbs == 0.0) {
        if (ddAbs > 16.0) missing.add('史上最惨跌 -${ddAbs.toStringAsFixed(1)}% / -16.0%（需少跌 ${(ddAbs - 16.0).toStringAsFixed(1)}%）');
      }
      if (missing.isEmpty) missing.add('请用本机真实行情跑完一次完整验真，即可升级 A / S 级');
    } else if (norm == 'A') {
      nextTier = 'S';
      score = 56;
      if (sharpe < 1.10) missing.add('盲考抗震分 ${sharpe.toStringAsFixed(2)} / 1.10（差 +${(1.10 - sharpe).toStringAsFixed(2)}）');
      if (cagr < 8.0) missing.add('平均年赚 ${cagr.toStringAsFixed(1)}% / 8.0%（差 +${(8.0 - cagr).toStringAsFixed(1)}%）');
      if (ddAbs > 12.0) missing.add('史上最惨跌 -${ddAbs.toStringAsFixed(1)}% / -12.0%（需少跌 ${(ddAbs - 12.0).toStringAsFixed(1)}%）');
      if (corr > 0.45) missing.add('跟其他策略撞车度 ${corr.toStringAsFixed(2)} / 0.45（需降低 ${(corr - 0.45).toStringAsFixed(2)}）');
      if (missing.isEmpty) missing.add('需 6 道防坑检查全过、防蒙对分 DSR ≥ 0.55 且至少买卖 4 次');
    } else if (norm == 'S') {
      nextTier = 'SS';
      score = 74;
      if (sharpe < 1.50) missing.add('盲考抗震分 ${sharpe.toStringAsFixed(2)} / 1.50（差 +${(1.50 - sharpe).toStringAsFixed(2)}）');
      if (cagr < 14.0) missing.add('平均年赚 ${cagr.toStringAsFixed(1)}% / 14.0%（差 +${(14.0 - cagr).toStringAsFixed(1)}%）');
      if (ddAbs > 9.5) missing.add('史上最惨跌 -${ddAbs.toStringAsFixed(1)}% / -9.5%（需少跌 ${(ddAbs - 9.5).toStringAsFixed(1)}%）');
      if (corr > 0.38) missing.add('策略撞车度 ${corr.toStringAsFixed(2)} / 0.38（需降低 ${(corr - 0.38).toStringAsFixed(2)}）');
      if (params > 6) missing.add('规则参数 $params 个 / ≤6 个（防过度微调，需砍掉 ${params - 6} 个）');
      if (missing.isEmpty) missing.add('需真实行情 ≥180 天、防蒙对 DSR ≥ 0.72 且分阶段盲考最差段 ≥ 0.65');
    } else if (norm == 'SS') {
      nextTier = 'SSS';
      score = 88;
      if (sharpe < 1.95) missing.add('盲考抗震分 ${sharpe.toStringAsFixed(2)} / 1.95（差 +${(1.95 - sharpe).toStringAsFixed(2)}）');
      if (cagr < 20.0) missing.add('平均年赚 ${cagr.toStringAsFixed(1)}% / 20.0%（差 +${(20.0 - cagr).toStringAsFixed(1)}%）');
      if (ddAbs > 7.5) missing.add('史上最惨跌 -${ddAbs.toStringAsFixed(1)}% / -7.5%（需少跌 ${(ddAbs - 7.5).toStringAsFixed(1)}%）');
      if (corr > 0.30) missing.add('策略撞车度 ${corr.toStringAsFixed(2)} / 0.30（需降低 ${(corr - 0.30).toStringAsFixed(2)}）');
      if (params > 5) missing.add('规则参数 $params 个 / ≤5 个（防过度微调，需砍掉 ${params - 5} 个）');
      if (missing.isEmpty) missing.add('需真实行情 ≥240 天、DSR ≥ 0.85、分阶段最差段 ≥ 1.00 且熊市跌 ≤ 7.5%');
    } else if (norm == 'SSS') {
      nextTier = '👑 王冠 SSS';
      score = 96;
      final remDays = (30 - incDays).clamp(0, 30);
      if (remDays > 0) {
        missing.add('放进模拟盘收盘连跟 $incDays / 30 个交易日（还差 $remDays 天，期间最惨跌守住 -12%）');
      }
    } else if (norm == 'CROWN') {
      nextTier = '';
      score = 100;
    }

    final name = '${card['name'] ?? '当前策略'}';
    final hint = nextTier.isNotEmpty && norm != 'SSS' && norm != 'CROWN'
        ? '基于策略「$name」现有核心逻辑定向升级冲刺 $nextTier 级：${missing.take(3).join('；')}，同时严禁引入未来函数并控制参数精简。'
        : '';

    return <String, dynamic>{
      'tier': norm == 'CROWN' ? 'SSS' : norm,
      'next_tier': nextTier,
      'tier_score': score,
      'is_real_data': card['data_source'] != 'synthetic_demo',
      'strict_eligible': true,
      'cap_reason': '',
      'missing_requirements': missing,
      'upgrade_prompt_hint': hint,
    };
  }
}

const List<String> kStudioFontFallback = <String>[
  'NotoSansSC',
  'StudioSymbols',
  'StudioEmoji',
];

ThemeData buildStudioTheme(bool isDark) {
  final p = StudioPalette.of(isDark);
  return ThemeData(
    useMaterial3: true,
    brightness: isDark ? Brightness.dark : Brightness.light,
    fontFamily: 'NotoSansSC',
    fontFamilyFallback: kStudioFontFallback,
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.surface,
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      labelStyle: TextStyle(color: p.textSecondary),
      hintStyle: TextStyle(color: p.textMuted),
    ),
    colorScheme: ColorScheme(
      brightness: isDark ? Brightness.dark : Brightness.light,
      primary: isDark ? const Color(0xFF2563EB) : p.brandAccent,
      onPrimary: Colors.white,
      secondary: p.emerald,
      onSecondary: Colors.white,
      error: p.coral,
      onError: Colors.white,
      surface: p.surface,
      onSurface: p.textPrimary,
    ),
    dividerColor: p.borderSubtle,
    textTheme: TextTheme(
      bodyMedium: TextStyle(color: p.textPrimary, fontSize: 13, height: 1.5),
      bodySmall: TextStyle(color: p.textSecondary, fontSize: 12, height: 1.45),
    ),
  );
}

/// 全站统一清爽字阶与留白常量（正文 ≥ 13px，次级 ≥ 12px，紧凑徽章 ≥ 11.5px）。
class StudioType {
  static const double kpi = 24.0;
  static const double sectionTitle = 15.0;
  static const double cardTitle = 13.5;
  static const double body = 13.0;
  static const double secondary = 12.0;
  static const double tag = 11.5;

  static TextStyle section(StudioPalette p) => TextStyle(
        fontSize: sectionTitle,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
        height: 1.3,
      );

  static TextStyle card(StudioPalette p) => TextStyle(
        fontSize: cardTitle,
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
        height: 1.35,
      );

  static TextStyle bodyStyle(StudioPalette p, {Color? color, FontWeight weight = FontWeight.w400}) => TextStyle(
        fontSize: body,
        fontWeight: weight,
        color: color ?? p.textPrimary,
        height: 1.5,
      );

  static TextStyle muted(StudioPalette p, {Color? color, FontWeight weight = FontWeight.w500}) => TextStyle(
        fontSize: secondary,
        fontWeight: weight,
        color: color ?? p.textMuted,
        height: 1.42,
      );
}

/// L2 按需悬停/轻点提示原语：将原理解释、规则口径与长说明收纳进安静的 ⓘ 图标，保持卡面零噪音。
class StudioInfoTip extends StatefulWidget {
  final StudioPalette p;
  final String message;
  final String? label;
  final double iconSize;

  const StudioInfoTip({
    super.key,
    required this.p,
    required this.message,
    this.label,
    this.iconSize = 15,
  });

  @override
  State<StudioInfoTip> createState() => _StudioInfoTipState();
}

class _StudioInfoTipState extends State<StudioInfoTip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final fg = _hover ? p.brandAccent : p.textMuted;
    return Tooltip(
      message: widget.message,
      preferBelow: true,
      waitDuration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      textStyle: TextStyle(
        fontFamily: 'NotoSansSC',
        fontFamilyFallback: kStudioFontFallback,
        fontSize: 12.2,
        height: 1.5,
        color: p.isDark ? p.textPrimary : Colors.white,
      ),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xF5121E36) : const Color(0xF21D2433),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: p.isDark ? p.borderStrong : Colors.transparent),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.help,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.info_outline_rounded, size: widget.iconSize, color: fg),
              if (widget.label != null && widget.label!.isNotEmpty) ...[
                const SizedBox(width: 3),
                Text(
                  widget.label!,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: fg),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// L1 统一清爽区块顶栏：主标题 + 可选 ⓘ 提示 + 最多 1–2 枚高信息量状态标签 + 右侧主操作。
class StudioSectionHeader extends StatelessWidget {
  final StudioPalette p;
  final String title;
  final String? infoTip;
  final List<Widget> badges;
  final List<Widget> actions;

  const StudioSectionHeader({
    super.key,
    required this.p,
    required this.title,
    this.infoTip,
    this.badges = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: StudioType.section(p)),
            if (infoTip != null && infoTip!.trim().isNotEmpty)
              StudioInfoTip(p: p, message: infoTip!),
            ...badges,
          ],
        ),
        if (actions.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
      ],
    );
  }
}

/// L3 默认折叠明细原语：收纳高阶配置、长清单与诊断细节，支持异步外部状态单向自动展开（`autoExpandWhen`）。
class StudioDisclosure extends StatefulWidget {
  final StudioPalette p;
  final String title;
  final String? summary;
  final bool initiallyExpanded;
  final bool autoExpandWhen;
  final Widget child;
  final EdgeInsetsGeometry contentPadding;

  const StudioDisclosure({
    super.key,
    required this.p,
    required this.title,
    this.summary,
    this.initiallyExpanded = false,
    this.autoExpandWhen = false,
    required this.child,
    this.contentPadding = const EdgeInsets.fromLTRB(12, 4, 12, 12),
  });

  @override
  State<StudioDisclosure> createState() => _StudioDisclosureState();
}

class _StudioDisclosureState extends State<StudioDisclosure> {
  late bool _expanded;
  bool _userToggled = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded || widget.autoExpandWhen;
  }

  @override
  void didUpdateWidget(covariant StudioDisclosure oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.autoExpandWhen && widget.autoExpandWhen && !_userToggled && !_expanded) {
      _expanded = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Container(
      decoration: BoxDecoration(
        color: p.elevated.withValues(alpha: p.isDark ? 0.55 : 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => setState(() {
                _userToggled = true;
                _expanded = !_expanded;
              }),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(
                      _expanded ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_right_rounded,
                      size: 18,
                      color: p.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (widget.summary != null && widget.summary!.trim().isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        widget.summary!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: widget.contentPadding,
              child: widget.child,
            ),
        ],
      ),
    );
  }
}

/// 统一无衬线等宽数字徽标（彻底消除 Windows 等宽中文字体退化为宋体的问题）。
class MiniTag extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;
  final Color? border;

  const MiniTag({
    super.key,
    required this.text,
    required this.bg,
    required this.fg,
    this.border,
  });

  factory MiniTag.tone(StudioPalette p, String text, String tone) {
    switch (tone) {
      case 'green':
        return MiniTag(text: text, bg: p.emeraldSoft, fg: p.emerald, border: p.emeraldLine);
      case 'cyan':
        return MiniTag(text: text, bg: p.cyanSoft, fg: p.cyan, border: p.cyanLine);
      case 'amber':
        return MiniTag(text: text, bg: p.amberSoft, fg: p.amber, border: p.amberLine);
      case 'violet':
        return MiniTag(text: text, bg: p.violetSoft, fg: p.violet, border: p.violetLine);
      case 'gold':
        return MiniTag(text: text, bg: p.goldSoft, fg: p.gold, border: p.goldLine);
      case 'red':
        return MiniTag(text: text, bg: p.coralSoft, fg: p.coral, border: p.coralLine);
      default:
        return MiniTag(
          text: text,
          bg: p.isDark ? const Color(0x14FFFFFF) : const Color(0xFFEFECE3),
          fg: p.textSecondary,
          border: p.borderSubtle,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: border != null ? Border.all(color: border!, width: 0.9) : null,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'NotoSansSC',
          fontFamilyFallback: kStudioFontFallback,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class StudioPanel extends StatelessWidget {
  final StudioPalette p;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  const StudioPanel({
    super.key,
    required this.p,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor ?? p.borderSubtle),
        boxShadow: p.isDark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x0F16181D),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
      ),
      child: child,
    );
  }
}

class StudioDot extends StatelessWidget {
  final Color color;
  final double size;
  final bool glow;

  const StudioDot({super.key, required this.color, this.size = 7.5, this.glow = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: glow ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8)] : null,
      ),
    );
  }
}

class StudioBtn extends StatelessWidget {
  final StudioPalette p;
  final String label;
  final VoidCallback? onTap;
  final String variant; // "default" | "cta" | "emerald" | "violet" | "gold"
  final EdgeInsetsGeometry padding;

  const StudioBtn({
    super.key,
    required this.p,
    required this.label,
    this.onTap,
    this.variant = 'default',
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
  });

  @override
  Widget build(BuildContext context) {
    Color bg = p.elevated;
    Color fg = p.textPrimary;
    Color border = p.borderStrong;
    switch (variant) {
      case 'cta':
        bg = p.ctaBg;
        fg = p.ctaText;
        border = Colors.transparent;
        break;
      case 'emerald':
        bg = p.emeraldSoft;
        fg = p.emerald;
        border = p.emeraldLine;
        break;
      case 'violet':
        bg = p.violetSoft;
        fg = p.violet;
        border = p.violetLine;
        break;
      case 'gold':
        bg = p.goldSoft;
        fg = p.gold;
        border = p.goldLine;
        break;
      case 'amber':
        bg = p.amberSoft;
        fg = p.amber;
        border = p.amberLine;
        break;
      case 'coral':
        bg = p.coralSoft;
        fg = p.coral;
        border = p.coralLine;
        break;
      case 'ghost':
        bg = Colors.transparent;
        fg = p.textSecondary;
        border = p.borderSubtle;
        break;
    }
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: variant == 'cta' ? FontWeight.w700 : FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

/// 全站精简中性技术说明底栏（A 股中性合规口径）。
class ComplianceDisclaimerBar extends StatelessWidget {
  final StudioPalette p;
  const ComplianceDisclaimerBar({super.key, required this.p});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        '声明：SparkData Studio 为个人本地量化投研与策略验证工具，绝不托管券商密码；界面展示的历史模拟数据与研究备忘录仅作技术参考，不构成任何投资建议。',
        style: TextStyle(fontSize: 11.5, color: p.textMuted, height: 1.45),
      ),
    );
  }
}
