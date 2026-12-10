part of '../ai_lab_page.dart';

extension _AiLabWorkshops on _AiLabPageState {
  Future<void> _runHandcraftEvaluate(StudioStore s) async {
    if (_hcRunning) return;
    final code = _hcCodeCtrl.text.trim();
    if (code.isEmpty) {
      _update(() => _hcError = '请先粘贴或上传您的 Python 策略脚本，或点击「📋 标准模板」体验。');
      return;
    }
    _update(() {
      _hcRunning = true;
      _hcError = null;
      _hcResult = null;
    });
    final activeMods = _effectiveSelectedModules().map((m) => '${m['code'] ?? 'basic'}').toList();
    if (activeMods.isEmpty) activeMods.add('basic');
    try {
      final res = await s.evaluateHandcraftStrict(
        name: _hcNameCtrl.text.trim(),
        symbol: _selectedSymbol,
        code: code,
        lookback: _hcLookback,
        stopLoss: _hcStopLoss,
        dataModules: activeMods,
        commit: _hcAutoMint,
      );
      if (!mounted) return;
      _codeCtrl.text = code;
      final outMap = res['outcome'] is JsonMap ? res['outcome'] as JsonMap : null;
      final mintable = _isResultMintable(outMap ?? res, outerRes: res);
      _update(() {
        _hcRunning = false;
        _hcResult = res;
        if (mintable) {
          _hcRevealNonce += 1;
        } else {
          _hcError = _resolveMintBlockReason(outMap ?? res, outerRes: res);
        }
      });
    } catch (e) {
      if (!mounted) return;
      _update(() {
        _hcRunning = false;
        _hcError = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _runHandcraftAdapt(StudioStore s) async {
    if (_hcAdapting || _hcRunning) return;
    final raw = _hcCodeCtrl.text.trim();
    if (raw.isEmpty) {
      s.showToast('请先在代码框粘贴外部策略代码（如 Backtrader / 聚宽 / QMT 片段）');
      return;
    }
    _update(() {
      _hcAdapting = true;
      _hcAdaptNote = null;
      _hcError = null;
    });
    try {
      final res = await s.adaptHandcraftCodeStrict(rawCode: raw, targetModel: _effectiveWriter);
      if (!mounted) return;
      final adapted = '${res['adapted_code'] ?? ''}'.trim();
      _update(() {
        _hcAdapting = false;
        if (adapted.isNotEmpty) {
          _hcCodeCtrl.text = adapted;
        }
        _hcAdaptNote = '✨ 已由「${res['provider_used'] ?? _effectiveWriter}」转译完成：${res['summary'] ?? '符合标准契约'}${res['ast_passed'] == true ? '（AST 预检已通过）' : '（请检查 AST 提示）'}';
      });
      s.showToast('✨ 外部脚本已转译为标准策略格式，可直接点击「隔离沙箱鉴定并铸卡」');
    } catch (e) {
      if (!mounted) return;
      _update(() {
        _hcAdapting = false;
        _hcError = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  /// 手搓卡牌左栏（本机隐私承诺 + 上传/模板/AI转译 + 代码台 + 参数 + 46px 立体扫光主按钮）。
  Widget _buildHandcraftLeftBody(
    StudioPalette p,
    StudioStore s,
    Map<String, String> symbolOptions,
    List<JsonMap> hubModules,
    Set<String> enabledCodes,
    List<JsonMap> effectiveDeps,
  ) {
    final codeText = _hcCodeCtrl.text;
    final lineCount = codeText.isEmpty ? 0 : codeText.split('\n').length;
    final kbText = (codeText.length / 1024.0).toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MiniTag.tone(p, '🔒 本机离线沙箱鉴定 · 源码永不上传云端', 'green'),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                StudioBtn(
                  p: p,
                  label: '📂 上传 .py',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _hcRunning
                      ? null
                      : () async {
                          final picked = await pickLocalPythonScriptText();
                          if (picked == null) return;
                          _update(() {
                            _hcCodeCtrl.text = picked.code;
                            final clean = picked.name.replaceAll(RegExp(r'\.(py|txt)$', caseSensitive: false), '');
                            if (clean.isNotEmpty) _hcNameCtrl.text = clean;
                            _hcError = null;
                            _hcResult = null;
                          });
                          s.showToast('✓ 已从本机载入脚本：${picked.name}');
                        },
                ),
                StudioBtn(
                  p: p,
                  label: '📋 标准模板',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _hcRunning
                      ? null
                      : () {
                          _update(() {
                            _hcCodeCtrl.text = _AiLabPageState._handcraftTemplate;
                            _hcError = null;
                            _hcResult = null;
                          });
                          s.showToast('✓ 已填入 20 行标准因果策略模板');
                        },
                ),
                Tooltip(
                  message: '将 Backtrader / 聚宽 / QMT 等脚本发往您自有模型网关转译为标准契约',
                  child: StudioBtn(
                    p: p,
                    label: _hcAdapting ? 'AI 转译中…' : '✨ AI 转译标准格式',
                    variant: 'violet',
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    onTap: (_hcRunning || _hcAdapting) ? null : () => _runHandcraftAdapt(s),
                  ),
                ),
              ],
            ),
          ],
        ),
        if (_hcAdaptNote != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
            decoration: BoxDecoration(
              color: p.violetSoft,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.violetLine),
            ),
            child: Text(_hcAdaptNote!, style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.textPrimary)),
          ),
        ],
        const SizedBox(height: 10),

        Container(
          decoration: BoxDecoration(
            color: p.codeBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.isDark ? p.borderStrong : const Color(0xFF2B3A50)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                color: p.codeHeader,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'handcraft_strategy.py  (def generate_signals(bars, params):)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Consolas', fontSize: 10.6, color: Color(0xFF94A3B8)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('$lineCount 行 · $kbText KB / 16KB', style: const TextStyle(fontFamily: 'Consolas', fontSize: 10.4, color: Color(0xFF6EE7B7))),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                child: TextField(
                  controller: _hcCodeCtrl,
                  enabled: !_hcRunning,
                  maxLines: 11,
                  minLines: 9,
                  onChanged: (_) => _update(() {}),
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.6, color: Color(0xFFE4E4E7), height: 1.48),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: '粘贴您的 Python 策略源码（或点击上方「📂 上传 .py」「📋 标准模板」）…',
                    hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 11.4),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        Row(
          children: [
            Expanded(
              flex: 42,
              child: TextField(
                controller: _hcNameCtrl,
                enabled: !_hcRunning,
                style: TextStyle(fontSize: 12, color: p.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '手搓策略卡名称',
                  labelStyle: TextStyle(fontSize: 11, color: p.textMuted),
                  filled: true,
                  fillColor: p.input,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 32,
              child: DropdownButtonFormField<String>(
                initialValue: symbolOptions.containsKey(_selectedSymbol) ? _selectedSymbol : null,
                isExpanded: true,
                isDense: true,
                decoration: InputDecoration(
                  labelText: '验真标的',
                  labelStyle: TextStyle(fontSize: 11, color: p.textMuted),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  filled: true,
                  fillColor: p.input,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: p.textPrimary),
                items: symbolOptions.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: _hcRunning
                    ? null
                    : (v) {
                        if (v != null) _update(() => _selectedSymbol = v);
                      },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 26,
              child: InkWell(
                onTap: _hcRunning ? null : () => _update(() => _hcAutoMint = !_hcAutoMint),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: _hcAutoMint ? p.emeraldSoft : p.input,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _hcAutoMint ? p.emeraldLine : p.borderStrong),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _hcAutoMint ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                        size: 15,
                        color: _hcAutoMint ? p.emerald : p.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '过审自动铸卡',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('参数：回看', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
            for (final lb in const [10, 20, 40, 60])
              InkWell(
                onTap: _hcRunning ? null : () => _update(() => _hcLookback = lb),
                borderRadius: BorderRadius.circular(99),
                child: MiniTag.tone(p, '${lb}d', _hcLookback == lb ? 'cyan' : 'muted'),
              ),
            const SizedBox(width: 4),
            Text('止损', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
            for (final sl in const [0.06, 0.08, 0.10, 0.12])
              InkWell(
                onTap: _hcRunning ? null : () => _update(() => _hcStopLoss = sl),
                borderRadius: BorderRadius.circular(99),
                child: MiniTag.tone(p, '${(sl * 100).round()}%', (_hcStopLoss - sl).abs() < 0.005 ? 'violet' : 'muted'),
              ),
          ],
        ),
        const SizedBox(height: 11),

        SheenHeroButton(
          height: 46,
          enabled: !_hcRunning,
          showSheen: !_hcRunning,
          gradientColors: p.isDark
              ? const [Color(0xFF4F46E5), Color(0xFF7C3AED), Color(0xFF059669)]
              : const [Color(0xFF2456A6), Color(0xFF6D28D9), Color(0xFF187648)],
          borderColor: p.isDark ? const Color(0xAA34D399) : const Color(0x998B5CF6),
          shadowColor: p.isDark ? const Color(0x707C3AED) : const Color(0x4D2456A6),
          onTap: _hcRunning ? null : () => _runHandcraftEvaluate(s),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_hcRunning) ...[
                const Text(
                  '✦ 本机隔离沙箱鉴定与评级铸卡中',
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w900, color: Colors.white),
                ),
                const SizedBox(width: 8),
                const ThinkingPulseDots(color: Color(0xFFFEF08A), size: 5.4),
              ] else
                Text(
                  _hcAutoMint ? '⚡ 隔离沙箱鉴定并自动铸卡入库' : '⚡ 隔离沙箱鉴定评级（仅体检不入库）',
                  style: const TextStyle(fontSize: 13.6, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.25),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 手搓卡牌右栏（4 步契约指引 / 沙箱进度条 / 证据受限真实原因拦截 / 策略证据验印 + 6 闸门体检单）。
  Widget _buildHandcraftRightPanel(StudioPalette p, StudioStore s, {bool embedded = false}) {
    final res = _hcResult;
    final out = res?['outcome'] is JsonMap ? res!['outcome'] as JsonMap : null;
    final canMint = res != null && _isResultMintable(out ?? res, outerRes: res);
    final gates = objects(out?['gate_results']);
    final committedId = '${res?['committed_id'] ?? ''}';
    final mintedCard = res?['minted_card'] is JsonMap ? res!['minted_card'] as JsonMap : null;

    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('🏅 手搓策略鉴定单 & 策略证据验印台', style: TextStyle(fontSize: 14.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  MiniTag.tone(p, 'AST · 无未来函数 · 证据定级', 'gold'),
                  ConceptTooltip(p: p, term: '证据等级'),
                  ConceptTooltip(p: p, term: 'PIT'),
                ],
              ),
              if (res != null && canMint)
                MiniTag.tone(
                  p,
                  '评定：${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}',
                  StrategyTierSpec.miniTagTone('${res['suggested_tier'] ?? 'B'}'),
                ),
            ],
          ),
          const SizedBox(height: 13),

          if (_hcRunning) ...[
            AnticipationProgressBar(
              p: p,
              accentStart: p.violet,
              accentEnd: p.emerald,
              stages: const [
                '① AST 静态白名单扫描（拦截越权模块与反射逃逸）',
                '② bars[:-10] 因果差分检测（严防未来函数穿帮）',
                '③ A 股 T+1 / 涨跌停 / 停牌 / 滑点 / 印花税撮合',
                '④ 6 重硬闸门 + DSR 防过拟合定级与策略证据验印',
              ],
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.violetLine),
              ),
              child: Text(
                '正在隔离 Python 子进程中真实跑通您的手搓脚本（零环境变量密钥透传 · 15s 超时保护），鉴定完成后将立即呈现证据链指标与策略证据验印结果…',
                style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.5),
              ),
            ),
          ] else if (_hcError != null || (res != null && !canMint)) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.coralSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.coralLine, width: 1.4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PulsingBeacon(color: p.coral, size: 7),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '🚨 证据与安全门禁拦截（已禁止铸卡入库）',
                          style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w900, color: p.coral),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _hcError ?? _resolveMintBlockReason(out ?? res, outerRes: res),
                    style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.isDark ? const Color(0xFFFFE4E6) : p.textPrimary, height: 1.5),
                  ),
                  if (res != null) ...[
                    const SizedBox(height: 10),
                    _buildEvidenceChainStrip(p, out ?? res, outerRes: res),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      StudioBtn(
                        p: p,
                        label: '🚫 铸卡按钮已禁用（证据未达标）',
                        onTap: null,
                      ),
                      StudioBtn(
                        p: p,
                        label: '🤖 送入「03 策略闯关」让 AI 帮我修复 →',
                        variant: 'cta',
                        onTap: () {
                          final reason = _hcError ?? _resolveMintBlockReason(out ?? res, outerRes: res);
                          _update(() {
                            _codeCtrl.text = _hcCodeCtrl.text;
                            _chatCtrl.text = '请帮我修复这段手搓脚本的拦截问题并冲刺 6 闸门：$reason';
                            _dnaMode = 'lego';
                          });
                          s.showToast('✓ 已把源码与诊断送入对话区，点击「▶ 启动有界研发」即可让 AI 自动修复闯关');
                        },
                      ),
                      StudioBtn(
                        p: p,
                        label: '📋 重置为标准安全模板',
                        onTap: () => _update(() {
                          _hcCodeCtrl.text = _AiLabPageState._handcraftTemplate;
                          _hcError = null;
                          _hcResult = null;
                        }),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ] else if (res != null && canMint && out != null) ...[
            _buildEvidenceChainStrip(p, out, outerRes: res),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8.5),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [p.emeraldSoft, p.goldSoft]),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.goldLine, width: 1.2),
              ),
              child: Row(
                children: [
                  const Text('🏆', style: TextStyle(fontSize: 16)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      committedId.isNotEmpty
                          ? '手搓鉴定通过 · 评定「${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}」并已自动铸卡入库！（默认待启动 · 0% 配额）'
                          : '手搓鉴定通过 · 客观评定为「${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}」（未勾选自动铸卡）',
                      style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GachaMintedCardReveal(
                  key: ValueKey('hc_gacha_${committedId}_$_hcRevealNonce'),
                  card: mintedCard ??
                      {
                        'name': '${res['evaluated_name'] ?? _hcNameCtrl.text}',
                        'tier': '${res['suggested_tier'] ?? 'S'}',
                        'cagr': out['cagr_pct'] ?? 0.0,
                        'oos_sharpe': out['oos_sharpe'] ?? 0.0,
                        'max_dd': out['max_drawdown_pct'] ?? 0.0,
                        'spark_points': objects(out['curve']).map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList(),
                      },
                  badgePrefix: '原创',
                  ribbonText: committedId.isNotEmpty ? '🛠 手搓原创已入库' : '🛠 鉴定通过可入库',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 5,
                        children: [
                          MiniTag.tone(p, '年化 ${((out['cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', (out['cagr_pct'] as num? ?? 0) >= 0 ? 'green' : 'red'),
                          MiniTag.tone(p, 'OOS 夏普 ${(out['oos_sharpe'] as num? ?? 0).toStringAsFixed(2)}', 'cyan'),
                          MiniTag.tone(p, '最大回撤 ${(out['max_drawdown_pct'] as num? ?? 0).toStringAsFixed(1)}%', 'amber'),
                          MiniTag.tone(p, 'DSR ${(out['dsr_prob'] as num? ?? 0).toStringAsFixed(2)}', 'violet'),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text('6 重硬闸门逐关体检单：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary)),
                      const SizedBox(height: 6),
                      ...gates.map((g) {
                        final ok = g['passed'] == true;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(
                            color: ok ? p.emeraldSoft.withValues(alpha: 0.45) : p.amberSoft.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: ok ? p.emeraldLine : p.amberLine),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  '${ok ? '✓' : '△'} ${g['name'] ?? ''}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ok ? p.emerald : p.amber),
                                ),
                              ),
                              Text(
                                '${g['actual_label'] ?? ''} (${g['rule_label'] ?? ''})',
                                style: TextStyle(fontSize: 10.4, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Builder(
              builder: (_) {
                final hcTierReport = res['tier_report'] is JsonMap
                    ? res['tier_report'] as JsonMap
                    : StrategyTierSpec.resolveTierReport({
                        ...out,
                        'tier': res['suggested_tier'] ?? 'B',
                        'cagr': out['cagr_pct'],
                        'max_dd': out['max_drawdown_pct'],
                      });
                return TierPromotionRadar(
                  p: p,
                  compact: true,
                  tierReport: hcTierReport,
                  onSprintUpgrade: () {
                    final nextTier = '${hcTierReport['next_tier'] ?? ''}'.trim();
                    if (nextTier == '👑 王冠 SSS') {
                      s.showToast('当前手搓卡已达 SSS 传说上限！前往策略资产库启动满 30 交易日孵化即可加冕王冠 SSS');
                      return;
                    }
                    final hint = '${hcTierReport['upgrade_prompt_hint'] ?? ''}'.trim();
                    final missing = (hcTierReport['missing_requirements'] as List?)
                            ?.map((e) => '$e')
                            .join('；') ??
                        '';
                    _update(() {
                      _codeCtrl.text = _hcCodeCtrl.text;
                      _chatCtrl.text = hint.isNotEmpty
                          ? hint
                          : '请基于我的手搓原创脚本定向攻克晋升 $nextTier 级的差值短板：$missing。保留核心逻辑，严禁未来函数。';
                      _dnaMode = 'lego';
                    });
                    s.showToast('🔥 已携带手搓源码切入共创区，点击「▶ 送入闯关」即可让 AI 自动优化冲刺 $nextTier');
                  },
                );
              },
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 7,
              children: [
                if (committedId.isNotEmpty)
                  StudioBtn(
                    p: p,
                    label: '🏆 前往策略资产库查看新卡 →',
                    variant: 'gold',
                    onTap: () => s.jumpToStrategyCard(committedId),
                  ),
                if (out['all_gates_passed'] != true)
                  StudioBtn(
                    p: p,
                    label: '⚔ 带进「03 策略闯关」让 AI 打磨冲刺 SSS',
                    variant: 'cta',
                    onTap: () {
                      final failedNames = gates.where((g) => g['passed'] != true).map((g) => '${g['name']}').join('、');
                      _update(() {
                        _codeCtrl.text = _hcCodeCtrl.text;
                        _chatCtrl.text = '请基于我的手搓原创脚本重点优化未通过的闸门（$failedNames），保留核心逻辑并冲刺全过闸 SSS';
                        _dnaMode = 'lego';
                      });
                      s.showToast('✓ 已携带手搓源码切回共创区，点击「▶ 启动有界研发」即可自动优化冲刺 SSS');
                    },
                  ),
              ],
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('手搓原创脚本 → 鉴定铸卡 4 步流程', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(height: 10),
                  _traceRow(p, '① 写入或上传 .py 脚本（入口 def generate_signals(bars, params):）', '支持 AI 转译', p.cyan),
                  const SizedBox(height: 8),
                  _traceRow(p, '② 本机隔离沙箱执行 AST 白名单安审 + 截断复算严查未来函数', '硬红线必检', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '③ 真实 A 股 T+1 / 涨跌停 / 停牌 / 滑点与佣金印花税撮合', '0 额度消耗', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '④ 6 重硬闸门 + DSR 客观证据定级（B / A / S / SS / SSS）并执行策略证据验印入库', '🛠 手搓原创', p.gold),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.cyanSoft.withValues(alpha: p.isDark ? 0.35 : 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.cyanLine),
              ),
              child: Text(
                '💡 小贴士：已开通「估值与因子 / 财务与基本面」原料卡时，个股日线 bars[i] 会按披露日 PIT 严格因果注入 pe_ttm / pb / roe_pit / rev_yoy_pit 真实字段，手搓脚本可直接通过 bars[i].get("pe_ttm") 调用。',
                style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.5),
              ),
            ),
          ],
        ],
      );
    if (embedded) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.elevated.withValues(alpha: p.isDark ? 0.55 : 0.7),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.borderSubtle),
        ),
        child: body,
      );
    }
    return StudioPanel(p: p, padding: const EdgeInsets.all(20), child: body);
  }

