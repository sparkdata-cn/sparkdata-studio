import 'dart:convert';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../theme/studio_theme.dart';
import 'studio_charts.dart';
import 'wechat_clipboard_stub.dart' if (dart.library.js_interop) 'wechat_clipboard_web.dart' as wechat_clip;

/// 校验指定策略卡是否具备真实历史回测曲线与过闸证据，允许导出「量化研究配方与证据卡」。
({bool allowed, String reason}) evaluateEvidenceCardExport(JsonMap? card) {
  const denyMsg = '请先完成真实历史数据回测后再导出研究证据卡';
  if (card == null || card.isEmpty) {
    return (allowed: false, reason: denyMsg);
  }
  final ds = '${card['data_source'] ?? card['verified_metrics']?['data_source'] ?? ''}'.trim();
  final tier = '${card['tier'] ?? ''}'.trim().toUpperCase();
  if (ds == 'synthetic_demo' || tier == 'DEMO' || card['can_mint'] == false) {
    return (allowed: false, reason: denyMsg);
  }
  final pts = (card['spark_points'] as List?)
          ?.whereType<num>()
          .map((e) => e.toDouble())
          .where((v) => v.isFinite)
          .toList() ??
      const <double>[];
  if (pts.length < 4) {
    return (allowed: false, reason: denyMsg);
  }
  final gatesLabel = '${card['gates_label'] ?? ''}'.trim();
  final hasGateList = (card['gate_results'] is List && (card['gate_results'] as List).isNotEmpty) ||
      (card['custom_gates'] is List && (card['custom_gates'] as List).isNotEmpty);
  final hasRealGateRecord =
      (gatesLabel.isNotEmpty && !gatesLabel.contains('未回测') && !gatesLabel.contains('待回测')) || hasGateList;
  if (!hasRealGateRecord) {
    return (allowed: false, reason: denyMsg);
  }
  return (allowed: true, reason: '');
}

bool canExportEvidenceCard(JsonMap? card) => evaluateEvidenceCardExport(card).allowed;

/// 5:7「SparkData Studio · 量化研究配方与证据卡」（纯本机离屏渲染，突出真实样本跨度、试验序次、回撤控制与数据配方）。
class CollectibleSharePoster extends StatelessWidget {
  final JsonMap card;
  final String checksumSha256;
  final List<String> requiredModuleNames;

  const CollectibleSharePoster({
    super.key,
    required this.card,
    required this.checksumSha256,
    required this.requiredModuleNames,
  });

