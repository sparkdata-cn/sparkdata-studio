import 'package:flutter/material.dart';
import '../api.dart';
import '../pages/ai_lab_page.dart';
import '../pages/community_cards_page.dart';
import '../pages/data_hub_page.dart';
import '../pages/execution_ledger_page.dart';
import '../pages/overview_page.dart';
import '../pages/research_dept_page.dart';
import '../pages/risk_center_page.dart';
import '../pages/settings_page.dart';
import '../pages/strategy_library_page.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import 'oauth_upgrade_dialogs.dart';
import 'studio_fx.dart';

/// SparkData Studio 统一壳层（9 页侧栏导航 + 顶栏全局控制 + 账号 OAuth 胶囊 + 双主题规范）：
/// - 左侧 228px「6+1 导航 + 底部设置」（层级清爽、现代无衬线徽标、当前区克制高亮 + 左侧 3px 蓝条）
/// - 顶部 52px 全局控制栏：按当前功能区呈现专属左侧状态胶囊 + 右侧账号胶囊、「深空蓝/暖纸浅」「红涨绿跌/绿涨红跌」与页面主动作按钮
class StudioShell extends StatefulWidget {
  final StudioStore store;

  const StudioShell({super.key, required this.store});

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.store.onAppWindowFocused();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = StudioPalette.of(s.isDark);

    if (s.systemShutdownCompleted) {
      return _buildShutdownCompletedScreen(p);
    }

