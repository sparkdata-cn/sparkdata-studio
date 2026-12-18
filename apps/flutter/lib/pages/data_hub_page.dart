import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_fx.dart';
import 'journey_act3_data_hub.dart';

/// 2. 数据采集（紧凑一屏 5 卡布局，零重复登录催促、零多余小字噪音）：
/// - 1 号卡：顶部通道状态条（取消右上角重复「一键登录 SparkData」按钮）
/// - 2 号卡（核心）：与前面配置旅程 1:1 拉齐的数据枢纽舞台（错落 8 实卡 + 2 施工虚卡 + 玻璃光缆 + 3D 三齿轮引擎 + 上下标签卡 + 3 路输出）
/// - 3 号卡：紧凑 4×2 SparkData 8 大数据包（极窄高度，按需一键开关/解锁）
/// - 4 号卡：紧凑本地行情表格（CSV / Parquet）挂载与导入
/// - 5 号卡：底部折叠开发者同源 Python SDK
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

  final _byodDirCtrl = TextEditingController();
  final _byodSymCtrl = TextEditingController(text: 'XSHG:600519');
  final _byodNameCtrl = TextEditingController(text: '贵州茅台');
  bool _byodBusy = false;

  @override
  void initState() {
    super.initState();
    final initDir = '${widget.store.byodStatus['directory'] ?? widget.store.byodStatus['dir_path'] ?? ''}'.trim();
    if (initDir.isNotEmpty) {
      _byodDirCtrl.text = initDir;
    }
  }

  @override
  void dispose() {
    _byodDirCtrl.dispose();
    _byodSymCtrl.dispose();
    _byodNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final hubState = s.dataHubState;
    final isRunning = hubState == 'running';
    final isFault = hubState == 'fault';

    final rawModules = objects(s.dataHub['modules']);
    final matrixItems = rawModules.isNotEmpty
        ? rawModules
        : <JsonMap>[
            {'code': 'basic', 'name': '基础行情', 'ops': 27, 'unlocked': true, 'enabled': true, 'desc': '算上分红送股的真实日线、停复牌与交易日'},
            {'code': 'financial', 'name': '财报基本面', 'ops': 41, 'unlocked': false, 'enabled': false, 'desc': '三大财报，按真实发布日对齐不穿越(PIT)'},
            {'code': 'index_sector', 'name': '大盘与板块', 'ops': 35, 'unlocked': false, 'enabled': false, 'desc': '指数成分权重与申万行业分类'},
            {'code': 'capital', 'name': '主力与两融', 'ops': 14, 'unlocked': false, 'enabled': false, 'desc': '个股/板块资金进出、融资融券与龙虎榜'},
            {'code': 'valuation', 'name': '贵不贵与波动', 'ops': 12, 'unlocked': false, 'enabled': false, 'desc': '市盈率/市净率历史高低位与股息率'},
            {'code': 'fund', 'name': '基金与 ETF', 'ops': 50, 'unlocked': false, 'enabled': false, 'desc': '公募与 ETF 净值、折溢价及前十大重仓'},
            {'code': 'research', 'name': '机构与评级', 'ops': 10, 'unlocked': false, 'enabled': false, 'desc': '机构盈利预测汇总与调研纪要'},
            {'code': 'intraday', 'name': '盘中分钟线', 'ops': 8, 'unlocked': false, 'enabled': false, 'desc': '盘中分钟级价格走势与成交额'},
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
    final poolCnt = s.stockPoolSymbols.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ==================== 1 号卡片：极简通栏状态条（已取消右上角「一键登录 SparkData」按钮） ====================
              Container(
                key: const Key('data_hub_card_1'),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [dsSoft, p.surface],
                    stops: const [0.0, 0.55],
                  ),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: dsBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 9,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          isRunning || isFault
                              ? PulsingBeacon(color: dsColor, size: 7)
                              : StudioDot(color: dsColor, size: 7),
                          Text(
                            'SparkData 官方数据采集通道',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                          ),
                          MiniTag.tone(
                            p,
                            isRunning ? '核验中…' : '${ds['label']}',
                            isRunning ? 'cyan' : dsTone,
                          ),
                          Text(
                            '股票池 $poolCnt 只本地缓存',
                            style: TextStyle(fontSize: 12, color: dsTone == 'red' ? p.coral : p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    StudioBtn(
                      p: p,
                      label: '🎯 我的股票池 ($poolCnt)',
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      onTap: () => s.selectNav(0),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),

              // ==================== 2 号卡片（核心）：与前面旅程 1:1 拉齐的数据枢纽舞台 ====================
              JourneyAct3DataHub(
                store: s,
                p: p,
                embedded: true,
                embeddedCanvasHeight: 348,
              ),
              const SizedBox(height: 8),

              // 人工为主模式下：本地 CSV / Parquet 行情挂载紧挨数据枢纽前置展示
              if (s.collabMode == 'manual') ...[
                _buildByodPanel(context, p, s),
                const SizedBox(height: 8),
              ],

              // ==================== 3 号卡片：大幅做窄高度的 4×2 SparkData 8 大数据包 ====================
              StudioPanel(
                key: const Key('data_hub_card_3'),
                p: p,
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'SparkData 8 大数据包',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
                        ),
                        Text(
                          '$enabledCount/$totalMod 已开启 · 共 $totalOps 个接口',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: enabledCount == totalMod ? p.emerald : p.amber,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final cols = box.maxWidth < 680 ? 2 : 4;
                        return GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: matrixItems.length,
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 7,
                            mainAxisExtent: 44,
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
                              waitDuration: const Duration(milliseconds: 300),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                                decoration: BoxDecoration(
                                  color: enabled ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.50 : 0.72) : p.elevated,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: enabled
                                        ? p.emeraldLine
                                        : (unlocked ? p.cyanLine : p.borderSubtle),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: p.textPrimary),
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            '$ops接口',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: p.textMuted,
                                              fontFeatures: const [FontFeature.tabularFigures()],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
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
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: enabled
                                              ? p.surface
                                              : (unlocked ? p.ctaBg : p.amberSoft),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: enabled
                                                ? p.emeraldLine
                                                : (unlocked ? Colors.transparent : p.amberLine),
                                          ),
                                        ),
                                        child: Text(
                                          enabled ? '已开启' : (unlocked ? '开启' : '接通'),
                                          style: TextStyle(
                                            fontSize: 11.2,
                                            fontWeight: FontWeight.w800,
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
              const SizedBox(height: 8),

              // ==================== 4 号卡片：紧凑保留本地行情表格（CSV / Parquet）挂载 ====================
              if (s.collabMode != 'manual') ...[
                _buildByodPanel(context, p, s),
                const SizedBox(height: 8),
              ],

              // ==================== 5 号卡片：底部折叠开发者 Python SDK ====================
              StudioDisclosure(
                p: p,
                title: '</> 开发者同源 Python SDK（pip install sparkdata>=0.3.0）',
                summary: '展开复制代码',
                child: Container(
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
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        color: p.codeHeader,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('fetch_bars.py', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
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
                      const Padding(
                        padding: EdgeInsets.fromLTRB(13, 10, 13, 10),
                        child: SelectableText(
                          _sdkSnippet,
                          style: TextStyle(fontFamily: 'Consolas', fontSize: 12, height: 1.5, color: Color(0xFFE4E4E7)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildByodPanel(BuildContext context, StudioPalette p, StudioStore s) {
    final byod = s.byodStatus;
    final items = objects(byod['items'] ?? byod['symbols']);
    final dirPath = '${byod['directory'] ?? byod['dir_path'] ?? byod['path'] ?? ''}'.trim();
    final symCount = (byod['symbol_count'] as num? ?? byod['mounted_symbols_count'] as num?)?.toInt() ?? items.length;
    final totalBars = (byod['total_bars'] as num? ?? byod['bar_count'] as num?)?.toInt() ??
        items.fold<int>(0, (acc, e) => acc + ((e['bar_count'] as num? ?? e['bars'] as num? ?? 0).toInt()));
    final hasByod = byod['enabled'] == true || dirPath.isNotEmpty || symCount > 0;

    return StudioPanel(
      key: const Key('data_hub_card_4'),
      p: p,
      borderColor: hasByod ? p.emeraldLine : p.borderSubtle,
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '📂 本地行情表格（CSV / Parquet）',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(width: 10),
              Text(
                hasByod ? '● 已导入 $symCount 只 · $totalBars 天' : '0 只',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: hasByod ? p.emerald : p.textMuted),
              ),
              const Spacer(),
              if (hasByod)
                StudioBtn(
                  p: p,
                  label: '清空',
                  variant: 'coral',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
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
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (ctx, box) {
              final dirRow = Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _byodDirCtrl,
                        style: TextStyle(fontSize: 12, color: p.textPrimary),
                        decoration: InputDecoration(
                          hintText: '本地目录路径（如 ./my_market_bars）',
                          hintStyle: TextStyle(fontSize: 11.8, color: p.textMuted),
                          isDense: true,
                          filled: true,
                          fillColor: p.input,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  StudioBtn(
                    p: p,
                    label: _byodBusy ? '挂载中…' : '挂载目录',
                    variant: 'cta',
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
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
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _byodSymCtrl,
                        style: TextStyle(fontSize: 12, color: p.textPrimary),
                        decoration: InputDecoration(
                          hintText: '代码 600519',
                          isDense: true,
                          filled: true,
                          fillColor: p.input,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    flex: 4,
                    child: SizedBox(
                      height: 34,
                      child: TextField(
                        controller: _byodNameCtrl,
                        style: TextStyle(fontSize: 12, color: p.textPrimary),
                        decoration: InputDecoration(
                          hintText: '名称 贵州茅台',
                          isDense: true,
                          filled: true,
                          fillColor: p.input,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  StudioBtn(
                    p: p,
                    label: '📂 导入 CSV',
                    variant: 'emerald',
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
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

              if (box.maxWidth >= 900) {
                return Row(
                  children: [
                    Expanded(flex: 46, child: dirRow),
                    const SizedBox(width: 12),
                    Expanded(flex: 54, child: csvRow),
                  ],
                );
              }
              return Column(
                children: [
                  dirRow,
                  const SizedBox(height: 8),
                  csvRow,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
