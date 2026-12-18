part of '../ai_lab_page.dart';

extension _AiLabWorkshops on _AiLabPageState {
  Future<void> _runHandcraftEvaluate(StudioStore s) async {
    if (_hcRunning) return;
    final code = _hcCodeCtrl.text.trim();
    if (code.isEmpty) {
      _update(() => _hcError = '请先粘贴/上传脚本或点击标准模板。');
      return;
    }
    _relockCodeEditors(unfocus: true);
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
    _relockCodeEditors(unfocus: true);
    _update(() {
      _hcAdapting = true;
      _hcAdaptNote = null;
      _hcError = null;
    });
    try {
      final adaptTarget = (s.collabMode == 'manual' && s.tempAiAssistModel.isNotEmpty)
          ? s.tempAiAssistModel
          : _effectiveWriter;
      final res = await s.adaptHandcraftCodeStrict(rawCode: raw, targetModel: adaptTarget);
      if (!mounted) return;
      final adapted = '${res['adapted_code'] ?? ''}'.trim();
      _update(() {
        _hcAdapting = false;
        if (adapted.isNotEmpty) {
          _hcCodeCtrl.text = adapted;
        }
        _hcAdaptNote = '✨ 已由「${res['provider_used'] ?? _effectiveWriter}」自动转换格式：${res['summary'] ?? '已适配本机运行格式'}${res['ast_passed'] == true ? '（安全检查已通过）' : '（请检查下方安全提示）'}';
      });
      s.showToast('✨ 外部代码已转换好格式，点「30 秒验真假」就能开始测');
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
            MiniTag.tone(p, '🔒 本机离线安全查验 · 你的策略源码绝不上传', 'green'),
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
                          if (_hcCodeLocked) {
                            final ok = await _confirmUnlockCodeEditor(context, p, isPortfolio: false, focusAfterUnlock: false);
                            if (!ok) return;
                          }
                          final picked = await pickLocalPythonScriptText();
                          if (picked == null) return;
                          _update(() {
                            _hcCodeCtrl.text = picked.code;
                            final clean = picked.name.replaceAll(RegExp(r'\.(py|txt)$', caseSensitive: false), '');
                            if (clean.isNotEmpty) _hcNameCtrl.text = clean;
                            _hcError = null;
                            _hcResult = null;
                            _hcCodeUnlocked = false;
                          });
                          s.showToast('✓ 已从本机载入脚本：${picked.name}');
                        },
                ),
                StudioBtn(
                  p: p,
                  label: '🧹 清空',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _hcRunning
                      ? null
                      : () async {
                          if (_hcCodeLocked) {
                            final ok = await _confirmUnlockCodeEditor(context, p, isPortfolio: false, focusAfterUnlock: true);
                            if (!ok) return;
                          }
                          _update(() {
                            _hcCodeCtrl.clear();
                            _hcAdaptNote = null;
                            _hcError = null;
                            _hcResult = null;
                          });
                          _hcCodeFocusNode.requestFocus();
                        },
                ),
                StudioBtn(
                  p: p,
                  label: '📋 标准模板',
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  onTap: _hcRunning
                      ? null
                      : () async {
                          if (_hcCodeLocked) {
                            final ok = await _confirmUnlockCodeEditor(context, p, isPortfolio: false, focusAfterUnlock: false);
                            if (!ok) return;
                          }
                          _update(() {
                            _hcCodeCtrl.text = _AiLabPageState._handcraftTemplate;
                            _hcError = null;
                            _hcResult = null;
                            _hcCodeUnlocked = false;
                          });
                          s.showToast('✓ 已填入 20 行示例策略代码');
                        },
                ),
                Tooltip(
                  message: '把 DeepSeek / 聚宽 / QMT 等写法自动转成可运行格式',
                  child: StudioBtn(
                    p: p,
                    label: _hcAdapting ? '格式转换中…' : '✨ AI 自动改格式',
                    variant: 'violet',
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    onTap: (_hcRunning || _hcAdapting)
                        ? null
                        : () async {
                            if (s.collabMode == 'manual') {
                              final ok = await confirmOrSetupTempAiAssist(
                                context,
                                p,
                                s,
                                taskLabel: 'AI 自动整理代码格式',
                              );
                              if (!ok || !mounted) return;
                            }
                            await _runHandcraftAdapt(s);
                          },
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
            child: Text(_hcAdaptNote!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary)),
          ),
        ],
        const SizedBox(height: 10),

        Container(
          decoration: BoxDecoration(
            color: p.codeBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hcCodeLocked
                  ? p.amberLine
                  : (p.isDark ? p.borderStrong : const Color(0xFF2B3A50)),
            ),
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
                        style: TextStyle(fontFamily: 'Consolas', fontSize: 11.5, color: Color(0xFF94A3B8)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_isAiPrimaryMode) ...[
                      if (_hcCodeLocked)
                        InkWell(
                          key: const Key('hc_code_header_lock_btn'),
                          onTap: () => _confirmUnlockCodeEditor(context, p, isPortfolio: false),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.amberSoft,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: p.amberLine),
                            ),
                            child: Text('🔒 已锁定 · 点击开锁', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.amber)),
                          ),
                        )
                      else
                        InkWell(
                          key: const Key('hc_code_relock_btn'),
                          onTap: () => _relockCodeEditors(unfocus: true),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.emeraldSoft,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: p.emeraldLine),
                            ),
                            child: Text('🔓 已临时开锁 · 点此上锁', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.emerald)),
                          ),
                        ),
                      const SizedBox(width: 8),
                    ],
                    Text('$lineCount 行 · $kbText KB / 16KB', style: const TextStyle(fontFamily: 'Consolas', fontSize: 11.5, color: Color(0xFF6EE7B7))),
                  ],
                ),
              ),
              Stack(
                children: [
                  AbsorbPointer(
                    absorbing: _hcCodeLocked,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      child: TextField(
                        key: const Key('handcraft_code_field'),
                        controller: _hcCodeCtrl,
                        focusNode: _hcCodeFocusNode,
                        enabled: !_hcRunning,
                        readOnly: _hcCodeLocked,
                        maxLines: 11,
                        minLines: 9,
                        onChanged: (_) => _update(() {}),
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontSize: 12,
                          color: _hcCodeLocked ? const Color(0x88E4E4E7) : const Color(0xFFE4E4E7),
                          height: 1.48,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          hintText: '粘贴 DeepSeek / Cursor / 聚宽等策略代码，或点上方按钮载入…',
                          hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                  if (_hcCodeLocked)
                    Positioned.fill(
                      child: Material(
                        color: const Color(0x7A050B18),
                        child: InkWell(
                          key: const Key('hc_code_lock_overlay'),
                          onTap: () => _confirmUnlockCodeEditor(context, p, isPortfolio: false),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xEB0E1A30),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xCCFBBF24), width: 1.3),
                                boxShadow: const [
                                  BoxShadow(color: Color(0x66020617), blurRadius: 18, offset: Offset(0, 6)),
                                ],
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.lock_rounded, size: 20, color: Color(0xFFFBBF24)),
                                  SizedBox(width: 9),
                                  Text(
                                    'AI为主模式已锁定代码区 · 点击开锁手动修改',
                                    style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: Color(0xFFFEF3C7)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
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
                  labelText: '给这个策略起个名字',
                  labelStyle: TextStyle(fontSize: 12, color: p.textMuted),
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
                  labelText: '拿哪只股测',
                  labelStyle: TextStyle(fontSize: 12, color: p.textMuted),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  filled: true,
                  fillColor: p.input,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary),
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
                          '过审存入运行中心',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textPrimary),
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
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('看近几天走势', style: TextStyle(fontSize: 12, color: p.textMuted)),
            for (final lb in const [10, 20, 40, 60])
              _choiceChip(p, '$lb天', _hcLookback == lb, p.cyan, _hcRunning ? null : () => _update(() => _hcLookback = lb)),
            const SizedBox(width: 4),
            Text('跌多少止损', style: TextStyle(fontSize: 12, color: p.textMuted)),
            for (final sl in const [0.06, 0.08, 0.10, 0.12])
              _choiceChip(p, '${(sl * 100).round()}%', (_hcStopLoss - sl).abs() < 0.005, p.violet, _hcRunning ? null : () => _update(() => _hcStopLoss = sl)),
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
                  '✦ 正在本机安全隔离测算与防坑打分',
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w900, color: Colors.white),
                ),
                const SizedBox(width: 8),
                const ThinkingPulseDots(color: Color(0xFFFEF08A), size: 5.4),
              ] else
                Text(
                  _hcAutoMint ? '⚡ 运行测试并存入运行中心' : '⚡ 运行测试（只看体检单不存库）',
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
                spacing: 6,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('🏅 策略真假体检单 & 靠谱评级', style: TextStyle(fontSize: 14.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  StudioInfoTip(
                    p: p,
                    message: '本机隔离执行：代码安全检查（AST 白名单）+ 查“马后炮”作弊（无未来函数复算）+ 6 道防坑检查客观打分；存入后默认不自动买模拟盘。',
                  ),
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
                '① 代码安全防毒检查（不偷网、不读隐私）',
                '② 查有没有“马后炮”偷看明天价格',
                '③ 按 A 股 T+1 / 涨跌停 / 税费真实算账',
                '④ 6 项防坑检查 + 客观评级打分',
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
                '正在本机隔离环境真实试算（绝不外传源码）…',
                style: TextStyle(fontSize: 12.5, color: p.textSecondary, height: 1.5),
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
                          '🚨 未通过安全或真实行情检查（暂不能存入运行中心）',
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
                  Builder(
                    builder: (_) {
                      final issue = s.diagnoseLabPassDataIssue(
                        outcome: out,
                        outerRes: res,
                        errorText: _hcError,
                        desiredModules: _currentDna.dataTags,
                      );
                      if (issue == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: _buildLabPassDataNoticeBanner(p, s, issue),
                      );
                    },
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
                        label: '🤖 让 AI 帮我修好并重测 →',
                        variant: 'cta',
                        onTap: () {
                          final reason = _hcError ?? _resolveMintBlockReason(out ?? res, outerRes: res);
                          _update(() {
                            _codeCtrl.text = _hcCodeCtrl.text;
                            _chatCtrl.text = '请帮我修复这段策略代码的拦截问题并通过 6 项防坑检查：$reason';
                            _dnaMode = 'lego';
                          });
                          s.showToast('✓ 已带入代码和问题原因，点击「开始测试」即可让 AI 自动修复');
                        },
                      ),
                      StudioBtn(
                        p: p,
                        label: '📋 换回示例安全模板',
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
                          ? '验真通过 · 评为 ${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}，已存入运行中心'
                          : '验真通过 · 评为 ${StrategyTierSpec.fullLabel('${res['suggested_tier'] ?? 'B'}')}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.textPrimary),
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
                  badgePrefix: '自建',
                  ribbonText: committedId.isNotEmpty ? '✓ 已存入运行中心' : '✓ 验真通过',
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          _inlineKv(p, '平均年赚', '${((out['cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', (out['cagr_pct'] as num? ?? 0) >= 0 ? p.emerald : p.coral),
                          _inlineKv(p, '稳健分', (out['oos_sharpe'] as num? ?? 0).toStringAsFixed(2), p.cyan),
                          _inlineKv(p, '最惨跌', '${(out['max_drawdown_pct'] as num? ?? 0).toStringAsFixed(1)}%', p.amber),
                          _inlineKv(p, '防蒙对分', (out['dsr_prob'] as num? ?? 0).toStringAsFixed(2), p.violet),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text('6 项防坑体检单', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
                      const SizedBox(height: 6),
                      ...gates.map((g) {
                        final ok = g['passed'] == true;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5.5),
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
                                  '${ok ? '✓' : '△'} ${_plainGateName(g)}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ok ? p.emerald : p.amber),
                                ),
                              ),
                              Text(
                                '${g['actual_label'] ?? ''} (${g['rule_label'] ?? ''})',
                                style: TextStyle(fontSize: 11.5, color: p.textSecondary, fontFeatures: const [FontFeature.tabularFigures()]),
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
                      s.showToast('当前策略已达历史回测最高评级！去「运行中心」放进模拟盘跑满 30 个交易日即可加冕王冠 SSS');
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
                          : '请基于当前策略代码补齐升级 $nextTier 级的短板：$missing。保留核心逻辑，严禁马后炮未来函数。';
                      _dnaMode = 'lego';
                    });
                    s.showToast('✓ 已带入代码和优化目标，点击「开始测试」即可让 AI 自动升级');
                  },
                );
              },
            ),
            if (committedId.isNotEmpty) ...[
              const SizedBox(height: 10),
              StudioBtn(
                p: p,
                label: '✦ 去运行中心查看 →',
                variant: 'gold',
                onTap: () => s.jumpToStrategyCard(committedId),
              ),
            ],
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
                  Text('30 秒验真 4 步流程', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(height: 10),
                  _traceRow(p, '① 粘入 DeepSeek / Cursor 策略或上传 .py', '支持一键 AI 转译', p.cyan),
                  const SizedBox(height: 8),
                  _traceRow(p, '② 代码防毒检查 + 查有没有“马后炮”作弊', '硬底线必查', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '③ 按 A 股真实 T+1 / 涨跌停 / 印花税算账', '本地跑不扣额度', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '④ 6 道防坑检查客观打分，存入运行中心', '🛠 策略加工', p.gold),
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

  /// 执行多标的 ETF/股票横截面轮动回测（2~30 只标的公共交易日对齐 + 沙箱无未来函数检测）。
  Future<void> _runPortfolioBacktest(StudioStore s) async {
    if (_pfRunning) return;
    if (_pfSelectedSymbols.length < 2 || _pfSelectedSymbols.length > 30) {
      _update(() => _pfError = '请勾选 2~30 只标的参与轮动回测');
      return;
    }
    final code = _pfCodeCtrl.text.trim();
    if (code.isEmpty) {
      _update(() => _pfError = '请先填入标准轮动策略代码');
      return;
    }
    _relockCodeEditors(unfocus: true);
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
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  Text(
                    '挑哪几只股轮着买（${_pfSelectedSymbols.length}/30）',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary),
                  ),
                  const SizedBox(width: 5),
                  StudioInfoTip(
                    p: p,
                    message: '支持 2~30 只标的公共交易日交集对齐、ETF 免印花税、100 股整手撮合与无未来函数差分校验。',
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Wrap(
              spacing: 8,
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
                  child: Text('热门蓝筹 3 只', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.emerald)),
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
                  child: Text('热门 ETF 4 只', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.cyan)),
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
                  child: Text('精选 12 只', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.violet)),
                ),
                InkWell(
                  onTap: _pfRunning
                      ? null
                      : () async {
                          if (_pfCodeLocked) {
                            final ok = await _confirmUnlockCodeEditor(context, p, isPortfolio: true, focusAfterUnlock: false);
                            if (!ok) return;
                          }
                          _update(() {
                            _pfCodeCtrl.text = _AiLabPageState._portfolioTemplate;
                            _pfError = null;
                            _pfCodeUnlocked = false;
                          });
                        },
                  child: Text('📋 恢复模板', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.brandAccent)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pfSearchCtrl,
                enabled: !_pfRunning,
                style: TextStyle(fontSize: 12, color: p.textPrimary),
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
                  hintText: '搜索 A 股或 ETF 加入篮子（如 600519）…',
                  hintStyle: TextStyle(fontSize: 12, color: p.textMuted),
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
                    fontSize: 12,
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
            border: Border.all(
              color: _pfError != null
                  ? p.coralLine
                  : (_pfCodeLocked ? p.amberLine : p.borderStrong),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'def generate_weights(universe_bars, params) -> list[dict[str, float]]',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Consolas', fontSize: 11.5, color: Color(0xFF93C5FD), fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_isAiPrimaryMode) ...[
                      if (_pfCodeLocked)
                        InkWell(
                          key: const Key('pf_code_header_lock_btn'),
                          onTap: () => _confirmUnlockCodeEditor(context, p, isPortfolio: true),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.amberSoft,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: p.amberLine),
                            ),
                            child: Text('🔒 已锁定 · 点击开锁', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.amber)),
                          ),
                        )
                      else
                        InkWell(
                          key: const Key('pf_code_relock_btn'),
                          onTap: () => _relockCodeEditors(unfocus: true),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.emeraldSoft,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: p.emeraldLine),
                            ),
                            child: Text('🔓 已临时开锁 · 点此上锁', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.emerald)),
                          ),
                        ),
                      const SizedBox(width: 8),
                    ],
                    const Text('多标的沙箱契约', style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8))),
                  ],
                ),
              ),
              Stack(
                children: [
                  AbsorbPointer(
                    absorbing: _pfCodeLocked,
                    child: TextField(
                      key: const Key('portfolio_code_field'),
                      controller: _pfCodeCtrl,
                      focusNode: _pfCodeFocusNode,
                      enabled: !_pfRunning,
                      readOnly: _pfCodeLocked,
                      maxLines: 9,
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                        color: _pfCodeLocked ? const Color(0x88E4E4E7) : const Color(0xFFE4E4E7),
                        height: 1.45,
                      ),
                      decoration: const InputDecoration(
                        contentPadding: EdgeInsets.all(11),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                  if (_pfCodeLocked)
                    Positioned.fill(
                      child: Material(
                        color: const Color(0x7A050B18),
                        child: InkWell(
                          key: const Key('pf_code_lock_overlay'),
                          onTap: () => _confirmUnlockCodeEditor(context, p, isPortfolio: true),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xEB0E1A30),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xCCFBBF24), width: 1.3),
                                boxShadow: const [
                                  BoxShadow(color: Color(0x66020617), blurRadius: 18, offset: Offset(0, 6)),
                                ],
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.lock_rounded, size: 20, color: Color(0xFFFBBF24)),
                                  SizedBox(width: 9),
                                  Text(
                                    'AI为主模式已锁定代码区 · 点击开锁手动修改',
                                    style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: Color(0xFFFEF3C7)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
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
                style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '轮动策略名称',
                  labelStyle: TextStyle(fontSize: 12, color: p.textMuted),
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
                          '过审存入运行中心',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textPrimary),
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
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('每次拿几只', style: TextStyle(fontSize: 12, color: p.textMuted)),
            for (final k in const [1, 2, 3, 5, 8, 10])
              if (k <= _pfSelectedSymbols.length)
                _choiceChip(p, '前$k只', _pfTopK == k, p.cyan, _pfRunning ? null : () => _update(() => _pfTopK = k)),
            const SizedBox(width: 4),
            Text('看近几天涨势', style: TextStyle(fontSize: 12, color: p.textMuted)),
            for (final lb in const [10, 20, 40])
              _choiceChip(p, '$lb天', _pfLookback == lb, p.violet, _pfRunning ? null : () => _update(() => _pfLookback = lb)),
            const SizedBox(width: 4),
            Text('隔几天换一次', style: TextStyle(fontSize: 12, color: p.textMuted)),
            for (final rb in const [5, 10, 20])
              _choiceChip(p, '每$rb天', _pfRebalDays == rb, p.emerald, _pfRunning ? null : () => _update(() => _pfRebalDays = rb)),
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
                  '✦ 正在按 A 股真实规则测算多只股轮动',
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w900, color: Colors.white),
                ),
                const SizedBox(width: 8),
                const ThinkingPulseDots(color: Color(0xFFFEF08A), size: 5.4),
              ] else
                Text(
                  _pfAutoMint ? '⚡ 测算并存入运行中心' : '⚡ 测算轮动效果（仅看报告不存库）',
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
                    Text('🌐 多只股轮着买实测结果', style: TextStyle(fontSize: 14.6, fontWeight: FontWeight.w800, color: p.textPrimary)),
                    StudioInfoTip(p: p, message: '对比“把钱平均分给每只股死拿不动”，看轮着买到底多赚了还是少亏了。'),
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
                '① 对齐这几只股共同开盘交易日',
                '② 代码安全防毒 + 查有没有“马后炮”',
                '③ 按 100 股一手和真实税费模拟买卖',
                '④ 算清每只股赚亏多少并评分存库',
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
                          '🚨 未通过安全或真实行情检查（暂不能存库）',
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
                  Builder(
                    builder: (_) {
                      final issue = s.diagnoseLabPassDataIssue(
                        outcome: out,
                        outerRes: res,
                        errorText: _pfError,
                        desiredModules: _currentDna.dataTags,
                      );
                      if (issue == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 9),
                        child: _buildLabPassDataNoticeBanner(p, s, issue),
                      );
                    },
                  ),
                  if (res != null) ...[
                    const SizedBox(height: 10),
                    _buildEvidenceChainStrip(p, out ?? res, outerRes: res),
                  ],
                ],
              ),
            ),
          ] else if (res != null && canMint && out != null) ...[
            _buildEvidenceChainStrip(p, out, outerRes: res),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _inlineKv(p, '轮动年赚', '${((out['cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', (out['cagr_pct'] as num? ?? 0) >= 0 ? p.emerald : p.coral),
                _inlineKv(p, '平均死拿', '${((out['benchmark_cagr_pct'] as num? ?? 0) >= 0 ? '+' : '')}${(out['benchmark_cagr_pct'] as num? ?? 0).toStringAsFixed(1)}%', p.textSecondary),
                _inlineKv(p, '稳健分', (out['oos_sharpe'] as num? ?? 0).toStringAsFixed(2), p.cyan),
                _inlineKv(p, '最惨跌', '${(out['max_drawdown_pct'] as num? ?? 0).toStringAsFixed(1)}%', p.amber),
                _inlineKv(p, '换股', '${out['trades_count'] ?? 0} 次', p.violet),
              ],
            ),
            const SizedBox(height: 11),
            AblationDualCurveChart(
              p: p,
              baseline: benchCurve,
              enhanced: stratCurve,
              baselineLabel: '虚线 · 每只股平均分钱死拿',
              enhancedLabel: '实线 · 按策略轮着买收益',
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
                      Text('各标的收益贡献与均仓', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textSecondary)),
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
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary),
                                ),
                              ),
                              Text(
                                '均仓 ${avgW.toStringAsFixed(0)}% · $tr笔',
                                style: TextStyle(fontSize: 11.5, color: p.textMuted),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${pos ? '+' : ''}${pct.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 12,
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
                          label: '🏆 前往运行中心查看轮动卡 →',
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
                  Text('多只股轮着买 4 步流程', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  const SizedBox(height: 10),
                  _traceRow(p, '① 勾选 2~30 只股票或 ETF', '自动对齐开盘日', p.cyan),
                  const SizedBox(height: 8),
                  _traceRow(p, '② 设定定期挑强势股的换仓规则', '杜绝马后炮', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '③ 按 100 股一手和真实税费模拟买卖', '对比平均死拿', p.emerald),
                  const SizedBox(height: 8),
                  _traceRow(p, '④ 看每只股赚亏明细并存入运行中心', '🌐 轮动策略', p.gold),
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
                spacing: 6,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('⚗ 加数据前后效果对比', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  StudioInfoTip(p: p, message: '客观对比「只用免费基础日线」和「加上高阶数据包」后，同一套策略收益和抗跌能力到底变好了多少（不耗 AI 额度）。'),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...compareChoices.map((pair) {
                    return _choiceChip(p, pair.$2, _ablationModule == pair.$1, p.violet, () => _update(() => _ablationModule = pair.$1));
                  }),
                  StudioBtn(
                    p: p,
                    label: _ablationRunning ? '实算对比中…' : '▶ 开始对比',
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
                            '🔒 需解锁对应模块且具备真实 PIT 数据',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.amber),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${res['reason'] ?? res['honest_verdict'] ?? res['feature_summary'] ?? '当前未解锁该模块，拒绝合成伪造差异。'}',
                            style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
                          ),
                          if (baseObj != null) ...[
                            const SizedBox(height: 5),
                            Text(
                              'A 组基线：年化 ${((baseObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}% · 夏普 ${((baseObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)} · 回撤 ${((baseObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                              style: TextStyle(fontSize: 11.5, color: p.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    StudioBtn(
                      p: p,
                      label: '去数据采集解锁 ↗',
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
                baselineLabel: 'A 组 · 只用免费日线',
                enhancedLabel: 'B 组 · 加上「${res['compare_module_name']}」',
                height: 172,
              ),
              const SizedBox(height: 11),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _ablationMetricCard(
                      p,
                      title: 'A 组 · 只用免费日线',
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
                      title: 'B 组 · 加上 ${res['compare_module_name']}',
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
                            '🔒 需解锁对应模块且具备真实 PIT 数据',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.amber),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${res['feature_summary'] ?? ''}',
                            style: TextStyle(fontSize: 12, color: p.textSecondary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'A 组基线：年化 ${((baseObj['cagr_pct'] as num?) ?? 0).toStringAsFixed(1)}% · 夏普 ${((baseObj['oos_sharpe'] as num?) ?? 0).toStringAsFixed(2)} · 回撤 ${((baseObj['max_drawdown_pct'] as num?) ?? 0).toStringAsFixed(1)}%',
                            style: TextStyle(fontSize: 11.5, color: p.textMuted),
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
              style: TextStyle(fontSize: 12, color: p.textSecondary, height: 1.45),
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
          Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 7),
          _abRow(p, '平均年赚', cagr, p.textPrimary),
          _abRow(p, '稳健分', sharpe, p.textPrimary),
          _abRow(p, '最惨跌', dd, p.textPrimary),
          _abRow(p, '防蒙对 / 过关', '$dsr · $gates', p.textSecondary),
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
          Text('加数据后的真实变化', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.gold)),
          const SizedBox(height: 7),
          _abRow(p, '稳健分变化', '${dSharpe >= 0 ? '+' : ''}${dSharpe.toStringAsFixed(2)}', signCol(dSharpe)),
          _abRow(p, '少亏改善', '${dDd >= 0 ? '+' : ''}${dDd.toStringAsFixed(1)}%', signCol(dDd)),
          _abRow(p, '防蒙对 / 过关', '${dDsr >= 0 ? '+' : ''}${dDsr.toStringAsFixed(2)} · ${dGates >= 0 ? '+' : ''}$dGates关', signCol(dGates)),
          if (enhCode.isNotEmpty) ...[
            const SizedBox(height: 7),
            SizedBox(
              width: double.infinity,
              child: StudioBtn(
                p: p,
                label: '用增强版代码去测试 →',
                variant: 'cta',
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                onTap: () {
                  _update(() {
                    _codeCtrl.text = enhCode;
                  });
                  s.showToast('✓ 已换上「${res['compare_module_name']}」增强代码，点上方「开始测试」即可验证');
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
          Text(k, style: TextStyle(fontSize: 11.5, color: p.textMuted)),
          Text(
            v,
            style: TextStyle(
              fontSize: 12,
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
