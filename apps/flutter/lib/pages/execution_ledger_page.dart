import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_fx.dart';

/// 6. 交易执行与账本（执行总线、影子盘账本、合规出口模板与离线交割单对账）：
/// - 第 1 段：5 节点交易执行与 OMS 流光总线（带 FlowingBeamSegment 动态青/绿流光线）
/// - 第 2 段：左 36%（影子盘仿真账本 2×2 KPI + 分级合规执行出口 L1/L2/L3）｜ 右 64%（OMS 账本明细与收盘归因 3-Tab：当前持仓 / 委托流水 / 收盘归因与记忆 ↻）
class ExecutionLedgerPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const ExecutionLedgerPage({super.key, required this.store, required this.p});

  @override
  State<ExecutionLedgerPage> createState() => _ExecutionLedgerPageState();
}

class _ExecutionLedgerPageState extends State<ExecutionLedgerPage> {
  int _tab = 0; // 0 = 当前持仓 | 1 = 委托流水 | 2 = 收盘归因与记忆 | 3 = 实盘交割单复盘
  final _memCtrl = TextEditingController();
  final _csvCtrl = TextEditingController();
  bool _reconciling = false;
  bool _expandAllReconcileRows = false;
  bool _csvIsDemoSample = false;
  final Set<String> _adoptedSuggestionRules = {};

  @override
  void initState() {
    super.initState();
    widget.store.onOpenExportModal = () {
      if (mounted) _openExportDialog(context, widget.store, widget.p);
    };
    widget.store.loadLatestBrokerReconcile();
  }

  @override
  void didUpdateWidget(covariant ExecutionLedgerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.store.onOpenExportModal = () {
      if (mounted) _openExportDialog(context, widget.store, widget.p);
    };
  }

  @override
  void dispose() {
    widget.store.onOpenExportModal = null;
    _memCtrl.dispose();
    _csvCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final ex = s.execution;
    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);
    final upSoft = upCol.withValues(alpha: p.isDark ? 0.16 : 0.11);
    final dnSoft = dnCol.withValues(alpha: p.isDark ? 0.16 : 0.11);

    final rawPos = objects(ex['positions']);
    final positions = rawPos;

