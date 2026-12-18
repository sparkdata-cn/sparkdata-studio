import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import '../widgets/share_card_exporter.dart';
import '../widgets/studio_fx.dart';

/// 从本地 CSV 文件名中提取 6 位 A 股/ETF 代码并补全标准交易所前缀（北交所 92/8/4 优先于上交所 9）。
String inferSymbolFromCsvFilename(String filename) {
  final m = RegExp(r'(\d{6})').firstMatch(filename);
  if (m == null) return '';
  final code = m.group(1)!;
  if (code.startsWith('92') || code.startsWith('8') || code.startsWith('4')) {
    return 'XBSE:$code';
  }
  if (code.startsWith('6') || code.startsWith('5') || code.startsWith('9')) {
    return 'XSHG:$code';
  }
  return 'XSHE:$code';
}

/// 第 2 幕（纯手工专属）：「配好你的本机验真考场」
/// - 跳过所有 AI 模型与 API Key 配置，零打扰直达极客/手工策略玩家最关心的两件事：
///   1) 左区：A 股真实撮合成本（T+1 / 涨跌停 / 佣金 / 印花税 / 滑点）与本机零上传 CSV 行情挂载
///   2) 右区：6 关防坑验真考场闸门（实时联动并持久化至本机 SQLite `/api/v2/lab/gates`）
class JourneyAct2ManualLab extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;
  final VoidCallback onBack;
  final VoidCallback onSkipNext;
  final VoidCallback onConfirmNext;
  final VoidCallback onSaveReturnCockpit;

  const JourneyAct2ManualLab({
    super.key,
    required this.store,
    required this.p,
    required this.onBack,
    required this.onSkipNext,
    required this.onConfirmNext,
    required this.onSaveReturnCockpit,
  });

  @override
  State<JourneyAct2ManualLab> createState() => _JourneyAct2ManualLabState();
}

class _JourneyAct2ManualLabState extends State<JourneyAct2ManualLab> {
  bool _byodBusy = false;

  static const _gatePlainDesc = <String, String>{
    'ast': '静态查禁联网与偷看未来，底层必过',
    'oos_sharpe': '留出最后 20% 未见过行情真实考核',
    'max_dd': '最大回撤不破底线才算真稳健',
    'slippage_cagr': '实扣佣金、印花税与滑点后仍能赚钱',
    'corr': '防止重复买入同质策略，真分散风险',
    'dsr_prob': '多次调参自动扣分，挤掉运气水分',
  };

  String _gateDesc(JsonMap g) {
    final metric = '${g['metric'] ?? ''}';
    final th = (g['threshold'] as num?)?.toDouble() ?? 0.0;
    if (metric == 'max_dd' && th > 0) {
      return '最惨亏损不超 ${th.toStringAsFixed(0)}%，防止腰斩深套';
    }
    if (metric == 'slippage_cagr' && th > 0) {
      return '扣完税费滑点，年化仍达 ${th.toStringAsFixed(0)}%+';
    }
    return _gatePlainDesc[metric] ?? '按考场标准自动核验策略真实表现';
  }

  String _bpsLabel(dynamic v, String fallback) {
    final n = (v as num?)?.toDouble();
    if (n == null || n <= 0) return fallback;
    final clean = n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(1);
    return '万分之 $clean';
  }

