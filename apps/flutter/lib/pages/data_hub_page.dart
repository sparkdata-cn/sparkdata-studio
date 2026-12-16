import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 2. 数据枢纽（全量 8 大数据原料卡只读遥测 + 盘中分级巡航/休市静默/高速运行/故障 4 态真实光缆 + SparkData 数据原料卡控制面）：
/// - 第 1 段：全局标的池增量缓存（醒目「🎯 管理标的池 ›」按钮）+ SparkData 官方数据总线
/// - 第 2 段：A 股交易时段（工作日 09:30–11:30 / 13:00–15:00）自动进入「盘中巡航（零额度待命）」，
///            8 路光缆按真实业务更新频次分级流光；进入非交易时段自动静默省电，仅手动「立即同步」或投研采数时全速运行
/// - 第 3 段：左 64%「SparkData 数据原料卡」（1:1 对齐现网 8 大模块 / 197 接口，唯一点亮/停用操作面）｜右 36% 同源标准 Python SDK
class DataHubPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const DataHubPage({super.key, required this.store, required this.p});

  @override
  State<DataHubPage> createState() => _DataHubPageState();
}

class _DataHubPageState extends State<DataHubPage> {
  static const _sdkSnippet = '''from sparkdata import SparkDataClient

client = SparkDataClient()  # 读取 SPARKDATA_API_KEY
bars = client.bars("XSHG:510300", start="2023-01-01", adjustment="forward")''';

  late bool _inTradingSession;
  Timer? _sessionTimer;
  final _byodDirCtrl = TextEditingController();
  final _byodSymCtrl = TextEditingController(text: 'XSHG:600519');
  final _byodNameCtrl = TextEditingController(text: '贵州茅台');
  bool _byodBusy = false;