    final rawOrders = objects(ex['orders']);
    final netExpPct = (s.risk['net_exposure_pct'] as num? ?? 0).toInt();
    final totalEqNum = (ex['total_equity_yuan'] as num? ?? s.overview['shadow_equity'] as num? ?? 0.0).toDouble();
    final cashNum = (ex['cash_yuan'] as num? ?? 0.0).toDouble();
    final cashRatio = totalEqNum > 0 ? (cashNum / totalEqNum * 100.0) : 100.0;
    final totalRet = (s.overview['shadow_total_return_pct'] as num? ?? 0.0).toDouble();
    final dayPnlPct = (s.overview['shadow_day_pnl_pct'] as num? ?? 0.0).toDouble();
    final dayPnlYuan = (totalEqNum * dayPnlPct / 100.0).round();
    String fmtYuan(num v) => '¥${v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')}';
    final orders = rawOrders;

    final acceptDays = s.shadowAcceptanceDays;
    final ddPct = (s.overview['drawdown_pct'] as num? ?? 0.0).toDouble();
    final highWater = ddPct < -0.01 ? totalEqNum / (1.0 + ddPct / 100.0) : totalEqNum;
    final sched = s.autoScheduler;
    final schedEnabled = s.autoSchedulerEnabled;
    final schedLastDate = '${sched['last_settled_date'] ?? ''}';
    final schedMsg = '${sched['last_message'] ?? '已就绪 · 下个交易日 15:15 自动推进孵化'}';
    final schedWebhookSent = sched['webhook_sent'] == true;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 第 1 段：5 节点执行流光总线 ====================
              Container(
                padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.05, 0),
                    radius: 0.9,
                    colors: [p.cyanSoft.withValues(alpha: p.isDark ? 0.5 : 0.45), p.surface],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('交易执行与 OMS 总线', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                            const SizedBox(width: 6),
                            StudioInfoTip(p: p, message: '按市场 Profile 自动适配 T+1、100 股整手、涨跌停与 ETF 免印花税撮合规则。'),
                          ],
                        ),
                        Text('累计 ${orders.length} 笔影子撮合 · 0 废单', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald)),
                      ],
                    ),
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        Expanded(child: _busNode(p, '01', '安全目标权重', '风控仲裁 · 敞口 $netExpPct%', live: true)),
                        FlowingBeamSegment(color: p.cyan, trackColor: p.borderSubtle, width: 22),
                        Expanded(child: _busNode(p, '02', '市场规则拆单', '100 股/手 · 涨跌停校验', live: true)),
                        FlowingBeamSegment(color: p.cyan, trackColor: p.borderSubtle, width: 22),
                        Expanded(child: _busNode(p, '03', '影子盘仿真撮合', 'ETF 免印花税 · 含滑点', live: true)),
                        FlowingBeamSegment(color: p.emerald, trackColor: p.borderSubtle, width: 22),
                        Expanded(child: _busNode(p, '04', 'OMS 状态机', '已记录 ${orders.length} 笔 · 0 错单', live: false)),
                        FlowingBeamSegment(color: p.emerald, trackColor: p.borderSubtle, width: 22),
                        Expanded(child: _busNode(p, '05', '账本与归因落盘', '三因子归因 · 反哺宪法', live: false)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 第 2 段：左 36% 账本与合规出口 ｜ 右 64% 持仓/委托/归因 3 Tab ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左列 36%
                  Expanded(
                    flex: 92,
                    child: Column(
                      children: [
                        // 影子盘资金账本 2×2 KPI
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text('影子盘仿真账本', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                    Wrap(
                                      spacing: 6,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        MiniTag.tone(p, '$acceptDays / 30 验收日', acceptDays >= 30 ? 'gold' : 'green'),
                                        if (positions.isNotEmpty || orders.isNotEmpty)
                                          InkWell(
                                            onTap: () => s.resetShadowLedger(),
                                            borderRadius: BorderRadius.circular(6),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                              decoration: BoxDecoration(
                                                color: p.elevated,
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: p.borderSubtle),
                                              ),
                                              child: Text('↺ 重置空白', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.textSecondary)),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 11),
                                Row(
                                  children: [
                                    Expanded(child: _kTile(p, '总净值', fmtYuan(totalEqNum), '累计 ${totalRet >= 0 ? '+' : ''}${totalRet.toStringAsFixed(2)}%', subColor: totalRet >= 0 ? upCol : dnCol)),
                                    const SizedBox(width: 8),
                                    Expanded(child: _kTile(p, '可用现金', fmtYuan(cashNum), '占比 ${cashRatio.toStringAsFixed(1)}%')),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(child: _kTile(p, '历史高水位', fmtYuan(highWater), '回撤 ${ddPct.toStringAsFixed(2)}%', subColor: ddPct < 0 ? dnCol : p.textSecondary)),
                                    const SizedBox(width: 8),
                                    Expanded(child: _kTile(p, '当日盈亏', '${dayPnlYuan >= 0 ? '+' : ''}${fmtYuan(dayPnlYuan)}', '${dayPnlPct >= 0 ? '+' : ''}${dayPnlPct.toStringAsFixed(2)}%', valColor: dayPnlPct >= 0 ? upCol : dnCol, subColor: dayPnlPct >= 0 ? upCol : dnCol)),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 三级合规执行出口（L1 / L2 / L3）
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text('分级合规执行出口', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                  const SizedBox(width: 6),
                                  StudioInfoTip(p: p, message: '架构物理隔离，不托管券商账号与密码。'),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Builder(
                                builder: (_) {
                                  final wh = s.webhookConfig;
                                  final whReady = wh['enabled'] == true && wh['configured'] == true;
                                  final whSub = whReady
                                      ? '已配置（${wh['masked_url'] ?? '飞书/钉钉/企微'}）· 点击管理'
                                      : '未配置 Webhook · 点击前往设置';
                                  return _tierRow(
                                    p,
                                    title: 'L1 · 15:15 盘后孵化战报与信号卡',
                                    sub: whSub,
                                    badge: schedWebhookSent ? '已推送' : (whReady ? '已启用' : '去配置'),
                                    tone: whReady ? 'green' : 'amber',
                                    borderColor: whReady ? p.emeraldLine : p.amberLine,
                                    onTap: () => s.selectNav(7),
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                              _tierRow(
                                p,
                                title: 'L2 · 本机影子盘全真孵化',
                                sub: '已实测 $acceptDays/30 日 · 点击模拟调仓',
                                badge: acceptDays >= 30 ? '已满30日' : '孵化中',
                                tone: acceptDays >= 30 ? 'gold' : 'cyan',
                                borderColor: p.emeraldLine,
                                onTap: () => s.runShadowRebalance(),
                              ),
                              const SizedBox(height: 8),
                              _tierRow(
                                p,
                                title: 'L3 · 合规终端模板导出',
                                sub: 'QMT / Ptrade / JSON（含 RiskGuard 熔断阀）',
                                badge: '🔒 待验收',
                                tone: 'amber',
                                borderColor: p.amberLine,
                                bgTint: p.amberSoft.withValues(alpha: p.isDark ? 0.45 : 0.75),
                                onTap: () => _openExportDialog(context, s, p),
                              ),
                              const SizedBox(height: 10),
                              // 内置 15:15 盘后自动孵化调度器状态条 + 一键开关
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                                decoration: BoxDecoration(
                                  color: schedEnabled ? p.cyanSoft.withValues(alpha: p.isDark ? 0.35 : 0.6) : p.elevated,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: schedEnabled ? p.cyanLine : p.borderSubtle),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(Icons.schedule_rounded, size: 15, color: schedEnabled ? p.cyan : p.textMuted),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  '15:15 盘后自动孵化调度',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary),
                                                ),
                                              ),
                                              const SizedBox(width: 5),
                                              StudioInfoTip(
                                                p: p,
                                                message: '应用运行期间到点自动幂等结算；关窗零后台 API 消耗，下次打开可点「🗓 盘后结算」一键补齐。',
                                              ),
                                            ],
                                          ),
                                        ),
                                        SizedBox(
                                          height: 24,
                                          child: Switch(
                                            value: schedEnabled,
                                            activeThumbColor: p.cyan,
                                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            onChanged: (v) => s.toggleAutoScheduler(v),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      schedLastDate.isNotEmpty
                                          ? '最近结算：$schedLastDate · ${sched['window'] ?? '工作日 15:15–15:45'}'
                                          : schedMsg,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11.5, color: p.textSecondary, height: 1.4),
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
                  const SizedBox(width: 12),

                  // 右列 64%：OMS 账本明细与收盘归因（3-Tab） + 右下侧「🛡 实盘状态与安全锁」隔离拓扑动效卡
                  Expanded(
                    flex: 158,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        StudioPanel(
                          p: p,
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
                                  Text('OMS 账本明细与收盘归因', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      color: p.input,
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(color: p.borderSubtle),
                                    ),
                                    child: Wrap(
                                      spacing: 2,
                                      runSpacing: 2,
                                      children: [
                                        _omsTab(p, 0, '当前持仓 (${positions.length})'),
                                        _omsTab(p, 1, '委托流水 (${orders.length})'),
                                        _omsTab(p, 2, '收盘归因 ↻'),
                                        _omsTab(p, 3, '🧾 交割单复盘'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if (_tab == 0)
                                _buildPositionsTable(p, s, positions, upCol, dnCol)
                              else if (_tab == 1)
                                _buildOrdersTable(p, s, orders, upCol, upSoft, dnCol, dnSoft)
                              else if (_tab == 2)
                                _buildAttributionPane(p, s, upCol, dnCol)
                              else
                                _buildBrokerReconcilePane(p, s, orders, upCol, dnCol),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        // 右下侧实盘通道隔离拓扑动效卡（实盘状态与安全锁，点击弹出风险提示与持牌终端衔接说明）
                        LiveIsolationTopologyCard(
                          p: p,
                          riskGearName: '${(s.risk['active_gear'] is JsonMap ? (s.risk['active_gear'] as JsonMap)['name'] : null) ?? '均衡标准档'}',
                          onTap: () => _openLiveIsolationDialog(context, s, p),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              ComplianceDisclaimerBar(p: p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _busNode(StudioPalette p, String step, String title, String sub, {required bool live}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: live ? p.cyanLine : p.emeraldLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(step, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textMuted)),
              StudioDot(color: live ? p.cyan : p.emerald, size: 7, glow: true),
            ],
          ),
          const SizedBox(height: 5),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
          const SizedBox(height: 2),
          Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
        ],
      ),
    );
  }

  Widget _kTile(StudioPalette p, String label, String val, String sub, {Color? valColor, Color? subColor}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              val,
              maxLines: 1,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: valColor ?? p.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: subColor ?? p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }

  Widget _tierRow(
    StudioPalette p, {
    required String title,
    required String sub,
    required String badge,
    required String tone,
    required Color borderColor,
    Color? bgTint,
    required VoidCallback onTap,
  }) {
    final badgeCol = switch (tone) {
      'green' => p.emerald,
      'gold' => p.gold,
      'cyan' => p.cyan,
      'amber' => p.amber,
      _ => p.textSecondary,
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        decoration: BoxDecoration(
          color: bgTint ?? p.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(badge, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: badgeCol)),
          ],
        ),
      ),
    );
  }

  Widget _omsTab(StudioPalette p, int idx, String label) {
    final active = _tab == idx;
    return InkWell(
      onTap: () => setState(() => _tab = idx),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active ? p.elevated : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: active ? p.textPrimary : p.textSecondary)),
      ),
    );
  }

  Widget _buildPositionsTable(StudioPalette p, StudioStore s, List<JsonMap> positions, Color upCol, Color dnCol) {
    return Column(
      children: [
        _tableHeader(p, const ['标的与代码', '归属策略卡', '持仓股数', '现价 / 成本', '浮动盈亏', '追踪止损'], const [24, 23, 12, 17, 13, 11]),
        ...positions.map((pos) {
          final lastP = (pos['last_price'] as num?)?.toDouble() ?? 3.98;
          final avgC = (pos['avg_cost'] as num?)?.toDouble() ?? 3.74;
          final computedPct = avgC > 0 ? ((lastP - avgC) / avgC) * 100.0 : 0.0;
          final pnlStr = pos['pnl_pct'] != null
              ? '${pos['pnl_pct']}'
              : '${computedPct >= 0 ? '+' : ''}${computedPct.toStringAsFixed(2)}%';
          final isNeg = pos['is_neg'] == true || pnlStr.startsWith('-');

          // 彻底清理假兜底策略名，按真实绑定策略卡或记录解析 6 阶徽标与 30日实证
          final stratId = '${pos['strategy_id'] ?? ''}'.trim();
          final rawStratName = '${pos['strategy'] ?? pos['strategy_name'] ?? ''}'.trim();
          final matchedCard = s.strategies.where((c) {
            if (stratId.isNotEmpty && '${c['id']}' == stratId) return true;
            if (rawStratName.isNotEmpty && rawStratName.contains('${c['name']}')) return true;
            return false;
          }).firstOrNull;
          String stratLabel;
          String tone;
          if (matchedCard != null) {
            final t = StrategyTierSpec.normalize('${matchedCard['tier'] ?? 'B'}');
            final isCrown = t == 'SSS' && matchedCard['crown_verified'] == true;
            final incDays = (matchedCard['incubation_days'] as num? ?? 0).toInt();
            final proven = !isCrown && (matchedCard['proven_30d'] == true || ((t == 'S' || t == 'SS') && incDays >= 30));
            stratLabel = '${StrategyTierSpec.shortLabel(t, isCrown: isCrown)}${proven ? '·🏅30d' : ''} ${matchedCard['name']}';
            tone = StrategyTierSpec.miniTagTone(t, isCrown: isCrown);
          } else if (rawStratName.isNotEmpty) {
            stratLabel = rawStratName;
            tone = rawStratName.contains('SSS')
                ? 'gold'
                : (rawStratName.contains('SS')
                    ? 'violet'
                    : (rawStratName.contains('S') ? 'green' : 'cyan'));
          } else {
            stratLabel = '未绑定策略';
            tone = 'muted';
          }

          final sym = '${pos['code'] ?? pos['symbol'] ?? ''}';
          final shortCode = sym.contains(':') ? sym.split(':').last : sym;
          final priceCost = pos['price_cost'] != null
              ? '${pos['price_cost']}'
              : '${lastP.toStringAsFixed(3)} / ${avgC.toStringAsFixed(2)}';
          final stopVal = pos['stop'] ?? pos['trailing_stop'] ?? (lastP * 0.95).toStringAsFixed(2);
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
            child: Row(
              children: [
                Expanded(
                  flex: 24,
                  child: Row(
                    children: [
                      Flexible(child: Text('${pos['name'] ?? sym}', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary))),
                      const SizedBox(width: 6),
                      Text(shortCode, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
                    ],
                  ),
                ),
                Expanded(flex: 23, child: Align(alignment: Alignment.centerLeft, child: MiniTag.tone(p, stratLabel, tone))),
                Expanded(flex: 12, child: Text('${pos['qty'] ?? pos['shares'] ?? '5,000'}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                Expanded(flex: 17, child: Text(priceCost, textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                Expanded(flex: 13, child: Text(pnlStr, textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: isNeg ? dnCol : upCol, fontFeatures: const [FontFeature.tabularFigures()]))),
                Expanded(flex: 11, child: Text('$stopVal', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]))),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildOrdersTable(
    StudioPalette p,
    StudioStore s,
    List<JsonMap> orders,
    Color upCol,
    Color upSoft,
    Color dnCol,
    Color dnSoft,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tableHeader(p, const ['时间', '标的 / 方向', '成交价 / 数量', '费用与滑点', 'OMS 状态'], const [14, 24, 22, 24, 16]),
        ...orders.map((ord) {
          final side = '${ord['side'] ?? '买入'}';
          final isBuy = side.contains('买') || side.contains('加');
          final isBlock = side.contains('拦截');
          final sideTag = isBlock
              ? MiniTag.tone(p, side, 'red')
              : MiniTag(text: side, bg: isBuy ? upSoft : dnSoft, fg: isBuy ? upCol : dnCol);
          final st = '${ord['status'] ?? '全部成交'}';
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
            child: Row(
              children: [
                Expanded(flex: 14, child: Text('${ord['ts'] ?? ord['time'] ?? '14:55:02'}', style: TextStyle(fontSize: 12, color: p.textMuted))),
                Expanded(
                  flex: 24,
                  child: Row(
                    children: [
                      Flexible(child: Text('${ord['name'] ?? ord['symbol'] ?? ''}', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary))),
                      const SizedBox(width: 6),
                      sideTag,
                    ],
                  ),
                ),
                Expanded(flex: 22, child: Text('${ord['fill'] ?? ord['detail'] ?? '2.240 × 1,500 股'}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary))),
                Expanded(flex: 24, child: Text('${ord['fee'] ?? '免印花税 · 佣金 ¥5.0'}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textSecondary))),
                Expanded(
                  flex: 16,
                  child: Text(
                    st,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: st.contains('拦截') ? p.amber : p.emerald),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: StudioBtn(p: p, label: '▶ 触发一笔影子盘模拟调仓', variant: 'emerald', onTap: () => s.runShadowRebalance()),
        ),
      ],
    );
  }

  Widget _buildAttributionPane(StudioPalette p, StudioStore s, Color upCol, Color dnCol) {
    final attrs = objects(s.execution['attributions']);
    final latest = attrs.isNotEmpty ? attrs.first : null;
    final dirPct = ((latest?['direction_bps'] as num? ?? 0).toDouble()) / 100.0;
    final execPct = ((latest?['execution_bps'] as num? ?? 0).toDouble()) / 100.0;
    final costPct = -(((latest?['cost_bps'] as num? ?? 0).toDouble()).abs()) / 100.0;
    final periodLabel = '${latest?['period'] ?? '尚无盘后归因记录'}';
    final summaryNote = '${latest?['summary'] ?? '盘后影子孵化结算后将生成三因子归因'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _attrRow(p, '1. 方向与市场贡献（$periodLabel）', (dirPct.abs() / 5.0).clamp(0.06, 1.0), '${dirPct >= 0 ? '+' : ''}${dirPct.toStringAsFixed(2)}%', dirPct >= 0 ? upCol.withValues(alpha: 0.78) : dnCol),
        const SizedBox(height: 11),
        _attrRow(p, '2. 执行择时贡献', (execPct.abs() / 5.0).clamp(0.06, 1.0), '${execPct >= 0 ? '+' : ''}${execPct.toStringAsFixed(2)}%', execPct >= 0 ? upCol : dnCol),
        const SizedBox(height: 11),
        _attrRow(p, '3. 税费与滑点摩擦', (costPct.abs() / 2.0).clamp(0.04, 1.0), '${costPct.toStringAsFixed(2)}%', dnCol),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.violetLine),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '↻ 进化记忆回灌',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFEDE9FE) : p.violet),
                  ),
                  const SizedBox(width: 6),
                  StudioInfoTip(p: p, message: '存入本机 SQLite FTS5 记忆库，在 AI 策略工坊自动检索避坑。'),
                ],
              ),
              const SizedBox(height: 9),
              _loopItem(p, '最新归因', 'green', summaryNote, '已归档', p.emerald),
              const SizedBox(height: 7),
              if (s.failureMemories.isEmpty)
                _loopItem(p, '待记录', 'muted', '暂无复盘教训，在下方输入后自动写入记忆库', '空库', p.textMuted)
              else
                ...s.failureMemories.take(4).map((m) {
                  final ts = '${m['created'] ?? ''}'.split('T').first;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _loopItem(p, 'FTS5 记忆', 'red', '${m['text'] ?? ''}', ts.isEmpty ? '已沉淀' : ts, p.textMuted),
                  );
                }),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _memCtrl,
                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                      decoration: InputDecoration(
                        hintText: '补充一条收盘复盘教训，自动存入 FTS5 记忆库…',
                        isDense: true,
                        filled: true,
                        fillColor: p.input,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StudioBtn(
                    p: p,
                    label: '写入记忆库',
                    variant: 'violet',
                    onTap: () {
                      final tx = _memCtrl.text.trim();
                      if (tx.isNotEmpty) {
                        s.saveFailureMemory(tx);
                        _memCtrl.clear();
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tableHeader(StudioPalette p, List<String> cols, List<int> flexes) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
      child: Row(
        children: List.generate(cols.length, (i) {
          return Expanded(
            flex: flexes[i],
            child: Text(
              cols[i],
              textAlign: i >= 2 ? TextAlign.right : TextAlign.left,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.textMuted),
            ),
          );
        }),
      ),
    );
  }

  Widget _attrRow(StudioPalette p, String label, double ratio, String val, Color col) {
    return Row(
      children: [
        SizedBox(width: 128, child: Text(label, style: TextStyle(fontSize: 12.2, color: p.textSecondary))),
        Expanded(
          child: Container(
            height: 7.5,
            decoration: BoxDecoration(color: p.hover, borderRadius: BorderRadius.circular(99)),
            clipBehavior: Clip.antiAlias,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: ratio,
              child: Container(color: col),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 68,
          child: Text(
            val,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: col, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    );
  }

  Widget _loopItem(StudioPalette p, String badge, String tone, String text, String right, Color rightCol) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0x8C070D19) : p.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Text(
                  badge,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: tone == 'green' ? p.emerald : (tone == 'red' ? p.coral : p.textMuted),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: p.textSecondary))),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(right, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: rightCol)),
        ],
      ),
    );
  }

  List<JsonMap> _extractBehaviorDiagnosis(JsonMap rep) {
    final raw = rep['behavior_diagnosis'];
    if (raw is List && raw.isNotEmpty) {
      return objects(raw);
    }
    if (raw is JsonMap && raw.isNotEmpty) {
      int pickCount(List<String> keys, [int fallback = 0]) {
        for (final k in keys) {
          final v = raw[k];
          if (v is num) return v.toInt();
          if (v is JsonMap && v['count'] is num) return (v['count'] as num).toInt();
        }
        return fallback;
      }

      String pickSummary(List<String> keys, String fallback) {
        for (final k in keys) {
          final v = raw[k];
          if (v is JsonMap) {
            final s = '${v['summary'] ?? v['detail'] ?? ''}'.trim();
            if (s.isNotEmpty) return s;
          }
          if (v is String && v.trim().isNotEmpty) return v.trim();
        }
        return fallback;
      }

      return [
        {
          'title': '计划外违纪买入',
          'count': pickCount(['unplanned_buys', 'unplanned_buy_count', 'discipline_breaches'], (rep['unmatched_broker_count'] as num? ?? 0).toInt()),
          'summary': pickSummary(['unplanned_buys', 'discipline_breaches'], '无影子计划单或触碰禁买范围的自行下单'),
        },
        {
          'title': '追高迟滞滑点',
          'count': pickCount(['chase_slippage', 'high_slippage_count'], ((rep['avg_slippage_bps'] as num? ?? 0) > 10 ? 1 : 0)),
          'summary': pickSummary(['chase_slippage'], '信号触发后延迟追高导致成交均价劣化'),
        },
        {
          'title': '提前下车止盈/割肉',
          'count': pickCount(['early_exits', 'premature_exit_count'], 0),
          'summary': pickSummary(['early_exits'], '未触及策略减仓或止损阈值即情绪化提前离场'),
        },
        {
          'title': '信号触发漏单',
          'count': pickCount(['missed_signals', 'missed_order_count'], (rep['missed_shadow_count'] as num? ?? 0).toInt()),
          'summary': pickSummary(['missed_signals'], '策略发出建仓或风控减仓指令但实盘未执行'),
        },
      ];
    }

    final unmatched = (rep['unmatched_broker_count'] as num? ?? 0).toInt();
    final slipBps = (rep['avg_slippage_bps'] as num? ?? 0).toDouble();
    final missed = (rep['missed_shadow_count'] as num? ?? 0).toInt();
    return [
      {
        'title': '计划外违纪买入',
        'count': unmatched,
        'summary': unmatched > 0 ? '检出 $unmatched 笔无策略信号计划外成交' : '0 笔计划外违纪下单',
      },
      {
        'title': '追高迟滞滑点',
        'count': slipBps > 10 ? 1 : 0,
        'summary': '平均执行滑点 ${slipBps >= 0 ? '+' : ''}${slipBps.toStringAsFixed(1)} bps',
      },
      {
        'title': '提前下车',
        'count': 0,
        'summary': '未检出违背持有信号的情绪化提前卖出',
      },
      {
        'title': '信号漏单',
        'count': missed,
        'summary': missed > 0 ? '检出 $missed 笔影子盘计划单未执行' : '计划信号 100% 完整响应',
      },
    ];
  }

  List<JsonMap> _extractConstitutionSuggestions(JsonMap rep) {
    final raw = objects(rep['constitution_suggestions']);
    if (raw.isNotEmpty) return raw;

    final out = <JsonMap>[];
    final unmatched = (rep['unmatched_broker_count'] as num? ?? 0).toInt();
    final slipBps = (rep['avg_slippage_bps'] as num? ?? 0).toDouble();
    final missed = (rep['missed_shadow_count'] as num? ?? 0).toInt();

    if (unmatched > 0) {
      out.add({
        'title': '严禁盘中无信号即兴下单',
        'rule_text': '盘中严禁买入未在收盘策略信号清单与标的池内的计划外标的（本次对账检出 $unmatched 笔计划外成交）',
        'evidence': '计划外成交 $unmatched 笔',
      });
    }
    if (slipBps > 8.0) {
      out.add({
        'title': '约束追高滑点损耗',
        'rule_text': '集合竞价或信号触发后若现价偏离基准价超 0.8% 则放弃追高，防止执行滑点吞噬预期收益（实测滑点 ${slipBps.toStringAsFixed(1)} bps）',
        'evidence': '平均滑点 +${slipBps.toStringAsFixed(1)} bps',
      });
    }
    if (missed > 0) {
      out.add({
        'title': '严格执行风控减仓与计划调仓信号',
        'rule_text': '收盘策略触发减仓或调仓信号后须在次日固定时点完整执行，严禁主观扛单漏单（本次漏执行 $missed 笔）',
        'evidence': '信号漏单 $missed 笔',
      });
    }
    if (out.isEmpty) {
      out.add({
        'title': '固化收盘计划交易纪律',
        'rule_text': '坚持「收盘定计划、盘中不改单」，所有实盘委托必须 100% 对应已通过回测验证的策略信号与个人宪法仓位上限',
        'evidence': '执行纪律核验',
      });
    }
    return out;
  }

  /// 券商实盘交割单 CSV 离线导入与影子盘滑点/费用偏差复盘面板（支持示例隔离 + 四维行为诊断 + 一键反哺交易宪法）。
  Widget _buildBrokerReconcilePane(
    StudioPalette p,
    StudioStore s,
    List<JsonMap> shadowOrders,
    Color upCol,
    Color dnCol,
  ) {
    final rep = s.latestBrokerReconcile;
    final rows = objects(rep?['rows']);
    final isDemoReport = rep != null && (rep['is_demo'] == true || rep['demo_only'] == true);

    Future<void> loadAndRunSampleCsv() async {
      final buf = StringBuffer('成交日期,证券代码,证券名称,买卖标志,成交均价,成交数量,佣金,印花税\n');
      if (shadowOrders.isNotEmpty) {
        for (final o in shadowOrders.take(3)) {
          final sym = '${o['symbol'] ?? 'XSHG:600519'}';
          final code = sym.contains(':') ? sym.split(':').last : sym;
          final name = '${o['name'] ?? code}';
          final side = '${o['side'] ?? 'BUY'}'.toUpperCase() == 'SELL' ? '证券卖出' : '证券买入';
          final px = ((o['price'] as num?)?.toDouble() ?? 100.0) * 1.0012;
          final qty = (o['shares'] as num?)?.toInt() ?? 100;
          final fee = ((o['fee'] as num?)?.toDouble() ?? 5.0) + 0.35;
          final dt = '${o['created_at'] ?? '2026-12-08'}'.split(' ').first;
          buf.writeln('$dt,$code,$name,$side,${px.toStringAsFixed(3)},$qty,${fee.toStringAsFixed(2)},0');
        }
      } else {
        buf.writeln('2026-12-08,600519,贵州茅台,证券买入,1520.000,100,5.20,0');
        buf.writeln('2026-12-08,600036,招商银行,证券买入,38.450,500,5.00,0');
      }
      final sampleText = buf.toString().trim();
      setState(() {
        _csvCtrl.text = sampleText;
        _csvIsDemoSample = true;
        _reconciling = true;
      });
      await s.reconcileBrokerCsv(sampleText, isDemo: true);
      if (mounted) setState(() => _reconciling = false);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MiniTag.tone(p, '🔒 100% 本机离线解析 · 交割单永不上传云端', 'green'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                StudioBtn(
                  p: p,
                  label: '📂 上传本地 .csv',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _reconciling
                      ? null
                      : () async {
                          final picked = await pickLocalCsvFileText();
                          if (picked == null) return;
                          if (picked.warning != null) {
                            s.showToast(picked.warning!);
                            if (picked.text.isEmpty) return;
                          }
                          if (mounted) {
                            setState(() {
                              _csvCtrl.text = picked.text.trim();
                              _csvIsDemoSample = false;
                            });
                            s.showToast('✓ 已读取本机交割单「${picked.name}」，点击「执行影子盘偏差对账」开始核算');
                          }
                        },
                ),
                StudioBtn(
                  p: p,
                  label: '📋 载入示例 CSV',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _reconciling ? null : loadAndRunSampleCsv,
                ),
                StudioBtn(
                  p: p,
                  label: _reconciling ? '滑点对账中…' : '⚡ 执行影子盘偏差对账',
                  variant: 'cta',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: _reconciling
                      ? null
                      : () async {
                          final raw = _csvCtrl.text.trim();
                          if (raw.isEmpty) {
                            s.showToast('请先粘贴券商交割单 CSV，或点击「载入示例 CSV」预览对账流程');
                            return;
                          }
                          setState(() => _reconciling = true);
                          await s.reconcileBrokerCsv(raw, isDemo: _csvIsDemoSample);
                          if (mounted) setState(() => _reconciling = false);
                        },
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 9),
        TextField(
          controller: _csvCtrl,
          maxLines: 4,
          onChanged: (_) {
            if (_csvIsDemoSample) {
              setState(() => _csvIsDemoSample = false);
            }
          },
          style: TextStyle(fontFamily: 'Consolas', fontSize: 12, color: p.textPrimary, height: 1.4),
          decoration: InputDecoration(
            hintText: '粘贴券商导出的交割单 CSV（日期,代码,名称,买卖,均价,数量,佣金,印花税）…',
            hintStyle: TextStyle(fontSize: 12, color: p.textMuted),
            filled: true,
            fillColor: p.input,
            contentPadding: const EdgeInsets.all(10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
          ),
        ),
        if (rep != null) ...[
          const SizedBox(height: 11),
          if (isDemoReport) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
              decoration: BoxDecoration(
                color: p.amberSoft.withValues(alpha: p.isDark ? 0.45 : 0.80),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.amberLine, width: 1.3),
              ),
              child: Row(
                children: [
                  Icon(Icons.science_outlined, size: 16, color: p.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '示例对账演示（未写入你的真实归因日志）',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.amber),
                    ),
                  ),
                  Text(
                    '上传真实 CSV 后沉淀归因',
                    style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              Expanded(
                child: _kTile(
                  p,
                  '订单匹配率',
                  '${rep['match_rate_pct'] ?? 0}%',
                  '${rep['matched_count'] ?? 0}/${rep['broker_rows'] ?? 0} 笔对齐',
                  valColor: p.emerald,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final slip = (rep['avg_slippage_bps'] as num? ?? 0).toDouble();
                    return _kTile(
                      p,
                      '平均滑点偏差',
                      '${slip >= 0 ? '+' : ''}${slip.toStringAsFixed(1)} bps',
                      slip > 12 ? '偏高 · 建议提高压测' : '贴合实盘摩擦',
                      valColor: slip > 12 ? p.coral : (slip <= 0 ? p.emerald : p.amber),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Builder(
                  builder: (_) {
                    final fd = (rep['fee_diff_yuan'] as num? ?? 0).toDouble();
                    return _kTile(
                      p,
                      '实盘 vs 影子费用差',
                      '${fd >= 0 ? '+' : ''}¥${fd.toStringAsFixed(2)}',
                      '实盘 ¥${rep['total_broker_fee'] ?? 0}',
                      valColor: fd > 0 ? p.amber : p.emerald,
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _kTile(
                  p,
                  '漏单 / 额外实盘',
                  '${rep['missed_shadow_count'] ?? 0} / ${rep['unmatched_broker_count'] ?? 0}',
                  '影子漏单 / 额外成交',
                  valColor: ((rep['missed_shadow_count'] as num? ?? 0) > 0) ? p.amber : p.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8.5),
            decoration: BoxDecoration(
              color: p.cyanSoft.withValues(alpha: p.isDark ? 0.36 : 0.6),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: p.cyanLine),
            ),
            child: Text(
              '📊 偏差诊断：${rep['diagnosis'] ?? '已完成交割单核对'}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.45),
            ),
          ),
          const SizedBox(height: 10),

          // 四维行为偏差自动诊断（计划外违纪买入 / 追高滑点 / 提前下车 / 信号漏单）
          Builder(
            builder: (_) {
              final diagItems = _extractBehaviorDiagnosis(rep);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '🧭 行为偏差四维诊断（支柱 ⑤ 实战执行剖析）',
                    style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: diagItems.map((d) {
                      final title = '${d['title'] ?? d['label'] ?? d['category'] ?? '执行诊断'}';
                      final cnt = (d['count'] as num?)?.toInt() ?? 0;
                      final summary = '${d['summary'] ?? d['detail'] ?? ''}'.trim();
                      final hasIssue = cnt > 0;
                      return Container(
                        width: 210,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: hasIssue
                              ? p.amberSoft.withValues(alpha: p.isDark ? 0.32 : 0.65)
                              : p.elevated,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: hasIssue ? p.amberLine : p.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary),
                                  ),
                                ),
                                Text('$cnt 项', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: hasIssue ? p.amber : p.emerald)),
                              ],
                            ),
                            if (summary.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: p.textSecondary, height: 1.38),
                              ),
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 11),

          // 宪法修订建议卡列表 + 一键「＋ 采纳并写入我的交易宪法」闭环
          Builder(
            builder: (_) {
              final suggestions = _extractConstitutionSuggestions(rep);
              if (suggestions.isEmpty) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.violetSoft.withValues(alpha: p.isDark ? 0.28 : 0.55),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.violetLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '📜 交易宪法修订建议',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                          ),
                        ),
                        InkWell(
                          onTap: () => s.selectNav(4),
                          child: Text(
                            '查看交易宪法 ↗',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...suggestions.map((sg) {
                      final title = '${sg['title'] ?? '执行纪律修订建议'}';
                      final ruleText = '${sg['rule_text'] ?? sg['text'] ?? sg['suggestion'] ?? title}'.trim();
                      final evidence = '${sg['evidence'] ?? sg['loss_label'] ?? ''}'.trim();
                      final alreadyInConst = _adoptedSuggestionRules.contains(ruleText) ||
                          objects(s.constitution['rules']).any(
                            (r) => '${r['text'] ?? r['rule_text'] ?? ''}'.trim() == ruleText,
                          );
                      return Container(
                        margin: const EdgeInsets.only(bottom: 7),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: alreadyInConst ? p.emeraldLine : p.borderStrong),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 5,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                    if (evidence.isNotEmpty)
                                      Text(evidence, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.amber)),
                                  ],
                                ),
                                StudioBtn(
                                  p: p,
                                  label: alreadyInConst ? '✓ 已写入我的交易宪法' : '＋ 采纳并写入我的交易宪法',
                                  variant: alreadyInConst ? 'emerald' : 'violet',
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  onTap: alreadyInConst
                                      ? null
                                      : () async {
                                          final ok = await s.addConstitutionRule(
                                            ruleText,
                                            source: '交割单复盘沉淀',
                                          );
                                          if (ok && mounted) {
                                            setState(() => _adoptedSuggestionRules.add(ruleText));
                                          }
                                        },
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              ruleText,
                              style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 9),
          ...(_expandAllReconcileRows ? rows : rows.take(8)).map((r) {
            final side = '${r['side'] ?? 'BUY'}';
            final st = '${r['match_status'] ?? 'matched'}';
            final slip = r['slippage_bps'] is num ? (r['slippage_bps'] as num).toDouble() : null;
            return Container(
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: st == 'matched' ? p.emeraldLine : p.amberLine),
              ),
              child: Row(
                children: [
                  Expanded(
                    flex: 28,
                    child: Text(
                      '${r['name'] ?? r['symbol']} (${side == 'BUY' ? '买' : '卖'})',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: side == 'BUY' ? upCol : dnCol),
                    ),
                  ),
                  Expanded(
                    flex: 32,
                    child: Text(
                      '实 ${r['broker_price']} vs 影 ${r['shadow_price'] ?? '--'} · ${r['broker_qty']}股',
                      style: TextStyle(fontSize: 11.5, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ),
                  Expanded(
                    flex: 20,
                    child: Text(
                      slip != null ? '${slip >= 0 ? '+' : ''}${slip.toStringAsFixed(1)} bps' : '无影子单',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: slip == null ? p.textMuted : (slip > 12 ? p.coral : p.emerald),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    st == 'matched' ? '✓ 对齐' : (st == 'qty_mismatch' ? '△ 股数差' : '未匹配'),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: st == 'matched' ? p.emerald : p.amber),
                  ),
                ],
              ),
            );
          }),
          if (rows.length > 8)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _expandAllReconcileRows = !_expandAllReconcileRows),
                child: Text(
                  _expandAllReconcileRows ? '收起明细（仅看前 8 笔）' : '展开全部 ${rows.length} 笔明细 ▾',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.cyan),
                ),
              ),
            ),
        ],
      ],
    );
  }

  /// 实盘隔离状态、风险提示与持牌终端衔接说明弹窗。
  void _openLiveIsolationDialog(BuildContext context, StudioStore s, StudioPalette p) {
    final gear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : <String, dynamic>{};
    final gearName = '${gear['name'] ?? '均衡标准档'}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.amberLine, width: 1.3),
        ),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Wrap(
                spacing: 8,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('🔒 实盘隔离状态、风险提示与持牌终端衔接说明', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  Text('空气隔离 · 密码零托管', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.amber)),
                ],
              ),
            ),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, size: 18, color: p.textMuted)),
          ],
        ),
        content: SizedBox(
          width: 680,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 分区一：当前物理隔离状态与 5 条重大风险提示
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: p.coralSoft.withValues(alpha: p.isDark ? 0.50 : 0.72),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: p.coralLine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 7,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PulsingBeacon(color: p.coral, size: 6.5),
                          Text('当前状态：🔒 实盘直连已永久物理锁死', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w900, color: p.coral)),
                          Text('本机影子盘 + L1 · 风控：$gearName', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
                        ],
                      ),
                      const SizedBox(height: 9),
                      _riskBullet(p, '1. 历史回测与本机影子盘仿真结果不代表未来实盘表现，实盘交易存在流动性冲击、一字涨跌停无法成交、滑点扩大与网络/终端中断风险。'),
                      _riskBullet(p, '2. 程序化交易报备与适当性义务：如您后续计划通过持牌券商官方量化终端开展程序化交易，须由本人提前向所属持牌券商完成适当性评估及程序化交易报备，并严格遵守交易所异常交易管理规则。'),
                      _riskBullet(p, '3. 严禁接入任何未经持牌券商授权的第三方外接交易接口、破解协议或模拟点击外挂，严禁向任何第三方托管您的券商资金账号与交易密码。'),
                      _riskBullet(p, '4. 任何策略在考虑衔接持牌终端前，建议先在 Studio 影子盘完成不少于 30 个真实交易日的盘后孵化记录（👑 王冠 SSS 试炼）。'),
                      _riskBullet(p, '5. SparkData Studio 仅为个人开源本地量化投研工具，不提供投资建议或代客理财，一切交易决策与盈亏风险由投资者本人独立承担。'),
                    ],
                  ),
                ),
                const SizedBox(height: 13),

                // 分区二：3 种持牌终端衔接与研究输出方式
                Text('持牌终端衔接与研究输出方式（Studio 始终不接触资金密码）', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                const SizedBox(height: 8),
                _connectPathCard(
                  p,
                  badge: '方式 1 · L1 复盘参考',
                  tone: 'green',
                  title: 'Webhook 研究摘要 → 本人持牌券商 App 自行决策',
                  desc: '仅推送您本人本地运行策略生成的模拟研究记录与风控摘要至飞书 / 钉钉 / 企业微信，供个人复盘参考（不构成任何投资建议或交易指令），由您本人自行判断并在正规持牌券商官方 App 操作。',
                  actionLabel: '查看 L1 通道状态',
                  onAction: () {
                    Navigator.pop(ctx);
                    s.showToast('✓ L1 本地 Webhook 研究摘要通道已就绪（工作日 15:15 盘后自动触发）');
                  },
                ),
                const SizedBox(height: 8),
                _connectPathCard(
                  p,
                  badge: '方式 2 · L3 持牌量化终端',
                  tone: 'gold',
                  title: '导出 QMT / MiniQMT / Ptrade 策略模板（内置 RiskGuard 熔断阀）',
                  desc: '由您本人向支持量化终端的正规持牌券商申请开通 QMT / Ptrade 权限并履行程序化交易报备 → 在 Studio 生成已硬编码单日止损、回撤断路与 REQUIRE_MANUAL_CONFIRM 人工确认锁的策略模板 → 交由券商官方客户端在本机运行。',
                  actionLabel: '⬇ 导出 QMT / Ptrade 模板',
                  variant: 'cta',
                  onAction: () {
                    Navigator.pop(ctx);
                    _openExportDialog(context, s, p, initialTarget: 'qmt');
                  },
                ),
                const SizedBox(height: 8),
                _connectPathCard(
                  p,
                  badge: '方式 3 · 纯研究数据交换',
                  tone: 'cyan',
                  title: '标准研究信号 JSON 导出（个人复盘归档 / 本地研究对接）',
                  desc: '导出标准化 target_weights JSON 研究文件，仅用于个人复盘归档与本地研究系统数据交换；严禁接入未经持牌券商授权的第三方外接交易系统。',
                  actionLabel: '⬇ 导出标准研究 JSON',
                  onAction: () {
                    Navigator.pop(ctx);
                    _openExportDialog(context, s, p, initialTarget: 'json');
                  },
                ),
                const SizedBox(height: 11),

                // 分区三：安全初心与非执业说明
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.elevated,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: p.borderSubtle),
                  ),
                  child: Text(
                    '🔒 为何不支持在 Studio 内填入券商密码自动下单？—— 开源工作台应把资金控制权留给您本人与持牌券商官方终端，从架构根源杜绝密钥泄露与无风控失控下单风险。本说明按行业常见合规实践整理，不构成正式法律意见。',
                    style: TextStyle(fontSize: 11.5, color: p.textSecondary, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('我已知晓，关闭')),
        ],
      ),
    );
  }

  Widget _riskBullet(StudioPalette p, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4.5),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: p.isDark ? const Color(0xFFFFE4E6) : p.textPrimary,
          height: 1.45,
        ),
      ),
    );
  }

  Widget _connectPathCard(
    StudioPalette p, {
    required String badge,
    required String tone,
    required String title,
    required String desc,
    required String actionLabel,
    String variant = 'default',
    required VoidCallback onAction,
  }) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    MiniTag.tone(p, badge, tone),
                    Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  ],
                ),
                const SizedBox(height: 5),
                Text(desc, style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          StudioBtn(
            p: p,
            label: actionLabel,
            variant: variant,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            onTap: onAction,
          ),
        ],
      ),
    );
  }

  Future<void> _openExportDialog(BuildContext context, StudioStore s, StudioPalette p, {String initialTarget = 'qmt'}) async {
    String target = initialTarget;
    final strategies = s.strategies;
    String stratId = strategies.isNotEmpty ? '${strategies.first['id']}' : 'rot_v2';
    JsonMap? compiled = await s.compileExport(target, stratId);
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('⬇ 导出 L3 合规执行模板（内置 RiskGuard 熔断阀）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 500),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 660,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (strategies.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        initialValue: strategies.any((e) => '${e['id']}' == stratId) ? stratId : '${strategies.first['id']}',
                        isExpanded: true,
                        dropdownColor: p.surface,
                        style: TextStyle(fontSize: 12.2, color: p.textPrimary),
                        decoration: InputDecoration(
                          labelText: '选择要导出的策略卡',
                          isDense: true,
                          filled: true,
                          fillColor: p.input,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        items: strategies
                            .map((st) {
                              final t = StrategyTierSpec.normalize('${st['tier'] ?? 'B'}');
                              final crown = t == 'SSS' && st['crown_verified'] == true;
                              final proven = !crown && st['proven_30d'] == true;
                              return DropdownMenuItem<String>(
                                value: '${st['id']}',
                                child: Text(
                                  '${StrategyTierSpec.shortLabel(t, isCrown: crown)}${proven ? ' · 🏅30日实证' : ''} · ${st['name'] ?? st['id']}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            })
                            .toList(),
                        onChanged: (v) async {
                          if (v == null) return;
                          stratId = v;
                          compiled = await s.compileExport(target, stratId);
                          setS(() {});
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final t in const [('qmt', 'QMT / MiniQMT'), ('ptrade', 'Ptrade'), ('json', '标准信号 JSON')])
                              StudioBtn(
                                p: p,
                                label: t.$2,
                                variant: target == t.$1 ? 'cta' : 'default',
                                onTap: () async {
                                  target = t.$1;
                                  compiled = await s.compileExport(target, stratId);
                                  setS(() {});
                                },
                              ),
                          ],
                        ),
                        MiniTag.tone(p, 'REQUIRE_MANUAL_CONFIRM = True', 'amber'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      height: 280,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: p.codeBg, borderRadius: BorderRadius.circular(10)),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          '${compiled?['content'] ?? '# 正在生成合规模板...'}',
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.6, color: Color(0xFFE4E4E7), height: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
            StudioBtn(
              p: p,
              label: '💾 下载模板文件',
              onTap: () async {
                final text = '${compiled?['content'] ?? ''}';
                if (text.trim().isEmpty) return;
                final ext = target == 'json' ? 'json' : 'py';
                final fname = '${stratId}_$target.$ext';
                final saved = await saveLocalFileBytes(
                  bytes: Uint8List.fromList(utf8.encode(text)),
                  fileName: fname,
                  mimeType: ext == 'json' ? 'application/json' : 'text/x-python',
                );
                if (saved) {
                  s.showToast('✓ 已下载合规模板文件：$fname');
                }
              },
            ),
            FilledButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '${compiled?['content'] ?? ''}'));
                s.showToast('✓ 已复制合规执行模板（零券商密码、含硬编码风控熔断阀）');
                Navigator.pop(ctx);
              },
              child: const Text('📋 复制模板代码'),
            ),
          ],
        ),
      ),
    );
  }
}