  /// 执行多标的 ETF/股票横截面轮动回测（2~30 只标的公共交易日对齐 + 沙箱无未来函数检测）。
  Future<void> _runPortfolioBacktest(StudioStore s) async {
    if (_pfRunning) return;
    if (_pfSelectedSymbols.length < 2 || _pfSelectedSymbols.length > 30) {
      _update(() => _pfError = '请至少勾选 2 只、最多 30 只标的参与横截面轮动回测');
      return;
    }
    final code = _pfCodeCtrl.text.trim();
    if (code.isEmpty) {
      _update(() => _pfError = '请先编写或填入标准 def generate_weights(universe_bars, params) 轮动代码');
      return;
    }
    _update(() {
      _pfRunning = true;
      _pfError = null;
    });
    try {
      final res = await s.runPortfolioBacktestStrict(
        symbols: _pfSelectedSymbols.toList(),
        code: code,
        lookback: _pfLookback,
        topK: _pfTopK.clamp(1, _pfSelectedSymbols.length),
        rebalanceDays: _pfRebalDays,
        cardName: _pfNameCtrl.text.trim(),
        commit: _pfAutoMint,
      );
      if (!mounted) return;
      final mintable = _isResultMintable(
        res['outcome'] is JsonMap ? res['outcome'] as JsonMap : res,
        outerRes: res,
      );
      _update(() {
        _pfRunning = false;
        _pfResult = res;
        _pfError = mintable
            ? null
            : _resolveMintBlockReason(
                res['outcome'] is JsonMap ? res['outcome'] as JsonMap : res,
                outerRes: res,
              );
        _pfRevealNonce += 1;
      });
    } catch (e) {
      if (!mounted) return;
      _update(() {
        _pfRunning = false;
        _pfError = '$e';
      });
    }
  }

