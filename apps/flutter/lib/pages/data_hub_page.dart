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

  String _freqLabel(String code) {
    return switch (code) {
      'intraday' => '高频',
      'basic' || 'capital' => '中频',
      'index_sector' || 'fund' => '常规',
      _ => '低频',
    };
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
            {'code': 'basic', 'tag': 'BASIC', 'name': '基础行情', 'ops': 27, 'free_included': true, 'tier_label': '免费版含', 'price_hint': '免费版含 · 公开白名单免 Key', 'unlocked': true, 'enabled': true, 'desc': '显式前/后/不复权日线、证券基础资料、停复牌与交易日历'},
            {'code': 'financial', 'tag': 'FIN', 'name': '财务与基本面', 'ops': 41, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '资产负债/利润/现金流三表与公告披露日 PIT 无前视对齐'},
            {'code': 'index_sector', 'tag': 'IDX', 'name': '指数与板块', 'ops': 35, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '宽基指数历史成分权重、申万 SW2021 行业与概念板块'},
            {'code': 'capital', 'tag': 'CAP', 'name': '资金与交易', 'ops': 14, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '个股/行业/概念资金流向、融资融券、龙虎榜与股东筹码'},
            {'code': 'valuation', 'tag': 'VAL', 'name': '估值与因子', 'ops': 12, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': 'PE-TTM / PB / PS / 股息率历史分位与波动率风格因子'},
            {'code': 'fund', 'tag': 'FUND', 'name': '基金与 ETF', 'ops': 50, 'free_included': false, 'tier_label': '标准模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '公募基金与场内 ETF 净值、份额、折溢价及重仓明细'},
            {'code': 'research', 'tag': 'RES', 'name': '一致预期与评级', 'ops': 10, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '卖方一致预期、盈利预测与机构调研纪要'},
            {'code': 'intraday', 'tag': 'INTRA', 'name': '日内分时行情', 'ops': 8, 'free_included': false, 'tier_label': '进阶模块', 'price_hint': '按需订阅解锁（实时资费见官网）', 'unlocked': false, 'enabled': false, 'desc': '分钟级价格快照与日内成交量额，支持日内风控监控'},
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
                ? 'A 股交易时段按频待命（零额度 · 点「立即同步」真采集） · 最近 $lastSyncShort'
                : '非交易时段自动静默（零耗电 · 需采集点「立即同步」） · 最近 $lastSyncShort'));

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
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
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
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
                                    Text('全局标的池增量缓存', style: TextStyle(fontSize: 13.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                    MiniTag.tone(p, '${s.symbolPool.length} 只同步', 'green'),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '本地 SQLite 复权切片 · 反复回测零额度消耗 · 支持交割单 CSV 离线对账与 Python SDK 导出',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          // 醒目化「🎯 管理标的池 ›」按钮（与右侧主视觉按钮拉齐）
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
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 100,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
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
                                    Text('SparkData 官方数据总线', style: TextStyle(fontSize: 13.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                    MiniTag.tone(
                                      p,
                                      isRunning ? '⚡ 正在核验数据源…' : '${ds['label']}',
                                      isRunning ? 'cyan' : dsTone,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${ds['detail']}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.4, color: dsTone == 'red' ? p.coral : p.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          StudioBtn(
                            p: p,
                            label: '🔑 获取 / 配置 Key ↗',
                            variant: 'cta',
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            onTap: () => s.selectNav(7),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // ==================== 第 2 段：8 大数据原料卡只读遥测 + 5 态光缆与 3D 齿轮 + 落盘双舱 ====================
              Container(
                padding: const EdgeInsets.fromLTRB(17, 13, 17, 16),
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
                    // 顶条：严格呈现「静默（绿）/ 运行（绿）/ 故障（红）」真实状态栏 + 计数 + 同步按钮
                    Container(
                      padding: const EdgeInsets.only(bottom: 11),
                      margin: const EdgeInsets.only(bottom: 12),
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
                                      style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: statusColor),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      statusDesc,
                                      style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w500, color: isFault ? p.coral : p.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              _lampCount(p, p.emerald, '$enabledCount', '已启用'),
                              _lampCount(p, p.amber, '$lockedCount', '未开通'),
                              if (isFault)
                                _lampCount(p, p.coral, '${failedSet.isEmpty ? enabledCount : failedSet.length}', '故障'),
                              MiniTag.tone(
                                p,
                                catalogSource == 'live_catalog' ? '现网目录实时对齐' : '现网口径内置对齐',
                                'muted',
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('左侧 8 路只读遥测 · 下方「SparkData 数据原料卡」启停', style: TextStyle(fontSize: 11, color: p.textMuted)),
                              StudioBtn(
                                p: p,
                                label: isRunning ? '传输中...' : '⚡ 立即同步',
                                variant: isFault ? 'coral' : 'cta',
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                                onTap: s.busy ? null : () => s.syncDataHub(),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // 真实传输故障告警条（仅真实传输失败时展示）
                    if (isFault)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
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
                                '🚨 数据传输故障：${s.dataHubError.isEmpty ? 'SparkData 数据源连接或鉴权异常，已自动保留本地快照保护。' : s.dataHubError}',
                                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: p.isDark ? const Color(0xFFFFE4E6) : p.coral),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                StudioBtn(
                                  p: p,
                                  label: '⚙ 检查 API Key',
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                                  onTap: () => s.selectNav(7),
                                ),
                                const SizedBox(width: 7),
                                StudioBtn(
                                  p: p,
                                  label: '⚡ 重试同步',
                                  variant: 'cta',
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                                  onTap: s.busy ? null : () => s.syncDataHub(),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                    // 核心三段 468px 固定高度流水线（左 全量 8 张只读原料卡 ｜ 中 5 态玻璃光缆 + 3D 齿轮 ｜ 右 双落盘舱）
                    SizedBox(
                      height: 468,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 列 1：全部 8 大数据原料卡只读遥测（严禁人工点击干涉状态）
                          SizedBox(
                            width: 264,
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
                                final subText = chFault
                                    ? '传输异常 · 本地快照保护'
                                    : (chRunning
                                        ? '正在采集 SparkData 数据…'
                                        : (chCruise
                                            ? '盘中${_freqLabel(code)}待命 · $lastSyncShort'
                                            : (chIdle
                                                ? (m['free_included'] == true
                                                    ? '免费版休市待命 · $lastSyncShort'
                                                    : '休市待命 · $lastSyncShort')
                                                : (chDisabled
                                                    ? '已开通 · 下方已停用采集'
                                                    : '🔒 需配置 Key / 订阅开通'))));

                                return Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(bottom: i == matrixItems.length - 1 ? 0 : 6),
                                    child: Opacity(
                                      opacity: chLocked ? 0.80 : (chDisabled ? 0.72 : 1.0),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
                                              child: Column(
                                                mainAxisAlignment: MainAxisAlignment.center,
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    '${m['name'] ?? ''}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                  ),
                                                  const SizedBox(height: 1),
                                                  Text(
                                                    subText,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 9.9,
                                                      color: chFault ? p.coral : (chLocked ? (p.isDark ? const Color(0xFFFDE68A) : p.gold) : p.textSecondary),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  stateLabel,
                                                  style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w800, color: dotCol),
                                                ),
                                                Text(
                                                  '${m['ops'] ?? 0} 接口',
                                                  style: TextStyle(fontSize: 9.6, color: p.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                                                ),
                                              ],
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

                          // 列 2+3+4：8 路 5 态透明玻璃导管 + 3D 透视三齿轮 + 底部极简状态 HUD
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
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
                                                    ? '故障 · 传输受阻（快照保护）'
                                                    : (isRunning
                                                        ? '运行 · 数据实时采集传输中'
                                                        : (isCruise ? '盘中巡航 · 零额度按频待命' : '休市静默 · 链路健康待命')),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11.6,
                                                  fontWeight: FontWeight.w700,
                                                  color: statusColor,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text('AI-Ready 数据加工枢纽', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                        const SizedBox(height: 5),
                                        Wrap(
                                          spacing: 5,
                                          alignment: WrapAlignment.center,
                                          children: [
                                            MiniTag.tone(p, '规范 Schema', 'muted'),
                                            MiniTag.tone(p, '双轨复权', 'muted'),
                                            MiniTag.tone(p, 'PIT 对齐', 'muted'),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // 列 5：受三态真实控制的双落盘舱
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
                                    badgeText: isFault ? '快照保护' : (isRunning ? '灌入写入' : (isCruise ? '盘中就绪' : '静默就绪')),
                                    badgeTone: isFault ? 'amber' : 'green',
                                    bigNum: rowsCached,
                                    bigUnit: '条本地缓存与记录',
                                    rightMeta: dbSizeLabel,
                                    footLeft: '本地回测直读',
                                    footRight: '0 额度重复扣费',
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
                                    badgeText: isFault ? '沿用快照' : (isRunning ? '切片生成中' : (isCruise ? '盘中待命' : '静默待命')),
                                    badgeTone: isFault ? 'amber' : 'violet',
                                    bigNum: intakeSchemaKb,
                                    bigUnit: 'KB Schema',
                                    rightMeta: '',
                                    footLeft: '零原始 K 线入模',
                                    footRight: '直供 AI 研究室',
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
              const SizedBox(height: 14),

              // ==================== 第 3 段：左 64% SparkData 数据原料卡（唯一操作控制面）｜ 右 36% Python SDK ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 156,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text('SparkData 数据原料卡', style: TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                  MiniTag.tone(p, '现网已上线 $totalMod 大模块 / $totalOps 在售接口', 'cyan'),
                                ],
                              ),
                              MiniTag.tone(
                                p,
                                '$enabledCount/$totalMod 已点亮接入左侧光缆',
                                enabledCount == totalMod ? 'green' : 'amber',
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '与 SparkData 现网产品模块 1:1 实时同步；点击下方原料卡即可点亮或停用上方光缆（未开通付费模块需配置 API Key 解锁）。',
                            style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (ctx, box) {
                              final cols = box.maxWidth < 480 ? 2 : (box.maxWidth < 700 ? 3 : 4);
                              return GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: matrixItems.length,
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: cols,
                                  crossAxisSpacing: 10,
                                  mainAxisSpacing: 10,
                                  mainAxisExtent: 142,
                                ),
                                itemBuilder: (context, idx) {
                                  final m = matrixItems[idx];
                                  final code = '${m['code'] ?? ''}';
                                  final name = '${m['name'] ?? ''}';
                                  final ops = '${m['ops'] ?? 0}';
                                  final tier = '${m['tier_label'] ?? (m['free_included'] == true ? '免费版含' : '标准模块')}';
                                  final unlocked = m['unlocked'] == true;
                                  final enabled = m['enabled'] == true;
                                  final desc = '${m['desc'] ?? ''}';
                                  final rawHint = '${m['price_hint'] ?? ''}';
                                  final priceHint = (m['free_included'] == true)
                                      ? '免费版含 · 公开白名单免 Key'
                                      : ((rawHint.isEmpty || rawHint.contains('¥'))
                                          ? '按需订阅解锁（实时资费见官网）'
                                          : rawHint);

                                  return Container(
                                    padding: const EdgeInsets.fromLTRB(11, 10, 11, 9),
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
                                            Flexible(
                                              child: Text(
                                                '$ops 接口',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.6,
                                                  fontWeight: FontWeight.w800,
                                                  color: p.textSecondary,
                                                  fontFeatures: const [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            MiniTag.tone(
                                              p,
                                              enabled ? '✓ 采集中' : (unlocked ? '可点亮' : '🔒 未开通'),
                                              enabled ? 'green' : (unlocked ? 'cyan' : 'amber'),
                                            ),
                                          ],
                                        ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: p.textPrimary),
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              m['free_included'] == true ? '免费' : (tier.contains('进阶') ? '进阶' : '标准'),
                                              style: TextStyle(fontSize: 9.8, fontWeight: FontWeight.w600, color: p.textMuted),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          desc,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 10.4, color: p.textSecondary, height: 1.32),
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
                                                _showUnlockModuleDialog(context, name, ops, tier, priceHint);
                                              }
                                            },
                                      borderRadius: BorderRadius.circular(7),
                                      child: Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(vertical: 5),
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
                                              ? '停用左侧采集'
                                              : (unlocked ? '＋ 点亮并加入采集' : '🔑 填 Key 解锁'),
                                          style: TextStyle(
                                            fontSize: 10.8,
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

                  // 右栏：同源标准 Python SDK（带走不锁死）
                  Expanded(
                    flex: 88,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text('同源标准 Python SDK（带走不锁死）', style: TextStyle(fontSize: 13.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                MiniTag.tone(p, 'pip install sparkdata>=0.3.0', 'green'),
                              ],
                            ),
                          ),
                          const SizedBox(height: 11),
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
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                  color: p.codeHeader,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'fetch_bars.py · sparkdata 0.3.0',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      InkWell(
                                        onTap: () {
                                          Clipboard.setData(const ClipboardData(text: _sdkSnippet));
                                          s.showToast('✓ 已复制 SparkData Python SDK 示例代码');
                                        },
                                        child: const Text('零核心依赖 · 📋 复制', style: TextStyle(fontSize: 11, color: Color(0xFF34D399), fontWeight: FontWeight.w600)),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                                  child: SelectableText.rich(
                                    const TextSpan(
                                      style: TextStyle(fontFamily: 'Consolas', fontSize: 11.4, height: 1.56, color: Color(0xFFE4E4E7)),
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
                          const SizedBox(height: 11),
                            Row(
                              children: [
                                Expanded(child: _trustBox(p, '免维护', '告别多源爬虫断链拼接')),
                                const SizedBox(width: 7),
                                Expanded(child: _trustBox(p, '防穿帮', '原生复权与 PIT 公告日')),
                                const SizedBox(width: 7),
                                Expanded(child: _trustBox(p, '零绑定', '兼容 CSV 与自定义源')),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 5,
                              children: [
                                ConceptTooltip(p: p, term: 'PIT', tone: 'cyan'),
                                ConceptTooltip(p: p, term: '证据等级', tone: 'muted'),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // ==================== 第 4 段：📂 本地自有行情挂载（BYOD · CSV / Parquet 开放数据适配器） ====================
                _buildByodPanel(context, p, s),
                ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  void _showUnlockModuleDialog(
    BuildContext context,
    String name,
    String ops,
    String tier,
    String priceHint,
  ) {
    final p = widget.p;
    final store = widget.store;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.borderStrong),
        ),
        title: Row(
          children: [
            const Text('🔑 ', style: TextStyle(fontSize: 16)),
            Expanded(
              child: Text(
                '解锁「$name」数据原料卡',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  MiniTag.tone(p, '$tier · $ops 个在售接口', 'cyan'),
                  MiniTag.tone(p, priceHint, 'amber'),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '免费版默认仅包含「基础行情（27 接口）」。为保证上方光缆展示的是真实运行采集状态，系统不支持在无 Key 状态下伪造点亮付费模块。',
                style: TextStyle(fontSize: 12.6, color: p.textSecondary, height: 1.55),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('开通步骤：', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                    const SizedBox(height: 4),
                    Text('1. 免费注册领 Key 前往 https://spark-data.cn/auth?mode=signup ，按需开通模块前往 https://spark-data.cn/plans ；', style: TextStyle(fontSize: 11.6, color: p.textSecondary, height: 1.45)),
                    Text('2. 在「⚙ 模型与数据源设置」中填入并保存 SPARKDATA_API_KEY（${store.secretStorageLabel}）；', style: TextStyle(fontSize: 11.6, color: p.textSecondary, height: 1.45)),
                    Text('3. 返回「SparkData 数据原料卡」点击「＋ 点亮并加入采集」，上方对应光缆即刻接通。', style: TextStyle(fontSize: 11.6, color: p.textSecondary, height: 1.45)),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(const ClipboardData(text: 'https://spark-data.cn/plans'));
              Navigator.pop(ctx);
              store.showToast('✓ 已复制官网开通地址：https://spark-data.cn/plans');
            },
            child: const Text('复制开通网址'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('暂不配置')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              store.selectNav(7);
            },
            child: const Text('前往配置 API Key'),
          ),
        ],
      ),
    );
  }

  Widget _lampCount(StudioPalette p, Color col, String count, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StudioDot(color: col, size: 7),
        const SizedBox(width: 5),
        Text(count, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary)),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(fontSize: 11.6, color: p.textSecondary)),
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
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '📂 本地自有行情挂载（BYOD · CSV / Parquet）',
                    style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                  MiniTag.tone(
                    p,
                    hasByod ? '✓ local_byod 已启用 · $symCount 只标的' : '零账号绑定 · 纯本地开放适配器',
                    hasByod ? 'green' : 'cyan',
                  ),
                ],
              ),
              if (hasByod)
                StudioBtn(
                  p: p,
                  label: '卸载 / 清空 BYOD',
                  variant: 'coral',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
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
          const SizedBox(height: 6),
          Text(
            '支持不绑定任何云端账号直接挂载本机标准行情文件（列要求：date, open, high, low, close, volume[, amount, suspended]），完整使用交易宪法、Python 沙箱回测、证据验印与交割单复盘。',
            style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 11),

          // 已挂载指标概览条
          Row(
            children: [
              Expanded(
                child: _trustBox(
                  p,
                  '已挂载标的数',
                  hasByod ? '$symCount 只（来源：local_byod）' : '0 只（待挂载或导入 CSV）',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _trustBox(
                  p,
                  '本地 K 线总根数',
                  hasByod ? '$totalBars 根标准日线' : '0 根',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _trustBox(
                  p,
                  '覆盖日期跨度',
                  hasByod ? dateRange : '—',
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),

          // 双通道挂载输入栏：左 目录挂载 ｜ 右 本地 .csv 单文件上传导入
          LayoutBuilder(
            builder: (ctx, box) {
              final dirRow = Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _byodDirCtrl,
                      style: TextStyle(fontSize: 11.8, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '本地行情目录路径（含 .csv / .parquet）',
                        hintText: './my_market_bars',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StudioBtn(
                    p: p,
                    label: _byodBusy ? '挂载中…' : '挂载本地目录',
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
                      style: TextStyle(fontSize: 11.8, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '标的代码',
                        hintText: '600519 / XSHG:600519',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: _byodNameCtrl,
                      style: TextStyle(fontSize: 11.8, color: p.textPrimary),
                      decoration: InputDecoration(
                        labelText: '标的简称',
                        hintText: '贵州茅台',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StudioBtn(
                    p: p,
                    label: '📂 选择本地 .csv 导入',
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
                  const SizedBox(height: 9),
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
          const SizedBox(height: 2),
          Text(sub, style: TextStyle(fontSize: 10.6, color: p.textSecondary, height: 1.35)),
        ],
      ),
    );
  }
}