  @override
  void initState() {
    super.initState();
    _inTradingSession = isCnMarketTradingSession();
    final initDir = '${widget.store.byodStatus['directory'] ?? widget.store.byodStatus['dir_path'] ?? ''}'.trim();
    if (initDir.isNotEmpty) {
      _byodDirCtrl.text = initDir;
    }
    _sessionTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      final next = isCnMarketTradingSession();
      if (mounted && next != _inTradingSession) {
        setState(() => _inTradingSession = next);
      }
    });
  }

  @override
  void dispose() {
    _sessionTimer?.cancel();
    _byodDirCtrl.dispose();
    _byodSymCtrl.dispose();
    _byodNameCtrl.dispose();
    super.dispose();
  }

  String _shortTime(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '待同步';
    final parts = trimmed.split(' ');
    if (parts.length >= 2 && parts[1].length >= 5) {
      return parts[1].substring(0, 5);
    }
    return trimmed.length > 10 ? trimmed.substring(0, 10) : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final hubState = s.dataHubState; // 'idle' | 'running' | 'fault'
    final isRunning = hubState == 'running';
    final isFault = hubState == 'fault';

    final sync = s.dataHub['sync'] is JsonMap ? s.dataHub['sync'] as JsonMap : <String, dynamic>{};
    final lastSyncShort = _shortTime('${sync['last_sync'] ?? ''}');
    final rowsCached = '${sync['rows_cached'] ?? 0}';
    final dbSizeLabel = '${sync['db_size_label'] ?? '—'}';
    final intakeSchemaKb = '${sync['intake_schema_kb'] ?? '1.0'}';
    final catalogSource = '${s.dataHub['catalog_source'] ?? 'fallback_public_summary'}';

    final rawModules = objects(s.dataHub['modules']);
    // 严格以实测同步结果为准，未获后端授权前不按 marketConfigured 假解锁付费模块
    final matrixItems = rawModules.isNotEmpty
        ? rawModules
        : <JsonMap>[
            {'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'free_included': true, 'tier_label': '免费版含', 'price_hint': '免费版含 · 白名单免 Key', 'unlocked': true, 'enabled': true, 'desc': '前/后/不复权日线、停复牌与日历'},
            {'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '三表财务与公告日 PIT 对齐'},
            {'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '宽基权重与申万 SW2021 板块'},
            {'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '个股/板块资金流、两融与龙虎榜'},
            {'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': 'PE/PB/股息率分位与波动率因子'},
            {'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '公募与 ETF 净值、折溢价及重仓'},
            {'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '一致预期、盈利预测与调研纪要'},
            {'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁', 'unlocked': false, 'enabled': false, 'desc': '分钟级快照与日内成交量额'},
          ];

    final ds = s.datasourceHealth;
    final dsTone = s.datasourceTone;
    final dsColor = dsTone == 'green' ? p.emerald : (dsTone == 'red' ? p.coral : p.amber);
    final dsSoft = dsTone == 'green' ? p.emeraldSoft : (dsTone == 'red' ? p.coralSoft : p.amberSoft);
    final dsBorder = dsTone == 'green' ? p.emeraldLine : (dsTone == 'red' ? p.coralLine : p.amberLine);

    final totalMod = matrixItems.length;
    final totalOps = (s.dataHub['total_ops'] as num?)?.toInt() ??
        matrixItems.fold<int>(0, (acc, m) => acc + ((m['ops'] as num?)?.toInt() ?? 0));
    final enabledCount = matrixItems.where((m) => m['enabled'] == true).length;
    final lockedCount = matrixItems.where((m) => m['unlocked'] != true).length;
    final failedSet = s.failedHubModules.toSet();

    final isCruise = !isFault && !isRunning && _inTradingSession && enabledCount > 0;
    final visualHubState = isFault ? 'fault' : (isRunning ? 'running' : (isCruise ? 'cruise' : 'idle'));

    // 左侧固定展列全部 8 大数据原料卡与真实态（巡航 / 静默 / 运行 / 故障 / 已停用 / 未开通）及按频速率
    final leftStates = matrixItems.map((m) {
      final code = '${m['code'] ?? ''}';
      final unlocked = m['unlocked'] == true;
      final enabled = m['enabled'] == true;
      if (!unlocked) return 'locked';
      if (!enabled) return 'disabled';
      if (isFault && (failedSet.isEmpty || failedSet.contains(code))) return 'fault';
      if (isRunning) return 'running';
      return isCruise ? 'cruise' : 'idle';
    }).toList();
    final leftSpeeds = matrixItems.map((m) => moduleCableSpeed('${m['code'] ?? ''}')).toList();

    final statusWord = isFault
        ? '故障'
        : (isRunning ? '运行' : (isCruise ? '盘中巡航' : '休市静默'));
    final statusColor = isFault ? p.coral : p.emerald;
    final statusDesc = isFault
        ? '数据传输异常 · 已切换本地快照保护'
        : (isRunning
            ? '正在连接 SparkData 采集并规范化入库…'
            : (isCruise
                ? '盘中待命 · 最近 $lastSyncShort'
                : '休市静默 · 最近 $lastSyncShort'));

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 第 1 段：全局标的池增量缓存 + SparkData 官方数据总线 ====================
              Row(
                children: [
                  Expanded(
                    flex: 100,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text('全局标的池增量缓存', style: StudioType.card(p)),
                                    MiniTag.tone(p, '${s.symbolPool.length} 只', 'green'),
                                    StudioInfoTip(
                                      p: p,
                                      message: '本地 SQLite 复权切片缓存，反复回测零额度消耗，支持 CSV 离线对账与 Python SDK 复用。',
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'SQLite 增量落盘 · 反复回测零耗额',
                                  overflow: TextOverflow.ellipsis,
                                  style: StudioType.muted(p),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          StudioBtn(
                            p: p,
                            label: '🎯 管理标的池 ›',
                            variant: 'cta',
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            onTap: () => s.selectNav(0),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 100,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [dsSoft, p.surface],
                          stops: const [0.0, 0.65],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: dsBorder),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    isRunning || isFault || isCruise
                                        ? PulsingBeacon(color: dsColor, size: 7)
                                        : StudioDot(color: dsColor, size: 7),
                                    Text('SparkData 官方数据总线', style: StudioType.card(p)),
                                    MiniTag.tone(
                                      p,
                                      isRunning ? '核验中…' : '${ds['label']}',
                                      isRunning ? 'cyan' : dsTone,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${ds['detail']}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: dsTone == 'red' ? p.coral : p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          StudioBtn(
                            p: p,
                            label: s.isMarketAuthenticated ? '⚙ 账号与订阅 ↗' : '⚡ 一键登录 SparkData',
                            variant: 'cta',
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            onTap: s.isMarketAuthenticated
                                ? () => s.selectNav(7)
                                : () => s.startOAuthLogin(openBrowser: true, preservePendingResume: false),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // ==================== 第 2 段：8 大数据原料卡只读遥测 + 光缆 + 落盘双舱 ====================
              Container(
                padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, 0.04),
                    radius: 0.72,
                    colors: [
                      isFault
                          ? p.coral.withValues(alpha: p.isDark ? 0.16 : 0.09)
                          : isRunning
                              ? p.emerald.withValues(alpha: p.isDark ? 0.14 : 0.08)
                              : (p.isDark ? p.emerald.withValues(alpha: 0.06) : p.brandAccent.withValues(alpha: 0.04)),
                      p.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: isFault ? p.coralLine : (isRunning ? p.emeraldLine : p.borderSubtle)),
                  boxShadow: p.isDark
                      ? null
                      : const [BoxShadow(color: Color(0x0E16181D), blurRadius: 12, offset: Offset(0, 3))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶条：状态 + 简洁计数 + 立即同步
                    Container(
                      padding: const EdgeInsets.only(bottom: 12),
                      margin: const EdgeInsets.only(bottom: 13),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                decoration: BoxDecoration(
                                  color: isFault ? p.coralSoft : p.emeraldSoft,
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(color: isFault ? p.coralLine : p.emeraldLine),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    isRunning || isFault || isCruise
                                        ? PulsingBeacon(color: statusColor, size: 7)
                                        : StudioDot(color: p.emerald, size: 7),
                                    const SizedBox(width: 6),
                                    Text(
                                      statusWord,
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: statusColor),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      statusDesc,
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: isFault ? p.coral : p.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              _lampCount(p, p.emerald, '$enabledCount', '已启用'),
                              _lampCount(p, p.amber, '$lockedCount', '未开通'),
                              if (isFault)
                                _lampCount(p, p.coral, '${failedSet.isEmpty ? enabledCount : failedSet.length}', '故障'),
                              StudioInfoTip(
                                p: p,
                                message: '目录口径：${catalogSource == 'live_catalog' ? '现网目录实时对齐' : '现网口径内置对齐'}。左侧为 8 路只读遥测，启停模块请在下方「SparkData 数据原料卡」操作。',
                              ),
                            ],
                          ),
                          StudioBtn(
                            p: p,
                            label: isRunning ? '传输中...' : '⚡ 立即同步',
                            variant: isFault ? 'coral' : 'cta',
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                            onTap: s.busy ? null : () => s.syncDataHub(),
                          ),
                        ],
                      ),
                    ),

                    if (isFault)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: p.coralSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.coralLine),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '🚨 数据传输故障：${s.dataHubError.isEmpty ? '数据源连接异常，已切换本地快照保护。' : s.dataHubError}',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.isDark ? const Color(0xFFFFE4E6) : p.coral),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StudioBtn(
                                  p: p,
                                  label: '⚙ 检查认证',
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  onTap: () => s.selectNav(7),
                                ),
                                const SizedBox(width: 7),
                                StudioBtn(
                                  p: p,
                                  label: '⚡ 重试同步',
                                  variant: 'cta',
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  onTap: s.busy ? null : () => s.syncDataHub(),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                    // 核心三段 468px 固定高度流水线
                    SizedBox(
                      height: 468,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: 268,
                            child: Column(
                              children: List.generate(matrixItems.length, (i) {
                                final m = matrixItems[i];
                                final code = '${m['code'] ?? ''}';
                                final chState = leftStates[i];
                                final chFault = chState == 'fault';
                                final chRunning = chState == 'running';
                                final chCruise = chState == 'cruise';
                                final chIdle = chState == 'idle';
                                final chDisabled = chState == 'disabled';
                                final chLocked = chState == 'locked';

                                final dotCol = chFault
                                    ? p.coral
                                    : (chRunning || chCruise || chIdle)
                                        ? (chCruise && code == 'intraday' ? p.cyan : p.emerald)
                                        : (chDisabled ? p.textMuted : p.amber);
                                final borderCol = chFault
                                    ? p.coralLine
                                    : (chRunning || chCruise || chIdle)
                                        ? (chCruise && code == 'intraday' ? p.cyanLine : p.emeraldLine)
                                        : (chDisabled ? p.borderSubtle : p.amberLine.withValues(alpha: 0.7));
                                final bgCol = chFault
                                    ? p.coralSoft
                                    : (chRunning || chCruise || chIdle)
                                        ? p.elevated
                                        : (chDisabled
                                            ? p.input.withValues(alpha: 0.72)
                                            : p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.48));
                                final stateLabel = chFault
                                    ? '故障'
                                    : (chRunning
                                        ? '运行'
                                        : (chCruise
                                            ? '巡航'
                                            : (chIdle ? '静默' : (chDisabled ? '已停用' : '未开通'))));

                                return Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(bottom: i == matrixItems.length - 1 ? 0 : 6),
                                    child: Opacity(
                                      opacity: chLocked ? 0.82 : (chDisabled ? 0.72 : 1.0),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: bgCol,
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(color: borderCol, width: chRunning || chFault ? 1.25 : 1.0),
                                        ),
                                        child: Row(
                                          children: [
                                            chRunning || chFault
                                                ? PulsingBeacon(color: dotCol, size: 6.5)
                                                : StudioDot(color: dotCol, size: 6.5),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                '${m['name'] ?? ''}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              stateLabel,
                                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: dotCol),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${m['ops'] ?? 0}',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: p.textMuted,
                                                fontFeatures: const [FontFeature.tabularFigures()],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),

                          Expanded(
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned.fill(
                                  child: DataHubTurbineCanvas(
                                    p: p,
                                    leftStates: leftStates,
                                    leftSpeeds: leftSpeeds,
                                    hubState: visualHubState,
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    width: 266,
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: p.elevated.withValues(alpha: 0.96),
                                      borderRadius: BorderRadius.circular(11),
                                      border: Border.all(
                                        color: isFault ? p.coralLine : (isRunning || isCruise ? p.emeraldLine : p.borderSubtle),
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            isRunning || isFault || isCruise
                                                ? PulsingBeacon(color: statusColor, size: 6.5)
                                                : StudioDot(color: p.emerald, size: 6.5),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                isFault
                                                    ? '故障 · 快照保护'
                                                    : (isRunning
                                                        ? '实时采集传输中'
                                                        : (isCruise ? '盘中巡航 · 待命' : '休市静默 · 正常')),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: statusColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text('AI-Ready 数据加工枢纽', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                        const SizedBox(height: 3),
                                        Text(
                                          '规范 Schema · 双轨复权 · PIT',
                                          style: TextStyle(fontSize: 11.5, color: p.textMuted),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          SizedBox(
                            width: 248,
                            child: Column(
                              children: [
                                Expanded(
                                  child: AnimatedInfusionPod(
                                    p: p,
                                    hubState: hubState,
                                    title: '本机黄金库',
                                    kind: 'SQLite · WAL',
                                    badgeText: isFault ? '快照保护' : (isRunning ? '写入中' : '就绪'),
                                    badgeTone: isFault ? 'amber' : 'green',
                                    bigNum: rowsCached,
                                    bigUnit: '条本地缓存',
                                    rightMeta: dbSizeLabel,
                                    footLeft: '回测直读',
                                    footRight: '0 重复扣费',
                                    accent: isFault ? p.amber : p.emerald,
                                    softBg: isFault ? p.amberSoft : p.emeraldSoft,
                                    border: isFault ? p.amberLine : p.emeraldLine,
                                    showSpectrum: false,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Expanded(
                                  child: AnimatedInfusionPod(
                                    p: p,
                                    hubState: hubState,
                                    title: 'AI 摘要切片',
                                    kind: 'Intake Packet',
                                    badgeText: isFault ? '快照' : (isRunning ? '生成中' : '待命'),
                                    badgeTone: isFault ? 'amber' : 'violet',
                                    bigNum: intakeSchemaKb,
                                    bigUnit: 'KB Schema',
                                    rightMeta: '',
                                    footLeft: '零原始 K 线入模',
                                    footRight: '直供投研与工坊',
                                    accent: isFault ? p.amber : (p.isDark ? const Color(0xFFA78BFA) : p.brandAccent),
                                    softBg: isFault ? p.amberSoft : (p.isDark ? p.violetSoft : p.cyanSoft),
                                    border: isFault ? p.amberLine : (p.isDark ? p.violetLine : p.cyanLine),
                                    showSpectrum: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // ==================== 第 3 段：左 64% SparkData 数据原料卡 ｜ 右 36% Python SDK ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 156,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StudioSectionHeader(
                            p: p,
                            title: 'SparkData 数据原料卡',
                            infoTip: '与 SparkData $totalMod 模块同步，点击切换',
                            badges: [
                              Text(
                                '$enabledCount/$totalMod 已点亮 · $totalOps 接口',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: enabledCount == totalMod ? p.emerald : p.amber),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          LayoutBuilder(
                            builder: (ctx, box) {
                              final cols = box.maxWidth < 480 ? 2 : (box.maxWidth < 700 ? 3 : 4);
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: matrixItems.length,
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  crossAxisSpacing: 11,
                                  mainAxisSpacing: 11,
                                  mainAxisExtent: 146,
                                ),
                                itemBuilder: (context, idx) {
                                  final m = matrixItems[idx];
                                  final code = '${m['code'] ?? ''}';
                                  final name = '${m['name'] ?? ''}';
                                  final ops = '${m['ops'] ?? 0}';
                                  final unlocked = m['unlocked'] == true;
                                  final enabled = m['enabled'] == true;
                                  final desc = '${m['desc'] ?? ''}';

                                  return Tooltip(
                                    message: desc.isNotEmpty ? '$name（$ops 接口）：$desc' : '$name（$ops 接口）',
                                    waitDuration: const Duration(milliseconds: 350),
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
                                      decoration: BoxDecoration(
                                        color: enabled ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.55 : 0.72) : p.elevated,
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: enabled
                                              ? p.emeraldLine
                                              : (unlocked ? p.cyanLine : p.borderSubtle),
                                          width: enabled ? 1.25 : 1.0,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                '$ops 接口',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: p.textMuted,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                              MiniTag.tone(
                                                p,
                                                enabled ? '✓ 采集中' : (unlocked ? '可点亮' : '未开通'),
                                                enabled ? 'green' : (unlocked ? 'cyan' : 'amber'),
                                              ),
                                            ],
                                          ),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                desc,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12, color: p.textSecondary),
                                              ),
                                            ],
                                          ),
                                          InkWell(
                                            onTap: s.busy
                                                ? null
                                                : () {
                                                    if (unlocked) {
                                                      s.toggleDataHubModule(code, !enabled);
                                                    } else {
                                                      s.toggleDataHubModule(code, true, moduleNameFallback: name);
                                                    }
                                                  },
                                            borderRadius: BorderRadius.circular(7),
                                            child: Container(
                                              width: double.infinity,
                                              padding: const EdgeInsets.symmetric(vertical: 6),
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: enabled
                                                    ? p.surface
                                                    : (unlocked ? p.ctaBg : p.amberSoft),
                                                borderRadius: BorderRadius.circular(7),
                                                border: Border.all(
                                                  color: enabled
                                                      ? p.emeraldLine
                                                      : (unlocked ? Colors.transparent : p.amberLine),
                                                ),
                                              ),
                                              child: Text(
                                                enabled
                                                    ? '停用采集'
                                                    : (unlocked
                                                        ? '＋ 点亮采集'
                                                        : (s.isMarketAuthenticated ? '去订阅解锁' : '登录 / 解锁')),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: enabled
                                                      ? p.emerald
                                                      : (unlocked ? p.ctaText : (p.isDark ? const Color(0xFFFDE68A) : p.gold)),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),

                  // 右栏：同源标准 Python SDK
                  Expanded(
                    flex: 88,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StudioSectionHeader(
                            p: p,
                            title: '同源 Python SDK',
                            infoTip: '零核心依赖 SDK，原生复权与 PIT 对齐',
                            badges: [
                              MiniTag.tone(p, 'pip install sparkdata>=0.3.0', 'green'),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Container(
                            decoration: BoxDecoration(
                              color: p.codeBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: p.isDark ? p.borderSubtle : const Color(0xFF2B3A50)),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                  color: p.codeHeader,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'fetch_bars.py',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      InkWell(
                                        onTap: () {
                                          Clipboard.setData(const ClipboardData(text: _sdkSnippet));
                                          s.showToast('✓ 已复制 SparkData Python SDK 示例代码');
                                        },
                                        child: const Text('📋 复制代码', style: TextStyle(fontSize: 12, color: Color(0xFF34D399), fontWeight: FontWeight.w600)),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(13, 11, 13, 12),
                                  child: SelectableText.rich(
                                    const TextSpan(
                                      style: TextStyle(fontFamily: 'Consolas', fontSize: 12, height: 1.58, color: Color(0xFFE4E4E7)),
                                      children: [
                                        TextSpan(text: 'from ', style: TextStyle(color: Color(0xFFC084FC))),
                                        TextSpan(text: 'sparkdata '),
                                        TextSpan(text: 'import ', style: TextStyle(color: Color(0xFFC084FC))),
                                        TextSpan(text: 'SparkDataClient\n\nclient = '),
                                        TextSpan(text: 'SparkDataClient', style: TextStyle(color: Color(0xFF34D399))),
                                        TextSpan(text: '()  '),
                                        TextSpan(text: '# 读取 SPARKDATA_API_KEY\n', style: TextStyle(color: Color(0xFF71717A))),
                                        TextSpan(text: 'bars = client.'),
                                        TextSpan(text: 'bars', style: TextStyle(color: Color(0xFF34D399))),
                                        TextSpan(text: '('),
                                        TextSpan(text: '"XSHG:510300"', style: TextStyle(color: Color(0xFFFBBF24))),
                                        TextSpan(text: ', start='),
                                        TextSpan(text: '"2023-01-01"', style: TextStyle(color: Color(0xFFFBBF24))),
                                        TextSpan(text: ', adjustment='),
                                        TextSpan(text: '"forward"', style: TextStyle(color: Color(0xFFFBBF24))),
                                        TextSpan(text: ')'),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ==================== 第 4 段：📂 本地自有行情挂载（BYOD · CSV / Parquet） ====================
              _buildByodPanel(context, p, s),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lampCount(StudioPalette p, Color col, String count, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StudioDot(color: col, size: 7),
        const SizedBox(width: 5),
        Text(count, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(fontSize: 12, color: p.textSecondary)),
      ],
    );
  }

  Widget _buildByodPanel(BuildContext context, StudioPalette p, StudioStore s) {
    final byod = s.byodStatus;
    final items = objects(byod['items'] ?? byod['symbols']);
    final dirPath = '${byod['directory'] ?? byod['dir_path'] ?? byod['path'] ?? ''}'.trim();
    final symCount = (byod['symbol_count'] as num? ?? byod['mounted_symbols_count'] as num?)?.toInt() ?? items.length;
    final totalBars = (byod['total_bars'] as num? ?? byod['bar_count'] as num?)?.toInt() ??
        items.fold<int>(0, (acc, e) => acc + ((e['bar_count'] as num? ?? e['bars'] as num? ?? 0).toInt()));
    final dateRange = '${byod['date_range'] ?? (items.isNotEmpty ? (items.first['date_range'] ?? '已就绪') : '未挂载')}'.trim();
    final hasByod = byod['enabled'] == true || dirPath.isNotEmpty || symCount > 0;

    return StudioPanel(
      p: p,
      borderColor: hasByod ? p.emeraldLine : p.borderStrong,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioSectionHeader(
            p: p,
            title: '📂 本地自有行情挂载（BYOD · CSV / Parquet）',
            infoTip: '本地 CSV/Parquet 适配器，用于回测与复盘',
            badges: [
              Text(
                hasByod ? '● 已启用 · $symCount 只' : '未挂载',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: hasByod ? p.emerald : p.textMuted),
              ),
            ],
            actions: [
              if (hasByod)
                StudioBtn(
                  p: p,
                  label: '清空 BYOD',
                  variant: 'coral',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  onTap: _byodBusy
                      ? null
                      : () async {
                          setState(() => _byodBusy = true);
                          await s.clearByodMount();
                          if (mounted) {
                            setState(() {
                              _byodDirCtrl.clear();
                              _byodBusy = false;
                            });
                          }
                        },
                ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: _trustBox(p, '已挂载标的', hasByod ? '$symCount 只' : '0 只'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _trustBox(p, '本地 K 线', hasByod ? '$totalBars 根' : '0 根'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _trustBox(p, '日期跨度', hasByod ? dateRange : '—'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          LayoutBuilder(
            builder: (ctx, box) {
              final dirRow = Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _byodDirCtrl,
                      style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '本地行情目录（CSV / Parquet）',
                        hintText: './my_market_bars',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StudioBtn(
                    p: p,
                    label: _byodBusy ? '挂载中…' : '挂载目录',
                    variant: 'cta',
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    onTap: _byodBusy
                        ? null
                        : () async {
                            setState(() => _byodBusy = true);
                            await s.configureByodDirectory(_byodDirCtrl.text);
                            if (mounted) setState(() => _byodBusy = false);
                          },
                  ),
                ],
              );

              final csvRow = Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: _byodSymCtrl,
                      style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '标的代码',
                        hintText: '600519',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: _byodNameCtrl,
                      style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '标的简称',
                        hintText: '贵州茅台',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StudioBtn(
                    p: p,
                    label: '📂 导入 CSV',
                    variant: 'emerald',
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    onTap: _byodBusy
                        ? null
                        : () async {
                            final picked = await pickLocalCsvFileText();
                            if (picked == null) return;
                            if (picked.warning != null && picked.text.isEmpty) {
                              s.showToast(picked.warning!);
                              return;
                            }
                            setState(() => _byodBusy = true);
                            await s.importByodCsv(
                              symbol: _byodSymCtrl.text,
                              name: _byodNameCtrl.text,
                              csvText: picked.text,
                              filename: picked.name,
                            );
                            if (mounted) setState(() => _byodBusy = false);
                          },
                  ),
                ],
              );

              if (box.maxWidth >= 980) {
                return Row(
                  children: [
                    Expanded(flex: 48, child: dirRow),
                    const SizedBox(width: 14),
                    Expanded(flex: 52, child: csvRow),
                  ],
                );
              }
              return Column(
                children: [
                  dirRow,
                  const SizedBox(height: 10),
                  csvRow,
                ],
              );
            },
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 7,
              runSpacing: 6,
              children: items.take(12).map((it) {
                final sym = '${it['symbol'] ?? ''}';
                final nm = '${it['name'] ?? sym}';
                final bars = it['bar_count'] ?? it['bars'] ?? '—';
                final rng = '${it['date_range'] ?? ''}'.trim();
                return MiniTag.tone(
                  p,
                  '✓ $nm ($sym) · $bars根${rng.isNotEmpty ? ' · $rng' : ''}',
                  'green',
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _trustBox(StudioPalette p, String title, String sub) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textMuted)),
          const SizedBox(height: 3),
          Text(sub, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.textPrimary)),
        ],
      ),
    );
  }
}
