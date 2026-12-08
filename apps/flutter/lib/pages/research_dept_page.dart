import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/studio_charts.dart';
import '../widgets/studio_fx.dart';

/// 7. 投研部（多专家客观体检、多空辩论、财务估值与研报档案）：
/// - 顶部标的头 + 内置 4 大投研子功能 Tabs（1. 决策体检 / 2. 多空辩论 / 3. 财务与估值 / 4. 研报档案）
/// - 左栏 29%：投研标的池（带搜索框） + DIY 投研专家团（与设置页「投研部成员」1:1 双向同步）+ 底部 4 枚 SparkData 芯片
/// - 右栏 71%：⇶ 数据枢纽联动条 + 4 大子视图（ResearchZoneChart 压力支撑带图、青→绿梯度评分条、红/绿多空辩论栏、绿→琥珀→红估值温度计、结构化 Markdown 研报）
class ResearchDeptPage extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const ResearchDeptPage({super.key, required this.store, required this.p});

  @override
  State<ResearchDeptPage> createState() => _ResearchDeptPageState();
}

class _ResearchDeptPageState extends State<ResearchDeptPage> {
  int _subTab = 0; // 0 决策体检 | 1 多空辩论 | 2 财务与估值 | 3 研报档案
  String _searchQuery = '';
  List<JsonMap> _remoteHits = [];
  bool _searchingRemote = false;