  @override
  Widget build(BuildContext context) {
    final rawTier = '${card['tier'] ?? 'B'}';
    final isCrown = rawTier == 'SSS' && card['crown_verified'] == true;
    final proven30d = !isCrown && card['proven_30d'] == true;
    final norm = StrategyTierSpec.normalize(rawTier, isCrown: isCrown);
    final isSss = norm == 'SSS' || norm == 'CROWN';
    final isSs = norm == 'SS';
    final isS = norm == 'S';
    final isA = norm == 'A';
    final name = '${card['name'] ?? '策略配方'}';
    final dna = '${card['prompt_dna'] ?? '确定性因果策略配方'}';
    final origin = '${card['origin_tag'] ?? '自研验印'}';
    final rawGates = '${card['gates_label'] ?? ''}'.trim();
    final gates = rawGates.isNotEmpty ? rawGates : '待完成真实回测过闸';

    final vm = card['verified_metrics'] is JsonMap ? card['verified_metrics'] as JsonMap : const <String, dynamic>{};
    final cagrNum = (card['cagr'] as num?) ?? (vm['cagr_pct'] as num?);
    final sharpeNum = (card['oos_sharpe'] as num?) ?? (vm['oos_sharpe'] as num?);
    final maxDdNum = (card['max_dd'] as num?) ?? (vm['max_dd_pct'] as num?);
    final incDays = (card['incubation_days'] as num? ?? vm['incubation_days'] as num? ?? 0).toInt();

    final targetSymbol =
        '${card['target_symbol'] ?? card['symbol'] ?? vm['symbol'] ?? card['market_scope'] ?? 'A股标的'}'.trim();
    final dateRange = '${card['date_range'] ?? vm['date_range'] ?? '历史真实样本区间'}'.trim();
    final barCountVal = (card['bar_count'] as num? ?? vm['bar_count'] as num?)?.toInt();
    final trialCountVal =
        (card['server_trial_count'] as num? ?? card['trial_count'] as num? ?? vm['server_trial_count'] as num?)?.toInt();

    final sparkRaw = (card['spark_points'] as List?)
            ?.whereType<num>()
            .map((e) => e.toDouble())
            .where((v) => v.isFinite)
            .toList() ??
        const <double>[];
    final hasValidCurve = sparkRaw.length >= 4;
    final barCountText = barCountVal != null && barCountVal > 0
        ? '$barCountVal 根'
        : (hasValidCurve ? '${sparkRaw.length} 点' : '—');
    final trialText = trialCountVal != null && trialCountVal > 0 ? '#$trialCountVal' : '—';
    final maxDdText = maxDdNum != null ? '${maxDdNum.toDouble().toStringAsFixed(1)}%' : '—';
    final sharpeText = sharpeNum != null ? sharpeNum.toDouble().toStringAsFixed(2) : '—';
    final cagrSmallText = cagrNum != null
        ? '${cagrNum.toDouble() >= 0 ? '+' : ''}${cagrNum.toDouble().toStringAsFixed(1)}%'
        : '—';

    final accent = StrategyTierSpec.cardSparkColor(norm, isCrown: isCrown);
    final shortHash = checksumSha256.length >= 12 ? checksumSha256.substring(0, 12) : 'LOCAL-VERIFIED';

    final List<Color> borderGradient = isCrown
        ? const [Color(0xFFFEF08A), Color(0xFFA855F7), Color(0xFFFACC15), Color(0xFF38BDF8)]
        : isSss
            ? const [Color(0xFFFEF08A), Color(0xFFEAB308), Color(0xFF38BDF8), Color(0xFFCA8A04)]
            : isSs
                ? const [Color(0xFFC084FC), Color(0xFF38BDF8), Color(0xFF8B5CF6), Color(0xFF22D3EE)]
                : isS
                    ? const [Color(0xFF6EE7B7), Color(0xFF10B981), Color(0xFF1E3A5F)]
                    : isA
                        ? const [Color(0xFF93C5FD), Color(0xFF3B82F6), Color(0xFF1E293B)]
                        : const [Color(0xFF94A3B8), Color(0xFF475569), Color(0xFF1E293B)];

    final List<Color> bgGradient = isCrown
        ? const [StrategyCardTheme.crownBgTop, StrategyCardTheme.crownBgMid, StrategyCardTheme.crownBgBot]
        : isSss
            ? const [StrategyCardTheme.sssBgTop, StrategyCardTheme.sssBgMid, StrategyCardTheme.sssBgBot]
            : isSs
                ? const [StrategyCardTheme.ssBgTop, StrategyCardTheme.ssBgMid, StrategyCardTheme.ssBgBot]
                : isS
                    ? const [StrategyCardTheme.sBgTop, Color(0xFF0B1426), Color(0xFF070D19)]
                    : isA
                        ? const [StrategyCardTheme.aBgTop, StrategyCardTheme.aBgBot, Color(0xFF090E1A)]
                        : const [StrategyCardTheme.bBgTop, StrategyCardTheme.bBgBot, Color(0xFF090D16)];

    final posterBadgeText = StrategyTierSpec.fullLabel(norm, isCrown: isCrown);

    return SizedBox(
      width: 360,
      height: 504,
      child: Container(
        padding: const EdgeInsets.all(2.4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: borderGradient,
          ),
          boxShadow: [
            BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 22, offset: const Offset(0, 8)),
          ],
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15.8),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: bgGradient,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部品牌与证据强度等级徽章
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1D4ED8),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('SD', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white)),
                        ),
                        const SizedBox(width: 7),
                        const Flexible(
                          child: Text(
                            'SparkData Studio · 量化研究配方与证据卡',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w800, color: StrategyCardTheme.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (proven30d) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0x33F59E0B),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: const Color(0x99FBBF24)),
                          ),
                          child: const Text(
                            '🏅 30日实证',
                            style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.w800, color: Color(0xFFFDE047)),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 2.8),
                        decoration: BoxDecoration(
                          gradient: isCrown
                              ? const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFC084FC), Color(0xFFFACC15)])
                              : (isSss
                                  ? const LinearGradient(colors: [Color(0xFFFEF9C3), Color(0xFFFACC15), Color(0xFFCA8A04)])
                                  : (isSs
                                      ? const LinearGradient(colors: [Color(0xFFE9D5FF), Color(0xFFA855F7), Color(0xFF6366F1)])
                                      : null)),
                          color: (isSss || isSs) ? null : accent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(99),
                          border: (isSss || isSs) ? null : Border.all(color: accent.withValues(alpha: 0.65)),
                        ),
                        child: Text(
                          posterBadgeText,
                          style: TextStyle(
                            fontSize: 10.0,
                            fontWeight: FontWeight.w900,
                            color: isSss ? const Color(0xFF1A1102) : (isSs ? Colors.white : accent),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 9),

              // 策略名称 + 证据标的区间
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w900,
                  color: isSss ? StrategyCardTheme.sssTitle : StrategyCardTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$origin · 标的 $targetSymbol · 区间 $dateRange',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.0, color: StrategyCardTheme.textSecondary),
              ),
              const SizedBox(height: 2),
              Text(
                dna,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9.6, color: StrategyCardTheme.textMuted),
              ),
              const SizedBox(height: 9),

              // 中央证据链与真实回测净值轨迹框（主视觉突出过闸明细与回撤控制，杜绝大字晒年化与假曲线）
              Container(
                height: 128,
                padding: const EdgeInsets.fromLTRB(11, 8, 11, 7),
                decoration: BoxDecoration(
                  color: const Color(0xBF070D19),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: 0.42)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: accent.withValues(alpha: 0.45)),
                            ),
                            child: Text(
                              '过闸明细：$gates',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 9.4, fontWeight: FontWeight.w700, color: accent),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '最大回撤 $maxDdText',
                          style: const TextStyle(
                            fontSize: 10.8,
                            fontWeight: FontWeight.w800,
                            color: StrategyCardTheme.emeraldBright,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Expanded(
                      child: hasValidCurve
                          ? MiniSparkline(points: sparkRaw, color: accent)
                          : const Center(
                              child: Text(
                                '请先完成真实历史数据回测后再导出研究证据卡',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 10.2, color: StrategyCardTheme.textMuted),
                              ),
                            ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '区间年化统计 $cagrSmallText · OOS 夏普 $sharpeText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 8.8,
                        color: StrategyCardTheme.textMuted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    const Text(
                      '历史回测区间统计 · 不构成投资建议',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 8.5, color: StrategyCardTheme.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),

              // 2x2 核心证据链指标（真实样本数 / 累计试验序次 / 最大回撤控制 / 影子盘模拟实证）
              Row(
                children: [
                  Expanded(child: _kpiTile('真实样本 K 线数', barCountText, StrategyCardTheme.textPrimary)),
                  const SizedBox(width: 8),
                  Expanded(child: _kpiTile('累计试验序次', trialText, const Color(0xFF38BDF8))),
                ],
              ),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(child: _kpiTile('最大回撤控制', maxDdText, StrategyCardTheme.emeraldBright)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _kpiTile(
                      '🛡 影子盘模拟实证',
                      isCrown ? '👑 $incDays 日认证' : (proven30d ? '🏅 $incDays 日实证' : '$incDays / 30 交易日'),
                      (isCrown || proven30d) ? const Color(0xFFFDE047) : StrategyCardTheme.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),

              // SparkData 数据原料配方芯片组
              Container(
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                decoration: BoxDecoration(
                  color: const Color(0x99101C32),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x3D38BDF8)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '所需数据模块配方（导入 .sdcard 自动核对模块）',
                      style: TextStyle(fontSize: 9.6, fontWeight: FontWeight.w700, color: Color(0xFF7DD3FC)),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: (requiredModuleNames.isEmpty ? const ['基础行情'] : requiredModuleNames)
                          .take(5)
                          .map(
                            (m) => Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0x2410B981),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: const Color(0x5C10B981)),
                              ),
                              child: Text('✓ $m', style: const TextStyle(fontSize: 9.4, fontWeight: FontWeight.w700, color: Color(0xFF6EE7B7))),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
              const Spacer(),

              // 底栏指纹 + 精简中性免责句
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'SHA256 #$shortHash',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 9.0, color: StrategyCardTheme.textMuted),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '🔒 零密钥脱敏 · 本机生成',
                    style: TextStyle(fontSize: 9.0, fontWeight: FontWeight.w600, color: Color(0xFF6EE7B7)),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              const Text(
                '历史回测区间统计 · 不构成投资建议。本卡仅作个人量化研究配方交流。',
                style: TextStyle(fontSize: 8.8, color: StrategyCardTheme.textMuted, height: 1.28),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiTile(String k, String v, Color valCol) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
      decoration: BoxDecoration(
        color: const Color(0xA6070D19),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: const Color(0x288AB4F8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: const TextStyle(fontSize: 9.4, color: StrategyCardTheme.textMuted)),
          const SizedBox(height: 2),
          Text(
            v,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.8,
              fontWeight: FontWeight.w800,
              color: valCol,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// 纯本地离屏捕获 5:7 典藏海报 PNG 字节（2.5x 高清分辨率，0 外传）。
Future<Uint8List?> captureSharePosterPng(GlobalKey boundaryKey) async {
  final ctx = boundaryKey.currentContext;
  if (ctx == null) return null;
  final obj = ctx.findRenderObject();
  if (obj is! RenderRepaintBoundary) return null;
  final image = await obj.toImage(pixelRatio: 2.5);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data?.buffer.asUint8List();
}

/// 使用已内置 `file_selector` 纯本地保存文件（Web 自动触发浏览器下载，桌面端弹出保存框）。
Future<bool> saveLocalFileBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  try {
    final xfile = XFile.fromData(bytes, mimeType: mimeType, name: fileName);
    if (kIsWeb) {
      await xfile.saveTo(fileName);
      return true;
    }
    final loc = await getSaveLocation(suggestedName: fileName);
    if (loc == null) return false;
    await xfile.saveTo(loc.path);
    return true;
  } catch (_) {
    return false;
  }
}

/// 保存 `.sdcard.json` 脱敏文件；若环境不支持保存对话框则自动回退剪贴板复制。
Future<String> exportSdCardFileOrCopy(JsonMap envelope, String rawName) async {
  final pretty = const JsonEncoder.withIndent('  ').convert(envelope);
  final safeBase = rawName.replaceAll(RegExp(r'[^\u4e00-\u9fa5a-zA-Z0-9_\-]'), '_');
  final fileName = '${safeBase.isEmpty ? 'strategy' : safeBase}.sdcard.json';
  final saved = await saveLocalFileBytes(
    bytes: Uint8List.fromList(utf8.encode(pretty)),
    fileName: fileName,
    mimeType: 'application/json',
  );
  if (saved) {
    return '✓ 已在本机导出零密钥策略卡文件：$fileName';
  }
  await Clipboard.setData(ClipboardData(text: pretty));
  return '✓ 已复制完整脱敏 .sdcard.json 到剪贴板（零密钥零路径）';
}

/// 将 5:7 典藏海报 PNG 直接写入系统剪贴板（Web 端支持微信聊天窗口直接 Ctrl+V 发送）。
Future<bool> copySharePosterPngToClipboard(Uint8List pngBytes) =>
    wechat_clip.copyPngToClipboard(pngBytes);

/// 生成遵循中性研究口径的「量化研究配方与证据卡」分享配文（突出证据链、样本区间与数据模块配方）。
String buildWeChatShareCopy(JsonMap card, List<String> requiredModuleNames) {
  final name = '${card['name'] ?? '策略配方'}';
  final tier = '${card['tier'] ?? 'B'}';
  final isCrown = tier == 'SSS' && card['crown_verified'] == true;
  final proven30d = !isCrown && card['proven_30d'] == true;
  final tierText = '${StrategyTierSpec.fullLabel(tier, isCrown: isCrown)}${proven30d ? ' · 🏅 30日实证' : ''}';
  final vm = card['verified_metrics'] is JsonMap ? card['verified_metrics'] as JsonMap : const <String, dynamic>{};
  final dateRange = '${card['date_range'] ?? vm['date_range'] ?? '历史回测样本区间'}'.trim();
  final barCount = (card['bar_count'] as num? ?? vm['bar_count'] as num?)?.toInt();
  final trialCount = (card['server_trial_count'] as num? ?? card['trial_count'] as num?)?.toInt();
  final sharpe = (card['oos_sharpe'] as num? ?? vm['oos_sharpe'] as num? ?? 0.0).toDouble();
  final maxDd = (card['max_dd'] as num? ?? vm['max_dd_pct'] as num? ?? 0.0).toDouble();
  final cagr = (card['cagr'] as num? ?? vm['cagr_pct'] as num? ?? 0.0).toDouble();
  final incDays = (card['incubation_days'] as num? ?? vm['incubation_days'] as num? ?? 0).toInt();
  final rawGates = '${card['gates_label'] ?? ''}'.trim();
  final gatesText = rawGates.isNotEmpty ? rawGates : '本机沙箱核验';
  final mods = (requiredModuleNames.isEmpty ? const ['基础行情'] : requiredModuleNames).join(' + ');
  final barNote = barCount != null && barCount > 0 ? ' · 样本 $barCount 根' : '';
  final trialNote = trialCount != null && trialCount > 0 ? ' · 试验 #$trialCount' : '';
  final incNote = isCrown
      ? ' · 影子盘模拟实证 $incDays 日认证'
      : (proven30d ? ' · 影子盘模拟实证 $incDays 日' : (incDays > 0 ? ' · 影子盘模拟实证 $incDays/30 交易日' : ''));
  final cagrStr = '${cagr >= 0 ? '+' : ''}${cagr.toStringAsFixed(1)}%';
  return '【SparkData Studio · 量化研究配方与证据卡】$tierText · $name\n'
      '研究证据链：区间 $dateRange$barNote$trialNote ｜ 过闸 $gatesText ｜ 最大回撤 ${maxDd.toStringAsFixed(1)}% ｜ OOS 夏普 ${sharpe.toStringAsFixed(2)}（区间年化统计 $cagrStr）$incNote\n'
      '所需数据模块配方：$mods（零密钥脱敏 .sdcard.json 本机生成）\n'
      '说明：历史回测区间统计 · 不构成投资建议。';
}

/// 使用 `file_selector` 读取本机 `.sdcard.json` 文件文本。
Future<String?> pickLocalSdCardJsonText() async {
  try {
    const group = XTypeGroup(label: 'SparkData 策略卡 (.sdcard.json)', extensions: ['json', 'sdcard']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length > 128 * 1024) {
      return null;
    }
    return utf8.decode(bytes);
  } catch (_) {
    return null;
  }
}

/// 纯本机读取用户手搓 Python 策略脚本（硬限 16KB，绝不上传云端）。
Future<({String name, String code})?> pickLocalPythonScriptText() async {
  try {
    const group = XTypeGroup(label: 'Python 策略脚本 (.py)', extensions: ['py', 'txt']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length > 16 * 1024) {
      return null;
    }
    return (name: file.name, code: utf8.decode(bytes));
  } catch (_) {
    return null;
  }
}

/// 纯本机读取券商交割单 CSV/TSV 文件（硬限 2MB，绝不上传云端；兼容 UTF-8 / BOM）。
Future<({String name, String text, String? warning})?> pickLocalCsvFileText() async {
  try {
    const group = XTypeGroup(label: '券商交割单 (.csv / .tsv / .txt)', extensions: ['csv', 'tsv', 'txt']);
    final file = await openFile(acceptedTypeGroups: [group]);
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length > 2 * 1024 * 1024) {
      return (name: file.name, text: '', warning: '所选文件超过 2MB 上限，请按月拆分后导入');
    }
    try {
      return (name: file.name, text: utf8.decode(bytes), warning: null);
    } catch (_) {
      return (
        name: file.name,
        text: utf8.decode(bytes, allowMalformed: true),
        warning: '检测到非 UTF-8 编码（国产券商常见 GBK），建议用 Excel/记事本另存为「CSV UTF-8」后重试以防中文列乱码',
      );
    }
  } catch (_) {
    return null;
  }
}