  Future<void> _pickAndImportCsvWithConfirm(BuildContext context, StudioStore s) async {
    final picked = await pickLocalCsvFileText();
    if (picked == null || picked.text.isEmpty || !context.mounted) return;
    final guessedSym = inferSymbolFromCsvFilename(picked.name);
    final guessedName = picked.name.replaceAll(RegExp(r'\.csv$', caseSensitive: false), '').trim();
    final symCtrl = TextEditingController(text: guessedSym);
    final nameCtrl = TextEditingController(text: guessedName);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('act2_manual_csv_confirm_dialog'),
        backgroundColor: const Color(0xFF0E1B34),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0x5534D399), width: 1.2),
        ),
        title: const Text(
          '确认导入行情对应的股票',
          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Colors.white),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '文件：${picked.name}',
                style: const TextStyle(fontSize: 12.2, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('act2_manual_csv_sym_input'),
                controller: symCtrl,
                style: const TextStyle(fontSize: 13.5, color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '股票代码（如 300750 或 XSHG:600519）',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('act2_manual_csv_name_input'),
                controller: nameCtrl,
                style: const TextStyle(fontSize: 13.5, color: Colors.white),
                decoration: const InputDecoration(
                  labelText: '股票名称（选填）',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            key: const Key('act2_manual_csv_confirm_btn'),
            onPressed: () {
              if (symCtrl.text.trim().isEmpty) {
                s.showToast('请填写 6 位股票代码');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('确认导入'),
          ),
        ],
      ),
    );
    final finalSym = symCtrl.text.trim();
    final finalName = nameCtrl.text.trim();
    symCtrl.dispose();
    nameCtrl.dispose();
    if (confirmed != true || finalSym.isEmpty || !mounted) return;
    setState(() => _byodBusy = true);
    await s.importByodCsv(
      symbol: finalSym,
      name: finalName.isEmpty ? finalSym : finalName,
      csvText: picked.text,
      filename: picked.name,
    );
    if (mounted) setState(() => _byodBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final prof = s.activeMarketProfile;
    final gates = s.ensureGatesInitialized();
    final fair = s.evaluateGatesFairness();
    final isReturning = s.isQuickReturnToCockpit;

    final lotSize = (prof['lot_size'] as num?)?.toInt() ?? 100;
    final mainLimit = ((prof['main_limit_pct'] as num?)?.toDouble() ?? 10.0).toStringAsFixed(0);
    final growthLimit = ((prof['growth_limit_pct'] as num?)?.toDouble() ?? 20.0).toStringAsFixed(0);
    final commText = _bpsLabel(prof['commission_bps'], '万分之 3');
    final minComm = ((prof['min_commission_yuan'] as num?)?.toDouble() ?? 5.0).toStringAsFixed(0);
    final stampText = _bpsLabel(prof['sell_stamp_duty_bps'], '万分之 5');
    final slipText = _bpsLabel(prof['default_slippage_bps'], '万分之 5');

    final byodItems = objects(s.byodStatus['items']);
    final byodCount = (s.byodStatus['symbol_count'] as num?)?.toInt() ?? byodItems.length;
    final closedCount = gates.where((g) => g['enabled'] != false || g['locked'] == true).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(32, 10, 32, 14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 庄重宽字距主标题
                    ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFFFFFF), Color(0xFFFEF3C7), Color(0xFFFBBF24)],
                      ).createShader(bounds),
                      child: const Text(
                        '配好你的本机验真考场',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 31,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: 4.5,
                          height: 1.14,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      '人工为主模式：先核对 A 股真实交易费用与 6 关防坑线，代码全程留在本机',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14.5, color: Color(0xFF94A3B8), letterSpacing: 0.4),
                    ),
                    const SizedBox(height: 16),

                    // 中央左右双区：左「A 股真实撮合与本机隔离」 ｜ 右「6 关防坑验真考场」
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 920;
                        final leftPanel = _buildMarketSandboxPanel(
                          s: s,
                          lotSize: lotSize,
                          mainLimit: mainLimit,
                          growthLimit: growthLimit,
                          commText: commText,
                          minComm: minComm,
                          stampText: stampText,
                          slipText: slipText,
                          byodCount: byodCount,
                        );
                        final rightPanel = _buildGatesPanel(
                          s: s,
                          gates: gates,
                          closedCount: closedCount,
                          sssEligible: fair.sssEligible,
                        );
                        if (wide) {
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 46, child: leftPanel),
                                const SizedBox(width: 22),
                                Expanded(flex: 54, child: rightPanel),
                              ],
                            ),
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            leftPanel,
                            const SizedBox(height: 16),
                            rightPanel,
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // 底部固定操作栏
        Container(
          padding: const EdgeInsets.fromLTRB(32, 11, 32, 13),
          decoration: const BoxDecoration(
            color: Color(0xD9050B18),
            border: Border(top: BorderSide(color: Color(0x22F59E0B))),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1720),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _ghostBtn(
                    isReturning ? '← 返回主控台' : '← 返回重选协作方式',
                    isReturning ? widget.onSaveReturnCockpit : widget.onBack,
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isReturning) ...[
                        _ghostBtn(
                          '沿用默认考场，下一步 →',
                          widget.onSkipNext,
                          key: const Key('journey_manual_skip_btn'),
                        ),
                        _primaryBtn(
                          key: const Key('journey_manual_next_btn'),
                          label: '确认考场，下一步：连接数据 →',
                          width: 256,
                          onTap: () async {
                            await s.persistCustomGates();
                            widget.onConfirmNext();
                          },
                        ),
                      ] else ...[
                        _ghostBtn(
                          '继续检查数据连接 →',
                          widget.onConfirmNext,
                        ),
                        _primaryBtn(
                          key: const Key('journey_manual_save_return_btn'),
                          label: '✓ 保存考场并返回主控台',
                          width: 226,
                          onTap: () async {
                            await s.persistCustomGates();
                            widget.onSaveReturnCockpit();
                          },
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMarketSandboxPanel({
    required StudioStore s,
    required int lotSize,
    required String mainLimit,
    required String growthLimit,
    required String commText,
    required String minComm,
    required String stampText,
    required String slipText,
    required int byodCount,
  }) {
    return Container(
      key: const Key('act2_manual_market_panel'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x55F59E0B), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 24, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    'A 股真实交易规则',
                    style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0x28F59E0B),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0x70FBBF24)),
                    ),
                    child: const Text(
                      '实盘级扣费',
                      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: Color(0xFFFDE68A)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '按真实手续费和印花税算账，不虚报收益',
                style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8), height: 1.4),
              ),
              const SizedBox(height: 16),

              // 2×2 撮合硬参数展示卡
              Row(
                children: [
                  Expanded(
                    child: _metricTile(
                      icon: '📅',
                      label: '交易交割与涨跌停',
                      value: 'T+1 · $lotSize股一手',
                      sub: '主板 ±$mainLimit% · 创科 ±$growthLimit%',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _metricTile(
                      icon: '🧾',
                      label: '券商实扣佣金',
                      value: commText,
                      sub: '单笔最低 ¥$minComm · 双向计费',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _metricTile(
                      icon: '🏛',
                      label: '卖出印花税',
                      value: stampText,
                      sub: '仅卖出单边扣除，还原真实税负',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _metricTile(
                      icon: '📉',
                      label: '买卖成交价差',
                      value: slipText,
                      sub: '计入下单价差，防纸面虚高',
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 16),

          // 底部：本机隐私隔离 + 一键导入本地行情 CSV
          Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0x2610B981), Color(0x1E0EA5E9)],
              ),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: const Color(0x5534D399)),
            ),
            child: Row(
              children: [
                const Icon(Icons.shield_outlined, size: 24, color: Color(0xFF6EE7B7)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        byodCount > 0 ? '本机隔离运行 · 已挂载 $byodCount 份本地行情表' : '源码与交割单 100% 留在本机，绝不上传',
                        style: const TextStyle(fontSize: 14.2, fontWeight: FontWeight.w800, color: Color(0xFFD1FAE5)),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        '已有本地日线 CSV？现在就能挂载进本机考场',
                        style: TextStyle(fontSize: 12.8, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                InkWell(
                  key: const Key('act2_manual_import_csv_btn'),
                  onTap: _byodBusy ? null : () => _pickAndImportCsvWithConfirm(context, s),
                  borderRadius: BorderRadius.circular(9),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8.5),
                    decoration: BoxDecoration(
                      color: const Color(0x2E10B981),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0x8834D399)),
                    ),
                    child: Text(
                      _byodBusy ? '导入中…' : '📂 导入 CSV',
                      style: const TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricTile({
    required String icon,
    required String label,
    required String value,
    required String sub,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
      decoration: BoxDecoration(
        color: const Color(0x5A060E20),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x3094A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$icon $label',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.4, color: Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }

  Widget _buildGatesPanel({
    required StudioStore s,
    required List<JsonMap> gates,
    required int closedCount,
    required bool sssEligible,
  }) {
    return Container(
      key: const Key('act2_manual_gates_panel'),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(
        color: const Color(0xB809142A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x5538BDF8), width: 1.2),
        boxShadow: const [
          BoxShadow(color: Color(0x38020617), blurRadius: 24, offset: Offset(0, 10)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text(
                '6 关防坑验真考场',
                style: TextStyle(fontSize: 19.5, fontWeight: FontWeight.w900, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                decoration: BoxDecoration(
                  color: sssEligible ? const Color(0x2810B981) : const Color(0x28F59E0B),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: sssEligible ? const Color(0x7034D399) : const Color(0x70FBBF24),
                  ),
                ),
                child: Text(
                  sssEligible
                      ? '✦ $closedCount/${gates.length} 严苛闭合 · 可冲 SSS'
                      : '🔓 已放宽 · 最高封顶 A 级',
                  style: TextStyle(
                    fontSize: 12.4,
                    fontWeight: FontWeight.w800,
                    color: sssEligible ? const Color(0xFF6EE7B7) : const Color(0xFFFDE68A),
                  ),
                ),
              ),
              const Spacer(),
              InkWell(
                key: const Key('act2_manual_reset_gates_btn'),
                onTap: () => s.resetDefaultGates(),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                  decoration: BoxDecoration(
                    color: const Color(0x18FFFFFF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0x3494A3B8)),
                  ),
                  child: const Text(
                    '↺ 恢复默认',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFCBD5E1)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '粘贴自己或外部 AI 写的策略代码后，系统将依次闯过以下关卡验真（点击可按需开关）',
            style: TextStyle(fontSize: 13.5, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 14),

          // 2 列 × 3 行 舒展大卡
          Column(
            children: [
              for (int i = 0; i < gates.length; i += 2) ...[
                if (i > 0) const SizedBox(height: 11),
                Row(
                  children: [
                    Expanded(child: _gateCard(s, gates[i], i + 1)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: (i + 1 < gates.length)
                          ? _gateCard(s, gates[i + 1], i + 2)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _gateCard(StudioStore s, JsonMap g, int index) {
    final id = '${g['id'] ?? ''}';
    final name = '${g['name'] ?? '考场关卡'}';
    final locked = g['locked'] == true || '${g['metric'] ?? ''}' == 'ast';
    final enabled = locked || g['enabled'] != false;

    return InkWell(
      key: Key('act2_manual_gate_$id'),
      onTap: locked ? null : () => s.toggleGateOpen(id),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: locked
              ? const Color(0x2810B981)
              : (enabled ? const Color(0x242563EB) : const Color(0x46060D1E)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: locked
                ? const Color(0x7834D399)
                : (enabled ? const Color(0x7838BDF8) : const Color(0x3094A3B8)),
            width: enabled ? 1.25 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: locked
                        ? const Color(0x3610B981)
                        : (enabled ? const Color(0x3638BDF8) : const Color(0x2494A3B8)),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '$index',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: locked
                          ? const Color(0xFF6EE7B7)
                          : (enabled ? const Color(0xFF7DD3FC) : const Color(0xFF94A3B8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: enabled ? Colors.white : const Color(0xFF94A3B8),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: locked
                        ? const Color(0x2E10B981)
                        : (enabled ? const Color(0x2838BDF8) : const Color(0x24F59E0B)),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    locked ? '🔒 必过' : (enabled ? '✓ 把关' : '暂跳过'),
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w800,
                      color: locked
                          ? const Color(0xFF6EE7B7)
                          : (enabled ? const Color(0xFFBAE6FD) : const Color(0xFFFDE68A)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _gateDesc(g),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.8,
                color: enabled ? const Color(0xFFCBD5E1) : const Color(0xFF64748B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ghostBtn(String label, VoidCallback? onTap, {Key? key}) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0x18FFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x3694A3B8)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.4,
            fontWeight: FontWeight.w700,
            color: onTap == null ? const Color(0xFF64748B) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
    );
  }

  Widget _primaryBtn({
    Key? key,
    required String label,
    required double width,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: width,
      child: SheenHeroButton(
        key: key,
        height: 44,
        enabled: true,
        showSheen: true,
        gradientColors: const [Color(0xFFD97706), Color(0xFFEA580C), Color(0xFF10B981)],
        borderColor: const Color(0xB8FDE68A),
        shadowColor: const Color(0x66D97706),
        onTap: onTap,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.8, fontWeight: FontWeight.w900, color: Colors.white),
        ),
      ),
    );
  }
}