  /// 多标的 ETF/股票横截面轮动左栏（支持 2~30 只标的勾选 + 快捷篮子预设 + Top-K/调仓周期 + 契约编辑器）。
  Widget _buildPortfolioLeftBody(StudioPalette p, StudioStore s, Map<String, String> symbolOptions) {
    final allSyms = Map<String, String>.from(symbolOptions);
    const expandedUniverse = <String, String>{
      'XSHG:510300': '沪深300ETF (510300)',
      'XSHG:510500': '中证500ETF (510500)',
      'XSHG:588000': '科创50ETF (588000)',
      'XSHE:159915': '创业板ETF (159915)',
      'XSHG:510880': '红利ETF (510880)',
      'XSHG:518880': '黄金ETF (518880)',
      'XSHG:511010': '国债ETF (511010)',
      'XSHG:512880': '证券ETF (512880)',
      'XSHG:512010': '医药ETF (512010)',
      'XSHG:512480': '半导体ETF (512480)',
      'XSHG:600519': '贵州茅台 (600519)',
      'XSHG:600036': '招商银行 (600036)',
      'XSHG:600900': '长江电力 (600900)',
      'XSHE:300750': '宁德时代 (300750)',
      'XSHE:002594': '比亚迪 (002594)',
    };
    expandedUniverse.forEach((k, v) => allSyms.putIfAbsent(k, () => v));
    _pfExtraSymbols.forEach((k, v) => allSyms.putIfAbsent(k, () => v));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: p.cyanSoft.withValues(alpha: p.isDark ? 0.35 : 0.6),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: p.cyanLine),
          ),
          child: Row(
            children: [
              Icon(Icons.hub_rounded, size: 15, color: p.cyan),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '多标的横截面轮动引擎 · 公共交易日自动交集对齐 · ETF 免印花税 + 100 股整手撮合 + 无未来函数差分校验',
                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.textPrimary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                '选择横截面轮动标的池（已选 ${_pfSelectedSymbols.length} 只，支持 2~30 只）：',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary),
              ),
            ),
            const SizedBox(width: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                InkWell(
                  onTap: _pfRunning
                      ? null
                      : () => _update(() {
                            _pfSelectedSymbols
                              ..clear()
                              ..addAll(const ['XSHG:600519', 'XSHG:600036', 'XSHG:600900']);
                            _pfTopK = 2;
                          }),
                  child: Text('免Key白名单3篮', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.emerald)),
                ),
                InkWell(
                  onTap: _pfRunning
                      ? null
                      : () => _update(() {
                            _pfSelectedSymbols
                              ..clear()
                              ..addAll(const ['XSHG:510300', 'XSHG:510500', 'XSHG:510880', 'XSHG:518880']);
                            _pfTopK = 2;
                          }),
                  child: Text('宽基4篮', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.cyan)),
                ),
                InkWell(
                  onTap: _pfRunning
                      ? null
                      : () => _update(() {
                            _pfSelectedSymbols
                              ..clear()
                              ..addAll(allSyms.keys.take(12));
                            _pfTopK = 3;
                          }),
                  child: Text('全维12篮', style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.violet)),
                ),
                InkWell(
                  onTap: _pfRunning
                      ? null
                      : () => _update(() {
                            _pfCodeCtrl.text = _AiLabPageState._portfolioTemplate;
                            _pfError = null;
                          }),
                  child: Text('📋 恢复动量低波模板', style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.brandAccent)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pfSearchCtrl,
                enabled: !_pfRunning,
                style: TextStyle(fontSize: 11.6, color: p.textPrimary),
                onSubmitted: (q) async {
                  final trimmed = q.trim();
                  if (trimmed.isEmpty) return;
                  _update(() => _pfSearching = true);
                  final hits = await s.searchSymbols(trimmed);
                  if (mounted) {
                    _update(() {
                      _pfSearchHits = hits.take(6).toList();
                      _pfSearching = false;
                    });
                  }
                },
                decoration: InputDecoration(
                  hintText: '搜索任意 A 股或 ETF 加入多标的轮动篮子（最多 30 只，如 600519 / 银行）…',
                  hintStyle: TextStyle(fontSize: 11.2, color: p.textMuted),
                  isDense: true,
                  filled: true,
                  fillColor: p.input,
                  prefixIcon: Icon(Icons.search_rounded, size: 15, color: p.textMuted),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
            const SizedBox(width: 6),
            StudioBtn(
              p: p,
              label: _pfSearching ? '检索中…' : '搜股加标',
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              onTap: _pfRunning || _pfSearching
                  ? null
                  : () async {
                      final trimmed = _pfSearchCtrl.text.trim();
                      if (trimmed.isEmpty) return;
                      _update(() => _pfSearching = true);
                      final hits = await s.searchSymbols(trimmed);
                      if (mounted) {
                        _update(() {
                          _pfSearchHits = hits.take(6).toList();
                          _pfSearching = false;
                        });
                      }
                    },
            ),
          ],
        ),
        if (_pfSearchHits.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: _pfSearchHits.map((h) {
              final sym = '${h['symbol'] ?? ''}';
              final nm = '${h['name'] ?? sym}';
              final codeShort = sym.contains(':') ? sym.split(':').last : sym;
              final picked = _pfSelectedSymbols.contains(sym);
              return InkWell(
                onTap: () => _update(() {
                  if (!picked && _pfSelectedSymbols.length >= 30) {
                    s.showToast('单次横截面轮动最多支持 30 只标的');
                    return;
                  }
                  _pfExtraSymbols[sym] = '$nm ($codeShort)';
                  _pfSelectedSymbols.add(sym);
                  _pfSearchHits = [];
                  _pfSearchCtrl.clear();
                }),
                borderRadius: BorderRadius.circular(8),
                child: MiniTag.tone(p, '${picked ? '✓ ' : '+ '}$nm ($codeShort)', picked ? 'green' : 'cyan'),
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 7),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: allSyms.entries.map((e) {
            final on = _pfSelectedSymbols.contains(e.key);
            return InkWell(
              onTap: _pfRunning
                  ? null
                  : () => _update(() {
                        if (on) {
                          if (_pfSelectedSymbols.length > 2) {
                            _pfSelectedSymbols.remove(e.key);
                            if (_pfTopK > _pfSelectedSymbols.length) {
                              _pfTopK = _pfSelectedSymbols.length;
                            }
                          } else {
                            s.showToast('多标的轮动至少需保留 2 只标的');
                          }
                        } else if (_pfSelectedSymbols.length < 30) {
                          _pfSelectedSymbols.add(e.key);
                        } else {
                          s.showToast('单次横截面轮动最多支持 30 只标的');
                        }
                      }),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: on ? p.ctaBg : p.elevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: on ? Colors.transparent : p.borderSubtle),
                ),
                child: Text(
                  '${on ? '✓ ' : ''}${e.value}',
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w700,
                    color: on ? p.ctaText : p.textSecondary,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: p.codeBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _pfError != null ? p.coralLine : p.borderStrong),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                  border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                ),
                child: const Row(
                  children: [
                    Expanded(
                      child: Text(
                        'def generate_weights(universe_bars, params) -> list[dict[str, float]]',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Consolas', fontSize: 11, color: Color(0xFF93C5FD), fontWeight: FontWeight.w700),
                      ),
                    ),
                    SizedBox(width: 8),
                    Text('多标的沙箱契约', style: TextStyle(fontSize: 10.4, color: Color(0xFF94A3B8))),
                  ],
                ),
              ),
              TextField(
                controller: _pfCodeCtrl,
                enabled: !_pfRunning,
                maxLines: 9,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.4, color: Color(0xFFE4E4E7), height: 1.45),
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.all(11),
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 65,
              child: TextField(
                controller: _pfNameCtrl,
                enabled: !_pfRunning,
                style: TextStyle(fontSize: 12, color: p.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '多标的轮动卡名称',
                  labelStyle: TextStyle(fontSize: 11, color: p.textMuted),
                  filled: true,
                  fillColor: p.input,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 35,
              child: InkWell(
                onTap: _pfRunning ? null : () => _update(() => _pfAutoMint = !_pfAutoMint),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: _pfAutoMint ? p.emeraldSoft : p.input,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _pfAutoMint ? p.emeraldLine : p.borderStrong),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _pfAutoMint ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                        size: 15,
                        color: _pfAutoMint ? p.emerald : p.textMuted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '过审自动铸卡',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('持仓 Top', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
            for (final k in const [1, 2, 3, 5, 8, 10])
              if (k <= _pfSelectedSymbols.length)
                InkWell(
                  onTap: _pfRunning ? null : () => _update(() => _pfTopK = k),
                  borderRadius: BorderRadius.circular(99),
                  child: MiniTag.tone(p, 'Top-$k', _pfTopK == k ? 'cyan' : 'muted'),
                ),
            const SizedBox(width: 4),
            Text('动量回看', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
            for (final lb in const [10, 20, 40])
              InkWell(
                onTap: _pfRunning ? null : () => _update(() => _pfLookback = lb),
                borderRadius: BorderRadius.circular(99),
                child: MiniTag.tone(p, '${lb}d', _pfLookback == lb ? 'violet' : 'muted'),
              ),
            const SizedBox(width: 4),
            Text('调仓频率', style: TextStyle(fontSize: 11.2, color: p.textMuted)),
            for (final rb in const [5, 10, 20])
              InkWell(
                onTap: _pfRunning ? null : () => _update(() => _pfRebalDays = rb),
                borderRadius: BorderRadius.circular(99),
                child: MiniTag.tone(p, '每${rb}日', _pfRebalDays == rb ? 'green' : 'muted'),
              ),
          ],
        ),
        const SizedBox(height: 11),
        SheenHeroButton(
          height: 46,
          enabled: !_pfRunning,
          showSheen: !_pfRunning,
          gradientColors: p.isDark
              ? const [Color(0xFF0284C7), Color(0xFF4F46E5), Color(0xFF059669)]
              : const [Color(0xFF0F6B99), Color(0xFF2456A6), Color(0xFF187648)],
          borderColor: p.isDark ? const Color(0xAA38BDF8) : const Color(0x992456A6),
          shadowColor: p.isDark ? const Color(0x660284C7) : const Color(0x4D2456A6),
          onTap: _pfRunning ? null : () => _runPortfolioBacktest(s),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_pfRunning) ...[
                const Text(
                  '✦ 多标的公共日对齐与横截面沙箱撮合中',
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w900, color: Colors.white),
                ),
                const SizedBox(width: 8),
                const ThinkingPulseDots(color: Color(0xFFFEF08A), size: 5.4),
              ] else
                Text(
                  _pfAutoMint ? '⚡ 运行多标的轮动回测并自动铸卡' : '⚡ 运行多标的轮动沙箱回测（仅实测）',
                  style: const TextStyle(fontSize: 13.6, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.25),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 多标的轮动右栏（双轨净值曲线 vs 等权基准 + 各标的收益贡献条 + 3D 翻牌铸卡）。
  Widget _buildPortfolioRightPanel(StudioPalette p, StudioStore s, {bool embedded = false}) {
    final res = _pfResult;
    final out = res?['outcome'] is JsonMap ? res!['outcome'] as JsonMap : null;
    final canMint = res != null && _isResultMintable(out ?? res, outerRes: res);
    final curveRows = objects(out?['curve']);
    final stratCurve = curveRows.map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList();
    final benchCurve = curveRows.map((pt) => (pt['benchmark_nav'] as num? ?? 1.0).toDouble()).toList();
    final contribs = objects(out?['per_symbol_contrib']);
    final committedId = '${res?['committed_id'] ?? ''}';
    final mintedCard = res?['minted_card'] is JsonMap ? res!['minted_card'] as JsonMap : null;

    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('🌐 多标的横截面轮动实测台', style: TextStyle(fontSize: 14.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    MiniTag.tone(p, '等权基准对照 · 单标贡献归因', 'cyan'),
                  ],
                ),
              ),
              if (res != null && canMint)
                MiniTag.tone(
                  p,
                  '评定：${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}',
                  StrategyTierSpec.miniTagTone('${res['suggested_tier'] ?? 'B'}'),
                ),
            ],
          ),
          const SizedBox(height: 13),
          if (_pfRunning) ...[
            AnticipationProgressBar(
              p: p,
              accentStart: p.cyan,
              accentEnd: p.emerald,
              stages: const [
                '① 并发拉取多标的日线并按公共交易日交集对齐',
                '② AST 白名单审查 + 末尾 10 日截断复算严查未来函数',
                '③ rust_decimal 多标的先卖后买整手撮合与 ETF 免印花税精算',
                '④ 计算等权基准超额收益、各标的贡献度与策略证据验印入库',
              ],
            ),
          ] else if (_pfError != null || (res != null && !canMint)) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.coralSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.coralLine, width: 1.4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PulsingBeacon(color: p.coral, size: 7),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '🚨 多标的轮动证据与安全拦截（已禁止铸卡）',
                          style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w900, color: p.coral),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _pfError ?? _resolveMintBlockReason(out ?? res, outerRes: res),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary, height: 1.5),
                  ),
                  if (res != null) ...[
                    const SizedBox(height: 10),
                    _buildEvidenceChainStrip(p, out ?? res, outerRes: res),
                  ],
                  const SizedBox(height: 10),
                  StudioBtn(
                    p: p,
                    label: '🚫 铸卡按钮已禁用（证据未达标）',
                    onTap: null,
                  ),
                ],
              ),
            ),
          ] else if (res != null && canMint && out != null) ...[
            _buildEvidenceChainStrip(p, out, outerRes: res),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                MiniTag.tone(p, '轮动年化 ${((out['cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', (out['cagr_pct'] as num? ?? 0) >= 0 ? 'green' : 'red'),
                MiniTag.tone(p, '等权基准 ${((out['benchmark_cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['benchmark_cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', 'muted'),
                MiniTag.tone(p, 'OOS 夏普 ${(out['oos_sharpe'] as num? ?? 0).toStringAsFixed(2)}', 'cyan'),
                MiniTag.tone(p, '最大回撤 ${(out['max_drawdown_pct'] as num? ?? 0).toStringAsFixed(1)}%', 'amber'),
                MiniTag.tone(p, '调仓 ${out['trades_count'] ?? 0} 次', 'violet'),
              ],
            ),
            const SizedBox(height: 11),
            AblationDualCurveChart(
              p: p,
              baseline: benchCurve,
              enhanced: stratCurve,
              baselineLabel: '虚线 · 多标的等权持有基准',
              enhancedLabel: '实线 · 横截面轮动组合净值',
              height: 162,
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GachaMintedCardReveal(
                  key: ValueKey('pf_gacha_${committedId}_$_pfRevealNonce'),
                  card: mintedCard ??
                      {
                        'name': '${res['evaluated_name'] ?? _pfNameCtrl.text}',
                        'tier': '${res['suggested_tier'] ?? 'S'}',
                        'cagr': out['cagr_pct'] ?? 0.0,
                        'oos_sharpe': out['oos_sharpe'] ?? 0.0,
                        'max_dd': out['max_drawdown_pct'] ?? 0.0,
                        'spark_points': stratCurve,
                      },
                  badgePrefix: '轮动',
                  ribbonText: committedId.isNotEmpty ? '🌐 多标的轮动已入库' : '🌐 轮动实测通过',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('各标的收益贡献与平均仓位：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary)),
                      const SizedBox(height: 6),
                      ...contribs.map((c) {
                        final pct = (c['contrib_pct'] as num? ?? 0).toDouble();
                        final avgW = (c['avg_weight_pct'] as num? ?? 0).toDouble();
                        final tr = (c['trades'] as num? ?? 0).toInt();
                        final pos = pct >= 0;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                          decoration: BoxDecoration(
                            color: p.elevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: pos ? p.emeraldLine : p.coralLine),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${c['name'] ?? c['symbol']}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.textPrimary),
                                ),
                              ),
                              Text(
                                '均仓 ${avgW.toStringAsFixed(0)}% · $tr笔',
                                style: TextStyle(fontSize: 10.2, color: p.textMuted),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${pos ? '+' : ''}${pct.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 11.4,
                                  fontWeight: FontWeight.w800,
                                  color: pos ? p.emerald : p.coral,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      if (committedId.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        StudioBtn(
                          p: p,
                          label: '🏆 前往策略资产库查看轮动卡 →',
                          variant: 'gold',
                          onTap: () => s.jumpToStrategyCard(committedId),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TierPromotionRadar(
              p: p,
              compact: true,
              tierReport: res['tier_report'] is JsonMap
                  ? res['tier_report'] as JsonMap
                  : StrategyTierSpec.resolveTierReport({
                      ...out,
                      'tier': res['suggested_tier'] ?? 'B',
                      'cagr': out['cagr_pct'],
                      'max_dd': out['max_drawdown_pct'],
                    }),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: p.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('多标的 ETF / 股票横截面轮动 4 步闭环', style: TextStyle(fontSize: 12.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(height: 10),
                  _traceRow(p, '① 勾选或搜索 2~30 只低相关标的（支持 ETF 与 A 股跨风格轮动）', '公共交易日对齐', p.cyan),
                  const SizedBox(height: 8),
                  _traceRow(p, '② 编写横截面打分选股逻辑（动量 / 低波 / 风格轮动 Top-K）', '无未来函数差分检测', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '③ Rust Decimal 统一资金池先卖后买整手换仓、ETF 免印花税精算', '等权基准对照', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '④ 输出各标的收益贡献归因，过审后自动执行策略证据验印入库', '🌐 多标的轮动', p.gold),
                ],
              ),
            ),
          ],
        ],
      );
    if (embedded) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.elevated.withValues(alpha: p.isDark ? 0.55 : 0.7),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.borderSubtle),
        ),
        child: body,
      );
    }
    return StudioPanel(p: p, padding: const EdgeInsets.all(20), child: body);
  }

  Future<void> _runAblationCompare() async {
    if (_ablationRunning) return;
    _update(() => _ablationRunning = true);
    final res = await widget.store.runLabAblation(
      symbol: _selectedSymbol,
      code: _codeCtrl.text,
      strategyKind: _strategyKind,
      lookback: _defaultLookback,
      stopLoss: _defaultStopLoss,
      compareModule: _ablationModule,
    );
    if (!mounted) return;
    _update(() {
      _ablationRunning = false;
      if (res != null) _ablationResult = res;
    });
  }

  /// 数据原料消融 A/B 增益对比抽屉（同框双轨净值劈叉图 + A/B/Δ 三列 + 透明模式标签）。
  Widget _buildAblationPanel(StudioPalette p, StudioStore s, Map<String, String> symbolOptions) {
    const compareChoices = <(String, String)>[
      ('financial', '财务与基本面'),
      ('valuation', '估值与因子'),
      ('capital', '资金与交易'),
      ('index_sector', '指数与板块'),
    ];
    final res = _ablationResult;
    final unlocked = res?['module_unlocked'] == true;
    final insufficientRealFactor = res != null &&
        (res['status'] == 'insufficient_real_factor_data' || res['can_compare'] == false);
    final baseObj = res?['baseline'] is JsonMap ? res!['baseline'] as JsonMap : null;
    final enhObj = res?['enhanced'] is JsonMap ? res!['enhanced'] as JsonMap : null;
    final deltaObj = res?['delta'] is JsonMap ? res!['delta'] as JsonMap : null;

    final baseCurve = objects(baseObj?['curve']).map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList();
    final enhCurve = objects(enhObj?['curve']).map((pt) => (pt['strategy_nav'] as num? ?? 1.0).toDouble()).toList();

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.goldSoft.withValues(alpha: p.isDark ? 0.34 : 0.45), p.elevated],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.goldLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  MiniTag.tone(p, '⚗ 同标的 A/B 真实消融', 'gold'),
                  Text(
                    '对比「仅基础行情」vs「叠加扩展原料」在同一隔离沙箱的客观差异（0 LLM 消耗）',
                    style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...compareChoices.map((pair) {
                    final on = _ablationModule == pair.$1;
                    return InkWell(
                      onTap: () => _update(() => _ablationModule = pair.$1),
                      borderRadius: BorderRadius.circular(99),
                      child: MiniTag.tone(p, pair.$2, on ? 'violet' : 'muted'),
                    );
                  }),
                  StudioBtn(
                    p: p,
                    label: _ablationRunning ? '实算对比中…' : '▶ 运行 A/B 消融实测',
                    variant: 'emerald',
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    onTap: _ablationRunning ? null : _runAblationCompare,
                  ),
                ],
              ),
            ],
          ),
          if (res != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MiniTag.tone(p, '${symbolOptions[_selectedSymbol] ?? _selectedSymbol}', 'cyan'),
                MiniTag.tone(
                  p,
                  '${res['module_data_label'] ?? ''}',
                  unlocked ? 'green' : 'amber',
                ),
                _dataSourceBadge(p, res['data_source'] as String?),
              ],
            ),
            const SizedBox(height: 10),
            if (insufficientRealFactor) ...[
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.amberLine, width: 1.25),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '🔒 需解锁对应数据模块并具备真实历史 PIT 因子覆盖后方可运行客观消融对比',
                            style: TextStyle(fontSize: 12.4, fontWeight: FontWeight.w800, color: p.amber),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${res['reason'] ?? res['honest_verdict'] ?? res['feature_summary'] ?? '当前账户尚未解锁该模块或标的缺少真实历史 PIT 因子覆盖，系统拒绝使用合成增量伪造 A/B 差异。'}',
                            style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.45),
                          ),
                          if (baseObj != null) ...[
                            const SizedBox(height: 5),
                            Text(
                              'A 组基础行情基线实测：年化 ${((baseObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}% · OOS 夏普 ${((baseObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)} · 回撤 ${((baseObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                              style: TextStyle(fontSize: 11, color: p.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    StudioBtn(
                      p: p,
                      label: '前往数据枢纽解锁 ↗',
                      variant: 'gold',
                      onTap: () => s.selectNav(1),
                    ),
                  ],
                ),
              ),
            ] else if (unlocked && baseObj != null && enhObj != null && deltaObj != null) ...[
              AblationDualCurveChart(
                p: p,
                baseline: baseCurve,
                enhanced: enhCurve,
                baselineLabel: 'A 组 · 仅基础行情',
                enhancedLabel: 'B 组 · 叠加「${res['compare_module_name']}」',
                height: 172,
              ),
              const SizedBox(height: 11),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _ablationMetricCard(
                      p,
                      title: 'A 组 · 仅基础行情',
                      accent: p.textSecondary,
                      cagr: '${((baseObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                      sharpe: '${((baseObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)}',
                      dd: '${((baseObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                      dsr: '${((baseObj['dsr_prob'] as num?) ?? 0).toStringAsFixed(2)}',
                      gates: '${baseObj['gates_passed']}/${baseObj['gates_total']}',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ablationMetricCard(
                      p,
                      title: 'B 组 · 基础 + ${res['compare_module_name']}',
                      accent: p.emerald,
                      cagr: '${((enhObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                      sharpe: '${((enhObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)}',
                      dd: '${((enhObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                      dsr: '${((enhObj['dsr_prob'] as num?) ?? 0).toStringAsFixed(2)}',
                      gates: '${enhObj['gates_passed']}/${enhObj['gates_total']}',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ablationDeltaCard(p, s, res, deltaObj),
                  ),
                ],
              ),
            ] else if (baseObj != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.amberLine),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '🔒 需解锁对应数据模块并具备真实历史 PIT 因子覆盖后方可运行客观消融对比',
                            style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.amber),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${res['feature_summary'] ?? ''}',
                            style: TextStyle(fontSize: 11.4, color: p.textSecondary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'A 组基础行情基线实测：年化 ${((baseObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}% · OOS 夏普 ${((baseObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)} · 回撤 ${((baseObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                            style: TextStyle(fontSize: 11, color: p.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    StudioBtn(
                      p: p,
                      label: '前往数据枢纽解锁 ↗',
                      variant: 'gold',
                      onTap: () => s.selectNav(1),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              '${res['honest_verdict'] ?? ''}',
              style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.45),
            ),
          ],
        ],
      ),
    );
  }

  Widget _ablationMetricCard(
    StudioPalette p, {
    required String title,
    required Color accent,
    required String cagr,
    required String sharpe,
    required String dd,
    required String dsr,
    required String gates,
  }) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 7),
          _abRow(p, '年化收益', cagr, p.textPrimary),
          _abRow(p, 'OOS 夏普', sharpe, p.textPrimary),
          _abRow(p, '最大回撤', dd, p.textPrimary),
          _abRow(p, 'DSR / 过闸', '$dsr · $gates', p.textSecondary),
        ],
      ),
    );
  }

  Widget _ablationDeltaCard(StudioPalette p, StudioStore s, JsonMap res, JsonMap delta) {
    final dSharpe = (delta['oos_sharpe'] as num? ?? 0).toDouble();
    final dDd = (delta['dd_improve_pct'] as num? ?? 0).toDouble();
    final dDsr = (delta['dsr_prob'] as num? ?? 0).toDouble();
    final dGates = (delta['gates_passed'] as num? ?? 0).toInt();
    final enhCode = '${res['enhanced_code'] ?? ''}';
    Color signCol(num v) => v > 0 ? p.emerald : (v < 0 ? p.coral : p.textSecondary);

    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: dSharpe >= 0 || dDd > 0 ? p.emeraldLine : p.coralLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Δ 净增益客观评估', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w800, color: p.gold)),
          const SizedBox(height: 7),
          _abRow(p, 'Δ OOS 夏普', '${dSharpe >= 0 ? '+' : ''}${dSharpe.toStringAsFixed(2)}', signCol(dSharpe)),
          _abRow(p, '回撤收窄改善', '${dDd >= 0 ? '+' : ''}${dDd.toStringAsFixed(1)}%', signCol(dDd)),
          _abRow(p, 'Δ DSR / 过闸', '${dDsr >= 0 ? '+' : ''}${dDsr.toStringAsFixed(2)} · ${dGates >= 0 ? '+' : ''}$dGates道', signCol(dGates)),
          if (enhCode.isNotEmpty) ...[
            const SizedBox(height: 7),
            SizedBox(
              width: double.infinity,
              child: StudioBtn(
                p: p,
                label: '送入上方流水线闯关 →',
                variant: 'cta',
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                onTap: () {
                  _update(() {
                    _codeCtrl.text = enhCode;
                  });
                  s.showToast('✓ 已载入「${res['compare_module_name']}」消融增强源码，点击上方「启动有界研发」即可闯关');
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _abRow(StudioPalette p, String k, String v, Color vc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 10.6, color: p.textMuted)),
          Text(
            v,
            style: TextStyle(
              fontSize: 11.2,
              fontWeight: FontWeight.w800,
              color: vc,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

}