  Future<void> _searchAnySymbol(StudioStore s, String q) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() => _remoteHits = []);
      return;
    }
    setState(() => _searchingRemote = true);
    final hits = await s.searchSymbols(trimmed);
    if (mounted) {
      setState(() {
        _remoteHits = hits.take(6).toList();
        _searchingRemote = false;
      });
    }
  }

  static const _defaultTargets = [
    {'symbol': 'XSHG:600519', 'name': '贵州茅台', 'sector': '白酒消费 · 沪深300成分', 'price': '¥1,542.00', 'chg': '+1.42%', 'is_neg': false},
    {'symbol': 'XSHE:300750', 'name': '宁德时代', 'sector': '新能源电池 · 创业板核心', 'price': '¥264.80', 'chg': '+2.85%', 'is_neg': false},
    {'symbol': 'XSHG:510300', 'name': '沪深300ETF', 'sector': '核心宽基 ETF · 免印花税', 'price': '¥3.982', 'chg': '-0.35%', 'is_neg': true},
  ];

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final rep = s.currentReport;
    final sym = '${rep['symbol'] ?? s.currentResearchSymbol}';
    final matchedPool = s.symbolPool.where((e) => '${e['symbol']}' == sym).firstOrNull;
    final name = '${matchedPool?['name'] ?? rep['name'] ?? sym}';
    final sector = '${rep['sector'] ?? matchedPool?['category'] ?? 'A 股 / ETF 研究标的'}';
    final poolPrice = '${matchedPool?['price'] ?? ''}'.trim();
    final poolChg = '${matchedPool?['chg'] ?? ''}'.trim();
    final price = (poolPrice.isNotEmpty && poolPrice != '—') ? poolPrice : '${rep['price'] ?? '—'}';
    final chg = (poolChg.isNotEmpty && poolChg != '0.00%') ? poolChg : '${rep['chg'] ?? '0.00%'}';
    final isNeg = (matchedPool != null ? matchedPool['is_neg'] == true : rep['is_neg'] == true) || chg.startsWith('-');
    final upCol = p.pnlUp(s.pnlIntl);
    final dnCol = p.pnlDown(s.pnlIntl);
    final upSoft = upCol.withValues(alpha: p.isDark ? 0.16 : 0.11);
    final dnSoft = dnCol.withValues(alpha: p.isDark ? 0.16 : 0.11);

    // 动态合并全局交易标的池，确保总控台增删标的实时同步到投研部
    final poolSource = s.symbolPool.isNotEmpty
        ? s.symbolPool
            .map((e) => {
                  'symbol': '${e['symbol'] ?? ''}',
                  'name': '${e['name'] ?? ''}',
                  'sector': '${e['category'] ?? '自选观察标的'}',
                  'price': '${e['price'] ?? '—'}',
                  'chg': '${e['chg'] ?? '0.00%'}',
                  'is_neg': e['is_neg'] == true || '${e['chg'] ?? ''}'.startsWith('-'),
                })
            .toList()
        : _defaultTargets;
    final watchList = poolSource.where((t) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.trim().toLowerCase();
      return t['symbol'].toString().toLowerCase().contains(q) || t['name'].toString().toLowerCase().contains(q);
    }).toList();

    // 投研核心 5 大官方模块实时状态（100% 同步数据枢纽，与 5 位原料唤醒专家一一对应）
    final hubMods = objects(s.dataHub['modules']);
    const researchCoreCodes = ['basic', 'financial', 'valuation', 'capital', 'research'];
    const fallbackNames = {
      'basic': '基础行情',
      'financial': '财务与基本面',
      'valuation': '估值与因子',
      'capital': '资金与交易',
      'research': '一致预期与评级',
    };
    final awakeExpertCount = s.researchExperts.where((e) => e['awake'] == true).length;
    final researchModChips = researchCoreCodes.map((code) {
      final found = hubMods.where((m) => '${m['code']}' == code).firstOrNull;
      final modName = '${found?['name'] ?? fallbackNames[code] ?? code}';
      final unlocked = found != null ? found['unlocked'] == true : (code == 'basic');
      final enabled = found != null ? found['enabled'] == true : (code == 'basic');
      final isFaultMod = s.dataHubState == 'fault' &&
          enabled &&
          (s.failedHubModules.isEmpty || s.failedHubModules.contains(code));
      final String prefix;
      final String tone;
      if (!unlocked) {
        prefix = '🔒';
        tone = 'amber';
      } else if (!enabled) {
        prefix = '○';
        tone = 'muted';
      } else if (isFaultMod) {
        prefix = '✕';
        tone = 'red';
      } else {
        prefix = '✓';
        tone = 'green';
      }
      return (name: modName, prefix: prefix, tone: tone, enabled: enabled && unlocked);
    }).toList();

    final hubFault = s.dataHubState == 'fault';
    final hubRunning = s.dataHubState == 'running' || s.busy;
    final hubStateText = hubFault ? '故障（快照保护）' : (hubRunning ? '运行（采数中）' : '静默（${s.researchSyncedAt}）');
    final hubDotCol = hubFault ? p.coral : p.emerald;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1400),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 顶部：当前研究标的头 + 4 大投研子功能 Tabs ====================
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.72, 0),
                    radius: 0.9,
                    colors: [p.cyanSoft.withValues(alpha: p.isDark ? 0.55 : 0.50), p.surface],
                  ),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: p.isDark ? p.elevated : p.brandAccentSoft,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.isDark ? p.borderStrong : p.brandAccentLine),
                          ),
                          child: Text(
                            sym,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.isDark ? const Color(0xFF67E8F9) : p.brandAccent),
                          ),
                        ),
                        Text(name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                        Text(
                          price,
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: isNeg ? dnSoft : upSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            chg,
                            style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: isNeg ? dnCol : upCol, fontFeatures: const [FontFeature.tabularFigures()]),
                          ),
                        ),
                        MiniTag.tone(p, sector, 'muted'),
                      ],
                    ),

                    // 4 大开源极简投研子功能 Tabs（直接内置在 research-head 右侧！）
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: p.input,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _subTabBtn(p, 0, '1. 决策体检'),
                          _subTabBtn(p, 1, '2. 多空辩论'),
                          _subTabBtn(p, 2, '3. 财务与估值'),
                          _subTabBtn(p, 3, '4. 研报档案'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // ==================== 主体双栏：左 29% 标的与 DIY 专家团 ｜ 右 71% 工作台 ====================
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左栏 29%
                  Expanded(
                    flex: 78,
                    child: Column(
                      children: [
                        // 投研标的池（带搜索框）
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('投研标的池', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                  MiniTag.tone(p, '不限市场', 'muted'),
                                ],
                              ),
                              const SizedBox(height: 9),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      onChanged: (v) {
                                        setState(() => _searchQuery = v);
                                        if (v.trim().length >= 2) {
                                          _searchAnySymbol(s, v);
                                        } else {
                                          setState(() => _remoteHits = []);
                                        }
                                      },
                                      onSubmitted: (v) async {
                                        final trimmed = v.trim();
                                        if (trimmed.isEmpty) return;
                                        if (_remoteHits.isNotEmpty) {
                                          s.loadResearch('${_remoteHits.first['symbol']}');
                                        } else {
                                          await _searchAnySymbol(s, trimmed);
                                          if (_remoteHits.isNotEmpty) {
                                            s.loadResearch('${_remoteHits.first['symbol']}');
                                          } else {
                                            s.loadResearch(trimmed.toUpperCase());
                                          }
                                        }
                                      },
                                      style: TextStyle(fontSize: 12, color: p.textPrimary),
                                      decoration: InputDecoration(
                                        hintText: '输入任意 A 股/ETF 代码或名称回车检索…',
                                        hintStyle: TextStyle(fontSize: 11.4, color: p.textMuted),
                                        isDense: true,
                                        filled: true,
                                        fillColor: p.input,
                                        prefixIcon: Icon(Icons.search_rounded, size: 15, color: p.textMuted),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_searchingRemote)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text('全市场代码检索中…', style: TextStyle(fontSize: 10.8, color: p.textMuted)),
                                ),
                              if (_remoteHits.isNotEmpty) ...[
                                const SizedBox(height: 7),
                                Container(
                                  padding: const EdgeInsets.all(7),
                                  decoration: BoxDecoration(
                                    color: p.cyanSoft.withValues(alpha: p.isDark ? 0.25 : 0.45),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(color: p.cyanLine),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Text('全市场检索结果（点击直接投研）', style: TextStyle(fontSize: 10.4, fontWeight: FontWeight.w700, color: p.cyan)),
                                      const SizedBox(height: 4),
                                      ..._remoteHits.map((h) {
                                        final hs = '${h['symbol'] ?? ''}';
                                        final hn = '${h['name'] ?? hs}';
                                        return InkWell(
                                          onTap: () {
                                            setState(() {
                                              _remoteHits = [];
                                              _searchQuery = '';
                                            });
                                            s.loadResearch(hs);
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text('$hn ($hs)', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                                ),
                                                Text('查看研报 ›', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.cyan)),
                                              ],
                                            ),
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 9),
                              ...watchList.map((w) {
                                final wSym = '${w['symbol']}';
                                final active = wSym == s.currentResearchSymbol;
                                final neg = w['is_neg'] == true;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 7),
                                  child: InkWell(
                                    onTap: () => s.loadResearch(wSym),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                                      decoration: BoxDecoration(
                                        gradient: active
                                            ? LinearGradient(colors: [p.cyanSoft, p.elevated], stops: const [0.0, 0.72])
                                            : null,
                                        color: active ? null : p.elevated,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: active ? p.cyanLine : p.borderSubtle),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text('${w['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                                Text(wSym, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.4, color: p.textMuted)),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text('${w['price']}', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()])),
                                              Text('${w['chg']}', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: neg ? dnCol : upCol)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // DIY 投研专家团（与 SparkData 原料卡 1:1 绑定唤醒，与设置页双向实时同步）
                        StudioPanel(
                          p: p,
                          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text('DIY 投研专家团', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
                                      MiniTag.tone(p, '$awakeExpertCount/${s.researchExperts.length} 唤醒', awakeExpertCount > 1 ? 'green' : 'cyan'),
                                    ],
                                  ),
                                  InkWell(
                                    onTap: () => s.selectNav(7),
                                    child: MiniTag.tone(p, '配置专家 ↗', 'violet'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              ...s.researchExperts.map((exp) {
                                final on = exp['enabled'] == true;
                                final awake = exp['awake'] == true;
                                final modName = '${exp['module_name'] ?? '基础行情'}';
                                final modActive = exp['module_unlocked'] == true && exp['module_enabled'] == true;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: InkWell(
                                    onTap: () {
                                      if (!modActive) {
                                        s.showToast('🔒「${exp['name']}」需先在数据枢纽开通并点亮「$modName」原料卡后唤醒');
                                        return;
                                      }
                                      s.toggleResearchExpert('${exp['id']}', !on);
                                    },
                                    borderRadius: BorderRadius.circular(9),
                                    child: Opacity(
                                      opacity: awake ? 1.0 : (modActive ? 0.55 : 0.82),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: awake ? p.elevated : (modActive ? p.elevated : p.amberSoft.withValues(alpha: p.isDark ? 0.25 : 0.45)),
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(
                                            color: awake
                                                ? p.cyanLine
                                                : (!modActive ? p.amberLine : p.borderSubtle),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Row(
                                                    children: [
                                                      if (awake)
                                                        StudioDot(color: p.emerald, size: 7)
                                                      else if (!modActive)
                                                        Icon(Icons.lock_outline_rounded, size: 12, color: p.amber)
                                                      else
                                                        StudioDot(color: p.textMuted, size: 7),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Text(
                                                          '${exp['name']}',
                                                          overflow: TextOverflow.ellipsis,
                                                          style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                MiniTag.tone(
                                                  p,
                                                  awake ? '${exp['model'] ?? 'DeepSeek-R1'}' : (!modActive ? '待唤醒' : '已停用'),
                                                  awake ? 'cyan' : (!modActive ? 'amber' : 'muted'),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    awake
                                                        ? '✓ 已由「$modName」唤醒参会'
                                                        : (!modActive ? '需点亮「$modName」原料卡唤醒' : '已手动暂停 · 依赖「$modName」'),
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(fontSize: 10.2, color: awake ? p.emerald : (!modActive ? p.amber : p.textMuted)),
                                                  ),
                                                ),
                                                if (!modActive)
                                                  InkWell(
                                                    onTap: () => s.selectNav(1),
                                                    child: Text('去点亮 ↗', style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: p.brandAccent)),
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
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.only(top: 9),
                                decoration: BoxDecoration(border: Border(top: BorderSide(color: p.borderSubtle))),
                                child: Wrap(
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: researchModChips
                                      .map((chip) => MiniTag.tone(p, '${chip.prefix} ${chip.name}', chip.tone))
                                      .toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),

                  // 右栏 71%：数据枢纽前置联动条 + 4 大开源极简投研子视图
                  Expanded(
                    flex: 188,
                    child: StudioPanel(
                      p: p,
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // ★ ⇶ 数据枢纽联动条（100% 同步数据枢纽状态 + 辩论期「思考闪烁 + 期待感流光进度条」 + 右置数据枢纽按钮） ★
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  hubFault
                                      ? p.coralSoft
                                      : (s.researchRunning ? p.cyanSoft : p.emeraldSoft),
                                  p.elevated,
                                ],
                                stops: const [0.0, 0.58],
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: hubFault
                                    ? p.coralLine
                                    : (s.researchRunning ? p.brandAccentLine : p.emeraldLine),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    hubRunning || hubFault
                                        ? PulsingBeacon(color: hubDotCol, size: 6.5)
                                        : StudioDot(color: p.emerald, size: 6.5),
                                    Text('⇶ 数据枢纽联动', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
                                    Text(
                                      hubStateText,
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: hubDotCol),
                                    ),
                                    ...researchModChips.map((chip) => MiniTag.tone(p, '${chip.prefix} ${chip.name}', chip.tone)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    if (s.researchRunning)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: p.isDark
                                                ? const [Color(0xFF1E3A8A), Color(0xFF0E7490)]
                                                : [p.brandAccent, p.cyan],
                                          ),
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(color: p.cyanLine),
                                          boxShadow: [
                                            BoxShadow(
                                              color: p.brandAccent.withValues(alpha: 0.28),
                                              blurRadius: 10,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '✦ 采数辩论中',
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                                            ),
                                            SizedBox(width: 7),
                                            ThinkingPulseDots(color: Color(0xFF67E8F9), size: 5.2),
                                          ],
                                        ),
                                      )
                                    else
                                      StudioBtn(
                                        p: p,
                                        label: s.busy ? '引擎执行中...' : '⚡ 重采并启动辩论',
                                        variant: 'cta',
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                                        onTap: s.busy ? null : () => s.syncAndRunResearch(sym),
                                      ),
                                    const SizedBox(width: 10),
                                    if (s.researchRunning)
                                      Expanded(
                                        child: AnticipationProgressBar(
                                          p: p,
                                          compact: true,
                                          accentStart: p.brandAccent,
                                          accentEnd: p.emerald,
                                          stages: const [
                                            '① 数据枢纽拉取前复权真实日线与财务快照',
                                            '② 唤醒多维投研专家团提取结构化证据',
                                            '③ 多空双席异构模型交叉质询攻防中',
                                            '④ 裁判席汇总客观中立综合综述',
                                          ],
                                        ),
                                      )
                                    else
                                      Expanded(
                                        child: Text(
                                          '启动后实时拉取 SparkData 复权数据并唤醒多空专家团交叉质询',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, color: p.textMuted),
                                        ),
                                      ),
                                    const SizedBox(width: 10),
                                    StudioBtn(
                                      p: p,
                                      label: '数据枢纽 ↗',
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      onTap: () => s.selectNav(1),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 4 大子功能区
                          if (_subTab == 0)
                            _buildDiagPane(p, rep)
                          else if (_subTab == 1)
                            _buildDebatePane(p, s, rep, upCol, upSoft, dnCol, dnSoft)
                          else if (_subTab == 2)
                            _buildFinancePane(p, rep)
                          else
                            _buildMemoPane(p, s, rep),
                        ],
                      ),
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

  /// 子功能 1：决策体检（4 KPI + 压力支撑带结构图 + 青→绿梯度五维评分 + 双列客观摘要）
  Widget _buildDiagPane(StudioPalette p, JsonMap rep) {
    final rawPrices = (rep['prices'] as List?) ?? (rep['curve'] as List?);
    final prices = rawPrices != null && rawPrices.isNotEmpty
        ? rawPrices.map((e) => (e as num).toDouble()).toList()
        : const [1480.0, 1495.0, 1512.0, 1504.0, 1522.0, 1518.0, 1534.0, 1546.0, 1542.0];
    final scores = objects(rep['scores']).isNotEmpty
        ? objects(rep['scores'])
        : const [
            {'name': '盈利质量', 'score': 94},
            {'name': '估值水位', 'score': 81},
            {'name': '现金流厚', 'score': 91},
            {'name': '趋势动量', 'score': 69},
            {'name': '财报安全', 'score': 88},
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 4 枚体检 KPI
        Row(
          children: [
            Expanded(child: _kpiBox(p, 'PE-TTM / 分位', '${rep['pe'] ?? '21.8x'}', '近 5 年 ${rep['pe_pct'] ?? 24}% 分位')),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, 'PB / ROE', '${rep['pb'] ?? '6.4x'} · ${rep['roe'] ?? '31.4%'}', '盈利能力稳健')),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, '20日年化波动率', '${rep['hv20'] ?? '17.2%'}', '仓位波动率倒数参考')),
            const SizedBox(width: 9),
            Expanded(child: _kpiBox(p, '财报安全窗', '${rep['rv_days'] ?? '距财报 48 日'}', '未触发静默锁')),
          ],
        ),
        const SizedBox(height: 11),

        // 中段双栏：左 趋势与关键支撑/压力区间 ｜ 右 五维客观体检
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 132,
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: Text('趋势与关键支撑 / 压力区间（近 90 日）', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary))),
                        const SizedBox(width: 6),
                        MiniTag.tone(p, '${rep['zone_tag'] ?? '支撑 1,460 · 压力 1,620'}', 'cyan'),
                      ],
                    ),
                    const SizedBox(height: 9),
                    ResearchZoneChart(p: p, prices: prices, height: 178),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),

            // 五维客观体检（青 → 绿渐变评分条）
            Expanded(
              flex: 88,
              child: Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('五维客观体检', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                        MiniTag.tone(p, '综合 ${rep['total_score'] ?? 82} / 100', 'green'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    ...scores.map((sc) {
                      final v = (sc['score'] as num? ?? 80).toDouble().clamp(0, 100);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            SizedBox(width: 82, child: Text('${sc['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.6, color: p.textSecondary))),
                            Expanded(
                              child: Container(
                                height: 7,
                                decoration: BoxDecoration(
                                  color: p.isDark ? const Color(0xFF1A2A48) : const Color(0xFFE6E0D4),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: v / 100.0,
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(colors: [Color(0xFF06B6D4), Color(0xFF10B981)]),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 28,
                              child: Text(
                                '${v.toInt()}',
                                textAlign: TextAlign.right,
                                style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 11),

        // 客观核心看点与风险提示双列条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: p.cyanSoft.withValues(alpha: p.isDark ? 0.45 : 0.75),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.cyanLine),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('✦ 核心客观亮点', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.emerald)),
                    const SizedBox(height: 3),
                    Text(
                      '${rep['pros'] ?? '毛利率与自由现金流连续 5 年稳居行业前列；PE-TTM 处于近 5 年低分位，分红率具备安全垫。'}',
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('⚠ 关键风险提示', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.amber)),
                    const SizedBox(height: 3),
                    Text(
                      '${rep['risks'] ?? '短期量能未明显放大，需持续跟踪批价波动、季度合同负债及压力区间抛压。'}',
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 子功能 2：多空辩论（原料唤醒席位条 + 双色渐变对抗栏 + 裁判客观综述 + 休眠专家引导条）
  Widget _buildDebatePane(StudioPalette p, StudioStore s, JsonMap rep, Color upCol, Color upSoft, Color dnCol, Color dnSoft) {
    final bulls = objects(rep['bulls']).isNotEmpty
        ? objects(rep['bulls'])
        : const [
            {'title': '趋势与波动结构参考 [基础行情]', 'body': '点击上方「⚡ 重采并启动辩论」获取该标的真实量价与多专家辩论观点。', 'expert': '量价与技术分析师'},
          ];
    final bears = objects(rep['bears']).isNotEmpty
        ? objects(rep['bears'])
        : const [
            {'title': '回撤与趋势失守约束 [基础行情]', 'body': '须结合 60 日均线与波动率目标控制仓位，严防单一维度盲区。', 'expert': '量价与技术分析师'},
          ];
    final isLiveLlm = rep['debate_mode'] == 'live_llm';
    final awakeNames = (rep['awake_experts'] as List?)?.map((e) => '$e').toList() ??
        s.researchExperts.where((e) => e['awake'] == true).map((e) => '${e['name']}').toList();
    final sleepingNames = (rep['sleeping_experts'] as List?)?.map((e) => '$e').toList() ??
        s.researchExperts.where((e) => e['awake'] != true).map((e) => '${e['name']}').toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 本轮参会专家席位与辩论引擎来源条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isLiveLlm ? p.violetLine : p.borderSubtle),
          ),
          child: Wrap(
            spacing: 7,
            runSpacing: 5,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MiniTag.tone(
                    p,
                    isLiveLlm ? '✦ 真模型异构多空辩论' : '⚙ 真实行情量化初评',
                    isLiveLlm ? 'violet' : 'cyan',
                  ),
                  Text('本轮参会专家：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  if (awakeNames.isEmpty)
                    MiniTag.tone(p, '量价基线', 'muted')
                  else
                    ...awakeNames.map((n) => MiniTag.tone(p, '✓ $n', 'green')),
                ],
              ),
              if (!isLiveLlm)
                InkWell(
                  onTap: () => s.selectNav(7),
                  child: Text('配 LLM Key 激活深度对抗 ↗', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.violet)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _debateColumn(p, '▲ 多头立论席（客观正面证据）', bulls, upCol, upSoft)),
            const SizedBox(width: 12),
            Expanded(child: _debateColumn(p, '▼ 空头质询席（客观风险质疑）', bears, dnCol, dnSoft)),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderStrong),
          ),
          child: Row(
            children: [
              MiniTag.tone(p, '⚖️ 裁判席客观综述', 'cyan'),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${rep['judge'] ?? '多空核心分歧集中在趋势结构与波动约束的权重取舍；请结合客观量化指标审慎验证。'}',
                  style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.5),
                ),
              ),
            ],
          ),
        ),
        if (sleepingNames.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: p.amberSoft.withValues(alpha: p.isDark ? 0.35 : 0.65),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.amberLine),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    '🔒 尚有 ${sleepingNames.length} 位专家待唤醒（${sleepingNames.join('、')}）· 在数据枢纽点亮对应 SparkData 原料卡即可加入本轮交叉辩论',
                    style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                  ),
                ),
                const SizedBox(width: 10),
                StudioBtn(
                  p: p,
                  label: '去数据枢纽点亮 →',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () => s.selectNav(1),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _debateColumn(StudioPalette p, String header, List<JsonMap> args, Color accent, Color softBg) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [softBg, p.elevated],
          stops: const [0.0, 0.58],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.40)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(header, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 10),
          ...args.map(
            (a) => Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: p.isDark ? const Color(0x8F070D19) : p.surface,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text('${a['title'] ?? ''}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                      ),
                      if ('${a['expert'] ?? ''}'.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        MiniTag.tone(p, '${a['expert']}', 'muted'),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text('${a['body'] ?? ''}', style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 子功能 3：财务与估值（双三色渐变估值温度计 + PIT 财务趋势表）
  Widget _buildFinancePane(StudioPalette p, JsonMap rep) {
    final pePct = (rep['pe_pct'] as num? ?? 50).toDouble();
    final pbPct = (rep['pb_pct'] as num? ?? 50).toDouble();
    final finRows = objects(rep['fin_rows']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 双列三色渐变估值温度计（绿 → 琥珀 → 红 + 圆形白色指针）
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Row(
            children: [
              Expanded(
                child: ValuationThermometer(
                  p: p,
                  title: 'PE-TTM 历史估值温度计',
                  valueText: '${rep['pe'] ?? '待同步'}',
                  percentile: pePct,
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: ValuationThermometer(
                  p: p,
                  title: 'PB-LF 市净率历史温度计',
                  valueText: '${rep['pb'] ?? '待同步'}',
                  percentile: pbPct,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // PIT 核心财务趋势表
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Column(
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('核心财务趋势（SparkData PIT 按公告日对齐）', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  MiniTag.tone(p, '🔑 点亮「财务与基本面」原料卡解锁全量季报', 'amber'),
                ],
              ),
              const SizedBox(height: 10),
              if (finRows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    '尚未同步该标的 PIT 财务明细（拒绝展示预设假财报）。请在数据枢纽点亮「财务与基本面」模块并点击「▶ 采数并运行 AI 投研」。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.8, color: p.textMuted, height: 1.5),
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                  child: Row(
                    children: [
                      Expanded(flex: 24, child: Text('报告期', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('营收同比', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('归母净利同比', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('ROE', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                      Expanded(flex: 19, child: Text('净现比 OCF/NP', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.textMuted))),
                    ],
                  ),
                ),
                ...finRows.map(
                  (r) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.borderSubtle))),
                    child: Row(
                      children: [
                        Expanded(flex: 24, child: Text('${r['period']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary))),
                        Expanded(flex: 19, child: Text('${r['rev']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['net']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textPrimary, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['roe']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald, fontFeatures: const [FontFeature.tabularFigures()]))),
                        Expanded(flex: 19, child: Text('${r['ocf']}', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]))),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 子功能 4：结构化研报档案（Markdown 导出 + 一键提取逻辑送入 AI 策略研究室）
  Widget _buildMemoPane(StudioPalette p, StudioStore s, JsonMap rep) {
    final name = '${rep['name'] ?? '贵州茅台'}';
    final sym = '${rep['symbol'] ?? s.currentResearchSymbol}';
    final memoObj = rep['memo'] is JsonMap ? rep['memo'] as JsonMap : const <String, dynamic>{};
    final thesis = '${rep['memo_thesis'] ?? memoObj['thesis'] ?? '标的具备显著现金流质量与低估值历史分位特征，适合作为低波动质量因子或红利底仓研究样本。'}';
    final quantHint = '${rep['memo_quant_hint'] ?? memoObj['quant_hint'] ?? '可提取「60日均线趋势过滤 + 波动率倒数定仓」送入 AI 策略研究室做全市场多标的回测验证。'}';
    final mdText = '# $name ($sym) 结构化投研备忘录\n\n## 1. 核心研究结论\n$thesis\n\n## 2. 量化策略提取思路\n$quantHint\n\n> 声明：本备忘录基于本地结构化快照自动生成，仅作技术研究参考，不构成投资建议。';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('结构化投研备忘录（Markdown 可导出）', style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w700, color: p.textPrimary)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StudioBtn(
                  p: p,
                  label: '⬇ 导出 Markdown',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: mdText));
                    s.showToast('✓ 已复制 $name 结构化 Markdown 研报至剪贴板');
                  },
                ),
                const SizedBox(width: 7),
                StudioBtn(
                  p: p,
                  label: '◎ 提取逻辑送入 AI 策略研究室 →',
                  variant: 'violet',
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  onTap: () {
                    s.pendingLabHint = '基于投研部「$name($sym)」研判：$quantHint';
                    s.selectNav(2);
                    s.showToast('✓ 已将量化选股逻辑注入 AI 策略研究室对话流');
                  },
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 11),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.isDark ? const Color(0xFF0A1120) : p.elevated,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: p.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('# $name（$sym）· 多智能体研究备忘录', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              const SizedBox(height: 12),
              _memoSection(p, '一、客观研究结论（Facts Only）', thesis),
              const SizedBox(height: 11),
              _memoSection(p, '二、可量化因子与回测假设', quantHint),
              const SizedBox(height: 11),
              _memoSection(p, '三、数据溯源与合规边界', '引用数据经由本机「数据枢纽」SparkData PIT 快照对齐；结论仅作个人技术验证与策略研发思路参考，绝不构成投资建议。'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _memoSection(StudioPalette p, String title, String body) {
    return Container(
      padding: const EdgeInsets.only(left: 11),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: p.cyanLine, width: 2.5))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w700, color: p.textPrimary)),
          const SizedBox(height: 3),
          Text(body, style: TextStyle(fontSize: 12.2, color: p.textSecondary, height: 1.65)),
        ],
      ),
    );
  }

  Widget _subTabBtn(StudioPalette p, int idx, String label) {
    final active = _subTab == idx;
    return InkWell(
      onTap: () => setState(() => _subTab = idx),
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? (p.isDark ? p.elevated : p.surface) : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: active ? p.cyanLine : Colors.transparent),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? (p.isDark ? const Color(0xFFCFFAFE) : p.brandAccent) : p.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _kpiBox(StudioPalette p, String k, String v, String s) {
    final compact = v.length > 8;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(fontSize: 10.8, color: p.textMuted)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              v,
              maxLines: 1,
              style: TextStyle(
                fontSize: compact ? 13.8 : 16.5,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.6, color: p.textSecondary)),
        ],
      ),
    );
  }
}
