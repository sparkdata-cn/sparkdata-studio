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
  static const Color sssBgTop = Color(0xFF1E1A11);
  static const Color sssBgMid = Color(0xFF121217);
  static const Color sssBgBot = Color(0xFF16131D);
  static const Color sBgTop = Color(0xFF10243C);
  static const Color sBgBot = Color(0xFF0E182B);
  static const Color aBg = Color(0xFF162440);
  static const Color archBg = Color(0xFF0D1628);
  static const Color artFrameDark = Color(0xA8070D19);
  static const Color sssTitle = Color(0xFFFEFCE8);
  static const Color sssGold = Color(0xFFFDE047);
  static const Color textPrimary = Color(0xFFF1F5FF);
  static const Color textSecondary = Color(0xFFA5B8D6);
  static const Color textMuted = Color(0xFF7087AC);
  static const Color emeraldBright = Color(0xFF34D399);
  static const Color amberBright = Color(0xFFFBBF24);
}

ThemeData buildStudioTheme(bool isDark) {
  final p = StudioPalette.of(isDark);
  return ThemeData(
    useMaterial3: true,
    brightness: isDark ? Brightness.dark : Brightness.light,
    fontFamily: 'NotoSansSC',
    fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei', 'Noto Sans CJK SC', 'sans-serif'],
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
      bodyMedium: TextStyle(color: p.textPrimary, fontSize: 13, height: 1.48),
      bodySmall: TextStyle(color: p.textSecondary, fontSize: 11.8, height: 1.45),
    ),
  );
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
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: border != null ? Border.all(color: border!, width: 0.9) : null,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'NotoSansSC',
          fontSize: 10.6,
          fontWeight: FontWeight.w500,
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
    this.padding = const EdgeInsets.all(15),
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
      case 'coral':
        bg = p.coralSoft;
        fg = p.coral;
        border = p.coralLine;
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
              fontSize: 12,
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
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        '声明：SparkData Studio 为个人本地量化投研与策略验证工具，绝不托管券商密码；界面展示的历史模拟数据与研究备忘录仅作技术参考，不构成任何投资建议。',
        style: TextStyle(fontSize: 11, color: p.textMuted),
      ),
    );
  }
}