    final modules = objects(s.dataHub['modules']);
    final enabledCount = modules.where((m) => m['enabled'] == true).length;
    final litCount = modules.isEmpty ? 1 : enabledCount;
    final totalMod = modules.isEmpty ? 8 : modules.length;
    final dsHealth = s.datasourceHealth;
    final dsStatus = s.datasourceStatus;
    final unlockedMod = (dsHealth['unlocked_count'] as num?)?.toInt() ?? 1;
    final stratSum = s.strategySummaryBadge;

    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        children: [
          Row(
            children: [
              // ==================== 左侧 238px 统一 6+1 导航栏 ====================
              Container(
                width: 238,
                decoration: BoxDecoration(
                  color: p.sidebar,
                  border: Border(right: BorderSide(color: p.borderSubtle)),
                ),
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 品牌锚点（14.8px 粗体居顶）
                    Container(
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 14),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              gradient: p.isDark
                                  ? null
                                  : const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [Color(0xFF2C63BC), Color(0xFF204E9A)],
                                    ),
                              color: p.isDark ? p.ctaBg : null,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: p.isDark
                                  ? null
                                  : const [BoxShadow(color: Color(0x552456A6), blurRadius: 10, offset: Offset(0, 3))],
                            ),
                            alignment: Alignment.center,
                            child: Text('SD', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.ctaText)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'SparkData Studio',
                                  style: TextStyle(fontSize: 14.8, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.2),
                                ),
                                Text('个人开源 AI 量化工作台', style: TextStyle(fontSize: 11, color: p.textMuted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 主导航区：四阶段工作流分组（支持窄高度平滑滚动，杜绝 800px 视口垂直溢出）
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _navStageHeader(p, '① 投研与数据', first: true),
                            _navItem(
                              p,
                              s,
                              0,
                              '◈',
                              '总控台',
                              trailing: PulsingBeacon(
                                color: s.activeStrategiesCount > 0 ? p.emerald : p.textMuted,
                                size: 7,
                                active: s.activeNav == 0 && s.activeStrategiesCount > 0,
                              ),
                            ),
                            _navItem(p, s, 6, '🔬', '个股深度投研', badge: '选标研判', tone: 'cyan'),
                            _navItem(
                              p,
                              s,
                              1,
                              '⇶',
                              '数据枢纽',
                              badge: s.dataHubState == 'running'
                                  ? '运行'
                                  : (dsStatus == 'red'
                                      ? '故障'
                                      : (dsStatus == 'green' ? '$unlockedMod/$totalMod 全通' : '$unlockedMod/$totalMod 开通')),
                              tone: s.dataHubState == 'running'
                                  ? 'green'
                                  : (dsStatus == 'red' ? 'red' : (dsStatus == 'green' ? 'green' : 'amber')),
                            ),

                            _navStageHeader(p, '② 策略与验证'),
                            _navItem(p, s, 2, '◎', 'AI 策略工坊', badge: '证据闯关', tone: 'violet'),
                            _navItem(p, s, 3, '✦', '策略资产库', badge: stratSum.text, tone: stratSum.tone),
                            _navItem(
                              p,
                              s,
                              8,
                              '🌐',
                              '社区配方库',
                              badge: s.communityCards.isEmpty ? '0卡' : '开源·${s.communityCards.length}卡',
                              tone: 'cyan',
                            ),

                            _navStageHeader(p, '③ 宪法与复盘'),
                            _navItem(
                              p,
                              s,
                              4,
                              '❖',
                              '交易宪法与风控',
                              badge: _circuitLevel(s),
                              tone: _circuitLevel(s) == 'L0' ? 'green' : 'red',
                            ),
                            _navItem(
                              p,
                              s,
                              5,
                              '⚡',
                              '影子账本与复盘',
                              badge: '影子盘',
                              tone: s.activeNav == 5 ? 'cyan' : 'muted',
                            ),
                          ],
                        ),
                      ),
                    ),

                    // 底部固定「④ 系统配置」与单一电源图标「完全关闭系统」
                    Container(
                      padding: const EdgeInsets.only(top: 9),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(6, 0, 6, 5),
                            child: Text(
                              '④ 系统配置',
                              style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: p.textMuted),
                            ),
                          ),
                          _settingsFootItem(p, s),
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            child: Row(
                              children: [
                                StudioDot(color: p.emerald, size: 7, glow: true),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '${Uri.base.host.isNotEmpty ? (Uri.base.hasPort ? '${Uri.base.host}:${Uri.base.port}' : Uri.base.host) : '127.0.0.1:8787'} · 本地优先',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: p.textMuted),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          _ShutdownFootButton(
                            p: p,
                            shuttingDown: s.systemShuttingDown,
                            onTap: () => _confirmShutdownDialog(context, p, s),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // ==================== 右侧主舞台 ====================
              Expanded(
                child: Column(
                  children: [
                    // 顶栏 52px（各页专属左右控件 + 全局主题与涨跌色胶囊）
                    Container(
                      height: 52,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: p.isDark ? const Color(0xEB070D19) : const Color(0xF0FAF8F3),
                        border: Border(bottom: BorderSide(color: p.borderSubtle)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 48,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(children: _buildTopbarLeft(p, s, litCount, totalMod, unlockedMod, dsStatus, dsHealth)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            flex: 52,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                // SparkData 账号 OAuth / 权限状态胶囊
                                _buildTopbarAccountPill(p, s, unlockedMod, totalMod),
                                const SizedBox(width: 7),
                                // 全局深/浅主题切换胶囊
                                _segContainer(
                                  p,
                                  children: [
                                    _segOpt(p, '☾ 深空蓝', s.isDark, () => s.setTheme(true)),
                                    _segOpt(p, '☀ 暖纸浅', !s.isDark, () => s.setTheme(false)),
                                  ],
                                ),
                                if (_showPnlToggle(s.activeNav)) ...[
                                  const SizedBox(width: 7),
                                  _segContainer(
                                    p,
                                    children: [
                                      _segOpt(
                                        p,
                                        '红涨绿跌',
                                        !s.pnlIntl,
                                        () => s.setPnlScheme(false),
                                        dotColor: p.isDark ? const Color(0xFFFB7185) : const Color(0xFFB3372C),
                                      ),
                                      _segOpt(
                                        p,
                                        '绿涨红跌',
                                        s.pnlIntl,
                                        () => s.setPnlScheme(true),
                                        dotColor: p.isDark ? const Color(0xFF34D399) : const Color(0xFF187648),
                                      ),
                                    ],
                                  ),
                                ],
                                ..._buildTopbarRightActions(context, p, s),
                              ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 当前功能区主内容
                    Expanded(
                      child: s.loading
                          ? Center(child: CircularProgressIndicator(color: p.brandAccent))
                          : _buildPage(s, p),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // 右下角持久化提示通知栈（精致多行卡片，停留直至用户点击「好的」或「×」手动关闭）
          if (s.notices.isNotEmpty)
            Positioned(
              right: 22,
              bottom: 18,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 320, maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (s.notices.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: s.clearNotices,
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4.5),
                              decoration: BoxDecoration(
                                color: p.isDark ? const Color(0xEB0E1729) : const Color(0xF5FFFDF9),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: p.borderStrong),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: p.isDark ? 0.35 : 0.10),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Text(
                                '清空全部 ${s.notices.length} 条提示',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textSecondary),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ...s.notices.map(
                      (n) => Padding(
                        key: ValueKey('studio_notice_${n.id}'),
                        padding: const EdgeInsets.only(top: 8),
                        child: _buildPersistentNoticeCard(p, s, n),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 全局「登录 / 开通模块 / 升级配额 → 买完原地续跑」统一弹窗与 OAuth 授权确认浮层
          if (s.activeUpgradePrompt != null && !s.oauthDialogOpen)
            UpgradeEntitlementModalOverlay(store: s, p: p),
          if (s.oauthDialogOpen)
            OAuthLoginModalOverlay(store: s, p: p),
        ],
      ),
    );
  }

  Widget _buildPersistentNoticeCard(StudioPalette p, StudioStore s, StudioNotice n) {
    final (accent, softBg, borderCol, iconData) = switch (n.tone) {
      'error' => (p.coral, p.coralSoft, p.coralLine, Icons.error_outline_rounded),
      'warning' => (p.amber, p.amberSoft, p.amberLine, Icons.info_outline_rounded),
      'success' => (p.emerald, p.emeraldSoft, p.emeraldLine, Icons.check_circle_outline_rounded),
      _ => (p.brandAccent, p.cyanSoft, p.cyanLine, Icons.notifications_none_rounded),
    };

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 190),
      curve: Curves.easeOutCubic,
      tween: Tween(begin: 0.0, end: 1.0),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: child),
      ),
      child: Material(
        color: Colors.transparent,
        child: Container(
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0xFA101B30) : const Color(0xFCFFFDF9),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: borderCol, width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: p.isDark ? 0.50 : 0.14),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 左侧语义色条
                  Container(width: 4, color: accent),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(13, 11, 12, 11),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 顶部标题栏：图标 + 分类标题 + 时间戳 + 右上角 × 关闭按钮
                          Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: softBg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: borderCol),
                                ),
                                child: Icon(iconData, size: 14, color: accent),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  n.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.6,
                                    fontWeight: FontWeight.w800,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                n.timeLabel,
                                style: TextStyle(
                                  fontSize: 10.6,
                                  color: p.textMuted,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Tooltip(
                                message: '关闭提示',
                                child: InkWell(
                                  onTap: () => s.dismissNotice(n.id),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Icon(Icons.close_rounded, size: 16, color: p.textSecondary),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          // 正文内容（支持多行清晰排版与选中复制）
                          SelectableText(
                            n.message,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: p.textPrimary,
                              height: 1.52,
                            ),
                          ),
                          const SizedBox(height: 10),
                          // 底部操作栏：留存提示 + 「好的」确认关闭按钮
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '阅读后可手动关闭',
                                style: TextStyle(fontSize: 10.5, color: p.textMuted),
                              ),
                              InkWell(
                                onTap: () => s.dismissNotice(n.id),
                                borderRadius: BorderRadius.circular(7),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: softBg,
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(color: borderCol),
                                  ),
                                  child: Text(
                                    '好的',
                                    style: TextStyle(
                                      fontSize: 11.8,
                                      fontWeight: FontWeight.w800,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _showPnlToggle(int nav) => nav == 0 || nav == 3 || nav == 5 || nav == 6;

  String _circuitLevel(StudioStore s) {
    final dd = ((s.risk['drawdown_pct'] as num? ?? s.overview['drawdown_pct'] as num? ?? 0.0).toDouble()).abs();
    final gear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : const <String, dynamic>{};
    final l1 = (gear['l1_dd_pct'] as num? ?? -5).abs().toDouble();
    final l2 = (gear['l2_dd_pct'] as num? ?? -8).abs().toDouble();
    final l3 = (gear['l3_dd_pct'] as num? ?? -12).abs().toDouble();
    if (dd >= l3) return 'L3';
    if (dd >= l2) return 'L2';
    if (dd >= l1) return 'L1';
    return 'L0';
  }

  List<Widget> _buildTopbarLeft(
    StudioPalette p,
    StudioStore s,
    int litCount,
    int totalMod,
    int unlockedMod,
    String dsStatus,
    JsonMap dsHealth,
  ) {
    final cbLv = _circuitLevel(s);
    final activeProfile = s.marketProfiles.where((m) => m['active'] == true).firstOrNull;
    final activeProfileName = '${activeProfile?['name'] ?? '中国市场 · ETF与股票'}';
    final dsDotCol = dsStatus == 'green' ? p.emerald : (dsStatus == 'red' ? p.coral : p.amber);
    final dsPillTone = dsStatus == 'green' ? 'live' : (dsStatus == 'red' ? 'coral' : 'amber');
    final marketPill = PopupMenuButton<String>(
      tooltip: '切换当前生效市场规则 Profile',
      color: p.surface,
      onSelected: (val) {
        if (val == '__settings__') {
          s.selectNav(7);
        } else {
          s.activateMarketProfile(val);
        }
      },
      itemBuilder: (_) => [
        ...s.marketProfiles.map((mp) {
          final isAct = mp['active'] == true;
          return PopupMenuItem<String>(
            value: '${mp['id']}',
            child: Row(
              children: [
                Icon(isAct ? Icons.check_circle_rounded : Icons.circle_outlined, size: 15, color: isAct ? p.emerald : p.textMuted),
                const SizedBox(width: 8),
                Expanded(child: Text('${mp['name']}', style: TextStyle(fontSize: 12.2, color: p.textPrimary, fontWeight: isAct ? FontWeight.w700 : FontWeight.w500))),
              ],
            ),
          );
        }),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: '__settings__',
          child: Text('⚙ 管理市场规则 Profile…', style: TextStyle(fontSize: 12, color: p.brandAccent, fontWeight: FontWeight.w600)),
        ),
      ],
      child: _topPill(p, prefix: '市场规则：', strong: '$activeProfileName ▾', tone: 'default'),
    );
    switch (s.activeNav) {
      case 0:
        final actCnt = s.activeStrategiesCount;
        final shadowLabel = actCnt > 0 ? '影子盘就绪 · $actCnt 卡启用' : '影子盘待命 · 0 活跃卡';
        return [
          _topPill(
            p,
            strong: shadowLabel,
            tone: actCnt > 0 ? 'live' : 'default',
            dotColor: actCnt > 0 ? p.emerald : p.textMuted,
            pulse: actCnt > 0,
          ),
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '实盘锁死', suffix: ' · 熔断 $cbLv', tone: cbLv == 'L0' ? 'default' : 'coral'),
        ];
      case 1:
        final hubPill = s.dataHubState == 'running'
            ? _topPill(p, prefix: '数据枢纽：', strong: '运行', suffix: ' · 正在采集传输', tone: 'live', dotColor: p.emerald, pulse: true)
            : (dsStatus == 'red'
                ? _topPill(p, prefix: '数据枢纽：', strong: '故障', suffix: ' · ${dsHealth['label'] ?? '传输异常告警'}', tone: 'coral', dotColor: p.coral, pulse: true)
                : _topPill(
                    p,
                    prefix: '数据枢纽：',
                    strong: dsStatus == 'green' ? '8/8 全通' : '局部开通',
                    suffix: ' · ${dsHealth['label'] ?? '$unlockedMod/$totalMod'}',
                    tone: dsPillTone,
                    dotColor: dsDotCol,
                    pulse: false,
                  ));
        return [
          hubPill,
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '实盘锁死', suffix: ' · 熔断 $cbLv', tone: cbLv == 'L0' ? 'default' : 'coral'),
        ];
      case 2:
        return [
          _topPill(p, strong: 'AI 策略工坊', suffix: ' · 证据强度闯关', tone: 'violet', dotColor: p.violet, pulse: true),
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(
            p,
            prefix: '数据原料：',
            strong: dsStatus == 'red'
                ? '故障 · 本地快照'
                : (dsStatus == 'green'
                    ? '8/8 全通 · $litCount 卡启用'
                    : '局部 $unlockedMod/$totalMod · $litCount 卡启用'),
            tone: dsPillTone,
            dotColor: dsDotCol,
          ),
        ];
      case 3:
        final tierDetail = ' · ✦ ${s.sssCount} SSS · ◆ ${s.ssCount} SS · ◈ ${s.sCount} S${s.crownCount > 0 ? ' · 👑 ${s.crownCount}' : ''}';
        return [
          _topPill(
            p,
            strong: '策略资产库',
            suffix: tierDetail,
            tone: s.sssCount > 0 ? 'gold' : (s.ssCount > 0 ? 'violet' : 'live'),
            dotColor: s.sssCount > 0 ? p.gold : (s.ssCount > 0 ? p.violet : p.emerald),
            pulse: true,
          ),
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '实盘锁死', suffix: ' · 仅影子盘编排', tone: 'default'),
        ];
      case 4:
        return [
          _topPill(
            p,
            strong: cbLv == 'L0' ? '交易宪法与风控正常' : '风控熔断告警',
            suffix: ' · 熔断 $cbLv',
            tone: cbLv == 'L0' ? 'live' : 'coral',
            dotColor: cbLv == 'L0' ? p.emerald : p.coral,
            pulse: true,
          ),
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '实盘物理锁死', suffix: ' · ${s.shadowAcceptanceDays}/30 日', tone: 'amber'),
        ];
      case 5:
        final actCnt = s.activeStrategiesCount;
        return [
          _topPill(
            p,
            strong: actCnt > 0 ? '影子账本 · $actCnt 卡启用' : '影子账本待命',
            suffix: ' · ${s.shadowAcceptanceDays}/30 日',
            tone: actCnt > 0 ? 'cyan' : 'default',
            dotColor: actCnt > 0 ? p.cyan : p.textMuted,
            pulse: actCnt > 0,
          ),
          const SizedBox(width: 7),
          marketPill,
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '实盘锁死', suffix: ' · 零券商托管', tone: 'amber'),
        ];
      case 6:
        final readyExp = s.readyLiveExpertsCount;
        final totalExp = s.researchExperts.length;
        return [
          _topPill(p, strong: '个股深度投研', suffix: ' · 多智能体深度研究', tone: 'cyan', dotColor: p.cyan, pulse: true),
          const SizedBox(width: 7),
          _topPill(
            p,
            prefix: '连通就绪：',
            strong: '专家 $readyExp/$totalExp · 数据源 $unlockedMod/$totalMod',
            tone: readyExp > 0 && dsStatus == 'green' ? 'live' : (dsStatus == 'red' ? 'coral' : 'amber'),
            dotColor: readyExp > 0 && dsStatus == 'green' ? p.emerald : (dsStatus == 'red' ? p.coral : p.amber),
          ),
          const SizedBox(width: 7),
          marketPill,
        ];
      case 8:
        final hasComm = s.communityCards.isNotEmpty;
        final commImported = s.communityCards.where((c) => c['already_imported'] == true).length;
        return [
          _topPill(p, strong: '社区配方库', suffix: ' · 开源免费研究配方', tone: 'cyan', dotColor: p.cyan, pulse: true),
          const SizedBox(width: 7),
          _topPill(
            p,
            prefix: '私藏库联动：',
            strong: hasComm ? '已收 $commImported / ${s.communityCards.length} 张' : '0 张（待加载）',
            tone: commImported > 0 ? 'live' : 'default',
          ),
          const SizedBox(width: 7),
          _topPill(p, prefix: '🔒 ', strong: '零交易 · 强制本机 AST 安审', tone: 'default'),
        ];
      default:
        return [
          _topPill(p, prefix: '⚙ ', strong: '模型与数据源设置', tone: 'cyan', dotColor: p.brandAccent),
          const SizedBox(width: 7),
          _topPill(p, strong: s.secretStorageLabel, tone: 'live', dotColor: p.emerald),
        ];
    }
  }

  List<Widget> _buildTopbarRightActions(BuildContext context, StudioPalette p, StudioStore s) {
    switch (s.activeNav) {
      case 0:
        return [
          const SizedBox(width: 8),
          StudioBtn(p: p, label: '＋ 新建 AI 策略', variant: 'cta', onTap: () => s.selectNav(2)),
        ];
      case 1:
        return [
          const SizedBox(width: 8),
          StudioBtn(p: p, label: s.busy ? '同步中...' : '⚡ 立即同步', variant: 'cta', onTap: s.busy ? null : () => s.syncDataHub()),
        ];
      case 2:
        return [
          const SizedBox(width: 8),
          StudioBtn(
            p: p,
            label: '🧬 保存 Prompt 模板',
            onTap: () {
              if (s.onSavePromptTemplate != null) {
                s.onSavePromptTemplate!();
              } else {
                s.showToast('✓ 当前 Prompt DNA 模板已保存至本机资产库');
              }
            },
          ),
          const SizedBox(width: 7),
          StudioBtn(
            p: p,
            label: '▶ 启动有界研发',
            variant: 'gold',
            onTap: () {
              if (s.onStartBoundedResearch != null) {
                s.onStartBoundedResearch!();
              } else if (s.onTriggerLabForge != null) {
                s.onTriggerLabForge!();
              }
            },
          ),
        ];
      case 3:
        return [
          const SizedBox(width: 8),
          StudioBtn(p: p, label: '＋ 前往 AI 策略工坊铸卡', variant: 'cta', onTap: () => s.selectNav(2)),
        ];
      case 4:
        final gear = s.risk['active_gear'] is JsonMap ? s.risk['active_gear'] as JsonMap : <String, dynamic>{};
        final gearShort = '${gear['name'] ?? '均衡档'}'.replaceAll('标准档', '档').replaceAll('新手档', '档').replaceAll('宽容档', '档');
        return [
          const SizedBox(width: 8),
          SheenHeroButton(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            gradientColors: p.isDark
                ? const [Color(0xFF10B981), Color(0xFF059669), Color(0xFF0D9488)]
                : const [Color(0xFF2C63BC), Color(0xFF204E9A)],
            borderColor: p.isDark ? const Color(0xB834D399) : const Color(0xFF1B4284),
            shadowColor: p.isDark ? const Color(0x6610B981) : const Color(0x552456A6),
            onTap: () => s.onOpenRiskGearModal?.call(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '🎛 调整风控档位',
                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.isDark ? const Color(0xFF032016) : Colors.white),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: p.isDark ? const Color(0x3D022016) : const Color(0x33FFFFFF),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    gearShort,
                    style: const TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 7),
          StudioBtn(p: p, label: '＋ 新增风控防线', variant: 'violet', onTap: () => s.onOpenRiskDiyModal?.call()),
        ];
      case 5:
        return [
          const SizedBox(width: 8),
          StudioBtn(p: p, label: '🗓 盘后结算', onTap: () => s.incubateAllStrategies()),
          const SizedBox(width: 7),
          StudioBtn(p: p, label: '⬇ 导出脚本', variant: 'cta', onTap: () => s.onOpenExportModal?.call()),
        ];
      case 6:
        return [
          const SizedBox(width: 8),
          StudioBtn(
            p: p,
            label: s.researchInPool ? '✓ 已在标的池' : '＋ 加入标的池',
            variant: 'emerald',
            onTap: () {
              final sym = '${s.currentReport['symbol'] ?? s.currentResearchSymbol}';
              final name = '${s.currentReport['name'] ?? sym}';
              if (s.researchInPool) {
                s.removeSymbol(sym);
              } else {
                s.addSymbol(sym, name, category: '投研送入', source: 'research');
              }
            },
          ),
          const SizedBox(width: 7),
          StudioBtn(
            p: p,
            label: s.busy ? '研判中...' : '▶ 采数并启动投研',
            variant: 'cta',
            onTap: s.busy
                ? null
                : () => requestStartResearchWithConfirm(context, s, p, s.currentResearchSymbol),
          ),
        ];
      case 8:
        return [
          const SizedBox(width: 8),
          StudioBtn(p: p, label: '🚀 投稿配方', variant: 'cta', onTap: () => s.onOpenCommunitySubmitModal?.call()),
        ];
      default:
        return [
          const SizedBox(width: 8),
          StudioBtn(
            p: p,
            label: '✓ 保存当前更改',
            variant: 'cta',
            onTap: () {
              if (s.onSaveSettings != null) {
                s.onSaveSettings!();
              } else {
                s.showToast('请在下方对应卡片填入需要更新的配置后再点击保存');
              }
            },
          ),
        ];
    }
  }

  Widget _buildTopbarAccountPill(
    StudioPalette p,
    StudioStore s,
    int unlockedMod,
    int totalMod,
  ) {
    if (!s.isMarketAuthenticated) {
      return Tooltip(
        message: '使用 SparkData 官网账号一键 OAuth 登录（免手动复制 API Key）',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => s.startOAuthLogin(openBrowser: true, preservePendingResume: false),
            borderRadius: BorderRadius.circular(99),
            child: _topPill(
              p,
              prefix: '🔑 ',
              strong: '登录 SparkData',
              tone: 'cyan',
              dotColor: p.brandAccent,
            ),
          ),
        ),
      );
    }

    final isOAuth = s.isOAuthAuthenticated;
    final label = isOAuth ? 'SparkData · $unlockedMod/$totalMod ▾' : 'API Key · $unlockedMod/$totalMod ▾';
    return PopupMenuButton<String>(
      tooltip: isOAuth ? 'SparkData OAuth 账号与权限菜单' : 'API Key 权限与账号菜单',
      color: p.surface,
      onSelected: (val) {
        switch (val) {
          case 'oauth_login':
            s.startOAuthLogin(openBrowser: true, preservePendingResume: false);
            break;
          case 'refresh':
            s.refreshEntitlementsAndResume();
            break;
          case 'plans':
            s.openExternalOfficialUrl('https://spark-data.cn/plans');
            break;
          case 'settings':
            s.selectNav(7);
            break;
          case 'logout':
            s.logoutOAuth();
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem<String>(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isOAuth
                    ? '✓ 已授权 SparkData 账号${s.authTenantShort.isNotEmpty ? ' (${s.authTenantShort})' : ''}'
                    : '✓ 当前生效：${s.hasManualMarketKey ? '手动 API Key' : '环境变量 API Key'}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
              ),
              Text(
                '已开通 $unlockedMod/$totalMod 个数据模块 · ${s.secretStorageLabel}',
                style: TextStyle(fontSize: 10.6, color: p.textMuted),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        if (!isOAuth)
          PopupMenuItem<String>(
            value: 'oauth_login',
            child: Text('⚡ 切换为官网账号一键登录', style: TextStyle(fontSize: 12, color: p.brandAccent, fontWeight: FontWeight.w700)),
          ),
        PopupMenuItem<String>(
          value: 'refresh',
          child: Text('🔄 刷新订阅与模块权限', style: TextStyle(fontSize: 12, color: p.textPrimary)),
        ),
        PopupMenuItem<String>(
          value: 'plans',
          child: Text('🚀 前往官网订阅 / 升级模块 ↗', style: TextStyle(fontSize: 12, color: p.brandAccent, fontWeight: FontWeight.w600)),
        ),
        PopupMenuItem<String>(
          value: 'settings',
          child: Text('⚙ 账号与数据源设置', style: TextStyle(fontSize: 12, color: p.textSecondary)),
        ),
        if (isOAuth) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'logout',
            child: Text('退出 SparkData 账号', style: TextStyle(fontSize: 12, color: p.coral, fontWeight: FontWeight.w600)),
          ),
        ],
      ],
      child: _topPill(
        p,
        prefix: isOAuth ? '✓ ' : '🔑 ',
        strong: label,
        tone: isOAuth ? 'live' : 'cyan',
        dotColor: isOAuth ? p.emerald : p.brandAccent,
      ),
    );
  }

  Widget _topPill(
    StudioPalette p, {
    String? prefix,
    required String strong,
    String? suffix,
    required String tone,
    Color? dotColor,
    bool pulse = false,
  }) {
    Color bg = p.surface;
    Color border = p.borderSubtle;
    Color textColor = p.textSecondary;
    switch (tone) {
      case 'live':
        bg = p.emeraldSoft;
        border = p.emeraldLine;
        textColor = p.isDark ? const Color(0xFFD1FAE5) : p.emerald;
        break;
      case 'cyan':
        bg = p.cyanSoft;
        border = p.cyanLine;
        textColor = p.isDark ? const Color(0xFFCFFAFE) : const Color(0xFF1B4284);
        break;
      case 'violet':
        bg = p.violetSoft;
        border = p.violetLine;
        textColor = p.isDark ? const Color(0xFFDDD6FE) : p.violet;
        break;
      case 'gold':
        bg = p.goldSoft;
        border = p.goldLine;
        textColor = p.isDark ? const Color(0xFFFEF08A) : p.gold;
        break;
      case 'amber':
        bg = p.amberSoft;
        border = p.amberLine;
        textColor = p.isDark ? const Color(0xFFFDE68A) : p.gold;
        break;
      case 'coral':
        bg = p.coralSoft;
        border = p.coralLine;
        textColor = p.isDark ? const Color(0xFFFECDD3) : p.coral;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            pulse ? PulsingBeacon(color: dotColor, size: 6.5) : StudioDot(color: dotColor, size: 6.5, glow: true),
            const SizedBox(width: 5),
          ],
          RichText(
            text: TextSpan(
              style: TextStyle(
                fontFamily: 'NotoSansSC',
                fontFamilyFallback: kStudioFontFallback,
                fontSize: 11.6,
                color: textColor,
              ),
              children: [
                if (prefix != null) TextSpan(text: prefix),
                TextSpan(
                  text: strong,
                  style: TextStyle(fontWeight: FontWeight.w700, color: tone == 'default' ? p.textPrimary : textColor),
                ),
                if (suffix != null) TextSpan(text: suffix),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPage(StudioStore s, StudioPalette p) {
    switch (s.activeNav) {
      case 0:
        return OverviewPage(store: s, p: p);
      case 1:
        return DataHubPage(store: s, p: p);
      case 2:
        return AiLabPage(store: s, p: p);
      case 3:
        return StrategyLibraryPage(store: s, p: p);
      case 4:
        return RiskCenterPage(store: s, p: p);
      case 5:
        return ExecutionLedgerPage(store: s, p: p);
      case 6:
        return ResearchDeptPage(store: s, p: p);
      case 8:
        return CommunityCardsPage(store: s, p: p);
      default:
        return SettingsPage(store: s, p: p);
    }
  }

  Widget _navStageHeader(StudioPalette p, String title, {bool first = false}) {
    return Container(
      margin: EdgeInsets.fromLTRB(6, first ? 2 : 9, 6, 4),
      padding: EdgeInsets.only(top: first ? 0 : 7),
      decoration: first ? null : BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
      child: Text(
        title,
        style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: p.textMuted),
      ),
    );
  }

  Widget _navItem(
    StudioPalette p,
    StudioStore s,
    int idx,
    String icon,
    String label, {
    String? badge,
    String tone = 'muted',
    Widget? trailing,
  }) {
    final active = s.activeNav == idx;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3.5),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => s.selectNav(idx),
          borderRadius: BorderRadius.circular(9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8.5),
            decoration: BoxDecoration(
              gradient: active && p.isDark
                  ? const LinearGradient(colors: [Color(0x383B82F6), Color(0x1F1E3A8A)])
                  : null,
              color: active ? (p.isDark ? null : const Color(0xFFE8F1FD)) : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: active ? (p.isDark ? const Color(0x7A60A5FA) : const Color(0xFFA4C4EB)) : Colors.transparent,
              ),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: p.isDark ? const Color(0x452563EB) : const Color(0x222456A6),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                if (active)
                  Container(
                    width: 3,
                    height: 16,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: p.brandAccent,
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: p.isDark ? [const BoxShadow(color: Color(0xA660A5FA), blurRadius: 6)] : null,
                    ),
                  ),
                SizedBox(
                  width: 17,
                  child: Text(
                    icon,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: active ? p.brandAccent : p.textMuted),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.6,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: active ? (p.isDark ? Colors.white : const Color(0xFF1B4284)) : p.textSecondary,
                    ),
                  ),
                ),
                if (trailing != null) trailing else if (badge != null) MiniTag.tone(p, badge, tone),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _settingsFootItem(StudioPalette p, StudioStore s) {
    final active = s.activeNav == 7;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => s.selectNav(7),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          decoration: BoxDecoration(
            gradient: active && p.isDark
                ? const LinearGradient(colors: [Color(0x383B82F6), Color(0x1F1E3A8A)])
                : null,
            color: active ? (p.isDark ? null : const Color(0xFFE8F1FD)) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active ? (p.isDark ? const Color(0x7A60A5FA) : const Color(0xFFA4C4EB)) : p.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              if (active)
                Container(
                  width: 3,
                  height: 15,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(color: p.brandAccent, borderRadius: BorderRadius.circular(3)),
                ),
              Text('⚙', style: TextStyle(fontSize: 14, color: active ? p.brandAccent : p.textSecondary)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '模型与数据源设置',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.6,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? (p.isDark ? Colors.white : const Color(0xFF1B4284)) : p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segContainer(StudioPalette p, {required List<Widget> children}) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: p.input,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: p.borderStrong),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );

  Widget _segOpt(StudioPalette p, String label, bool active, VoidCallback onTap, {Color? dotColor}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
          decoration: BoxDecoration(
            color: active ? (p.isDark ? p.elevated : p.brandAccent) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              if (dotColor != null) ...[
                StudioDot(color: active && !p.isDark ? Colors.white : dotColor, size: 6),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.4,
                  fontWeight: FontWeight.w600,
                  color: active ? (p.isDark ? p.textPrimary : Colors.white) : p.textMuted,
                ),
              ),
            ],
          ),
        ),
      );

  void _confirmShutdownDialog(BuildContext context, StudioPalette p, StudioStore s) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AnimatedBuilder(
        animation: s,
        builder: (ctx, _) {
          final closing = s.systemShuttingDown;
          return AlertDialog(
            backgroundColor: p.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
              side: BorderSide(color: p.coralLine, width: 1.3),
            ),
            title: Row(
              children: [
                Icon(Icons.power_settings_new_rounded, size: 20, color: p.coral),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '确认完全关闭 SparkData Studio？',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Text(
                '将安全落盘本地 SQLite 数据、自动中止运行中的后台研发任务，并立即彻底关闭应用与本地后台服务进程（释放 127.0.0.1:8787 端口）；下次使用时重新打开程序即可同步拉起前后台。',
                style: TextStyle(fontSize: 12.6, color: p.textSecondary, height: 1.58),
              ),
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: closing ? null : () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: p.coral, foregroundColor: Colors.white),
                onPressed: closing
                    ? null
                    : () async {
                        final ok = await s.shutdownSystem();
                        if (ok && ctx.mounted) {
                          Navigator.pop(ctx);
                        }
                      },
                icon: const Icon(Icons.power_settings_new_rounded, size: 15.5),
                label: Text(closing ? '正在安全关闭…' : '确认完全关闭'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildShutdownCompletedScreen(StudioPalette p) {
    return Scaffold(
      backgroundColor: p.canvas,
      body: Center(
        child: StudioPanel(
          p: p,
          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 30),
          borderColor: p.emeraldLine,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: p.emeraldSoft,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.emeraldLine, width: 1.5),
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.power_settings_new_rounded, size: 26, color: p.emerald),
                ),
                const SizedBox(height: 14),
                Text(
                  'SparkData Studio 已完全关闭',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.textPrimary),
                ),
                const SizedBox(height: 10),
                Text(
                  '✓ 本地 SQLite WAL 数据已安全落盘\n'
                  '✓ 后台调度与研发任务已全部中止（零后台 API 消耗）\n'
                  '✓ 本地后台服务进程已退出并释放 127.0.0.1:8787 端口',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.6, color: p.emerald, fontWeight: FontWeight.w600, height: 1.65),
                ),
                const SizedBox(height: 12),
                Text(
                  '您现在可以安全关闭此页面；下次使用时重新双击启动 SparkData Studio 即可同步拉起前后台。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧栏最左下角「⏻ 完全关闭系统」全宽按钮：常态克制细框、鼠标悬停珊瑚红高亮。
class _ShutdownFootButton extends StatefulWidget {
  final StudioPalette p;
  final bool shuttingDown;
  final VoidCallback onTap;

  const _ShutdownFootButton({
    required this.p,
    required this.shuttingDown,
    required this.onTap,
  });

  @override
  State<_ShutdownFootButton> createState() => _ShutdownFootButtonState();
}

class _ShutdownFootButtonState extends State<_ShutdownFootButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final activeRed = _hover || widget.shuttingDown;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.shuttingDown ? null : widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7.5),
          decoration: BoxDecoration(
            color: activeRed ? p.coralSoft : p.elevated.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: activeRed ? p.coralLine : p.borderStrong),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.power_settings_new_rounded,
                size: 14.5,
                color: activeRed ? p.coral : p.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.shuttingDown ? '正在安全关闭…' : '完全关闭系统',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: activeRed ? FontWeight.w700 : FontWeight.w600,
                    color: activeRed ? p.coral : p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
