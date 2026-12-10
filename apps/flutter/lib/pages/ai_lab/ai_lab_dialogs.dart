part of '../ai_lab_page.dart';

extension _AiLabDialogs on _AiLabPageState {
  /// 4 槽乐高可视化策略工坊（全页通栏下 4 列一字舒展排布，窄屏自动回退 2×2）。
  Widget _buildLegoFourSlotGrid(StudioPalette p, StudioStore s, Set<String> enabledCodes) {
    final dna = _currentDna;
    final slot1 = _legoSlotCard(
      p: p,
      slotTag: '槽位 ①',
      title: '市场天气过滤',
      value: dna.regimeFilter,
      options: legoRegimeOptions,
      enabledCodes: enabledCodes,
      accentColor: p.cyan,
      onChanged: (v) {
        _update(() {
          dna.regimeFilter = v;
          _compileCurrentLego(updateCode: true);
        });
      },
      onLockedTap: (_) {},
    );
    final slot2 = _legoSlotCard(
      p: p,
      slotTag: '槽位 ②',
      title: '入场与因子信号（联动原料卡）',
      value: dna.entrySignal,
      options: legoEntryOptions,
      enabledCodes: enabledCodes,
      accentColor: p.emerald,
      onChanged: (v) {
        _update(() {
          dna.entrySignal = v;
          final opt = legoEntryOptions.firstWhere((o) => o.id == v, orElse: () => legoEntryOptions.first);
          if (opt.requiredModule != null && !dna.dataTags.contains(opt.requiredModule)) {
            dna.dataTags.add(opt.requiredModule!);
          }
          _compileCurrentLego(updateCode: true);
        });
      },
      onLockedTap: (opt) {
        s.showToast('🔒「${opt.label}」依赖付费原料卡，请先前往数据枢纽或设置页配置 API Key 解锁');
      },
    );
    final slot3 = _legoSlotCard(
      p: p,
      slotTag: '槽位 ③',
      title: '仓位定权算法',
      value: dna.sizingMode,
      options: legoSizingOptions,
      enabledCodes: enabledCodes,
      accentColor: p.violet,
      onChanged: (v) {
        _update(() {
          dna.sizingMode = v;
          _compileCurrentLego(updateCode: true);
        });
      },
      onLockedTap: (_) {},
    );
    final slot4 = _legoSlotCard(
      p: p,
      slotTag: '槽位 ④',
      title: '止损与风控铁律',
      value: dna.exitRule,
      options: legoExitOptions,
      enabledCodes: enabledCodes,
      accentColor: p.amber,
      onChanged: (v) {
        _update(() {
          dna.exitRule = v;
          _compileCurrentLego(updateCode: true);
        });
      },
      onLockedTap: (_) {},
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 980) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: slot1),
              const SizedBox(width: 12),
              Expanded(child: slot2),
              const SizedBox(width: 12),
              Expanded(child: slot3),
              const SizedBox(width: 12),
              Expanded(child: slot4),
            ],
          );
        }
        return Column(
          children: [
            Row(
              children: [
                Expanded(child: slot1),
                const SizedBox(width: 10),
                Expanded(child: slot2),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: slot3),
                const SizedBox(width: 10),
                Expanded(child: slot4),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _legoSlotCard({
    required StudioPalette p,
    required String slotTag,
    required String title,
    required String value,
    required List<LegoSlotOption> options,
    required Set<String> enabledCodes,
    required Color accentColor,
    required ValueChanged<String> onChanged,
    required ValueChanged<LegoSlotOption> onLockedTap,
  }) {
    final current = options.firstWhere((o) => o.id == value, orElse: () => options.first);
    final curLocked = current.requiredModule != null && !enabledCodes.contains(current.requiredModule);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: curLocked ? p.amberLine : p.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StudioDot(color: curLocked ? p.amber : accentColor, size: 6.5),
              const SizedBox(width: 6),
              Text(slotTag, style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w800, color: p.textMuted)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textPrimary)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 32,
            child: DropdownButtonFormField<String>(
              key: ValueKey('$slotTag-${current.id}'),
              initialValue: current.id,
              isExpanded: true,
              isDense: true,
              dropdownColor: p.surface,
              decoration: InputDecoration(
                contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                filled: true,
                fillColor: p.input,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: p.borderSubtle),
                ),
              ),
              style: TextStyle(fontSize: 11.6, fontWeight: FontWeight.w600, color: p.textPrimary),
              items: options.map((opt) {
                final locked = opt.requiredModule != null && !enabledCodes.contains(opt.requiredModule);
                return DropdownMenuItem<String>(
                  value: opt.id,
                  child: Text(
                    locked ? '🔒 ${opt.label}' : opt.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.6,
                      color: locked ? p.amber : p.textPrimary,
                    ),
                  ),
                );
              }).toList(),
              onChanged: (v) {
                if (v == null) return;
                final opt = options.firstWhere((o) => o.id == v, orElse: () => options.first);
                final locked = opt.requiredModule != null && !enabledCodes.contains(opt.requiredModule);
                if (locked) {
                  onLockedTap(opt);
                  return;
                }
                onChanged(v);
              },
            ),
          ),
          const SizedBox(height: 4),
          Text(
            curLocked ? '🔒 需点亮对应原料卡解锁真因子（当前自动用免费骨架试跑）' : current.desc,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.2, color: curLocked ? p.amber : p.textMuted),
          ),
        ],
      ),
    );
  }


  Future<void> _openPromptDnaDialog(BuildContext context, StudioPalette p, {required bool createNew}) async {
    final editing = createNew ? null : _currentDna;
    final nextCode = editing?.code ?? '#P-${_nextDnaSeq.toString().padLeft(3, '0')}';
    final dnaNameCtrl = TextEditingController(text: editing?.name ?? '');
    final dnaPromptCtrl = TextEditingController(text: editing?.prompt ?? '');
    String kind = editing?.strategyKind ?? 'dividend_defense';
    final hubMods = _hubModules();
    final enabledCodes = hubMods
        .where((m) => m['unlocked'] == true && m['enabled'] == true)
        .map((m) => '${m['code']}')
        .toSet();
    final selectedTags = Set<String>.from(
      (editing?.dataTags ?? const ['basic']).where((c) => enabledCodes.contains(c)),
    );
    if (selectedTags.isEmpty && enabledCodes.isNotEmpty) {
      selectedTags.add(enabledCodes.first);
    }

    void insertToken(String tok) {
      final cur = dnaPromptCtrl.text;
      final sel = dnaPromptCtrl.selection;
      if (sel.isValid && sel.start >= 0 && sel.start <= cur.length) {
        final next = '${cur.substring(0, sel.start)}$tok${cur.substring(sel.end)}';
        dnaPromptCtrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: sel.start + tok.length),
        );
      } else {
        final sep = cur.isEmpty || cur.endsWith(' ') ? '' : ' ';
        dnaPromptCtrl.text = '$cur$sep$tok';
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
            side: BorderSide(color: p.borderStrong),
          ),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                createNew ? '🧬 空白自创 Prompt 基因（DNA）' : '✎ 编辑 Prompt 基因（DNA）',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: Icon(Icons.close, size: 18, color: p.textMuted),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '自定义你的策略规则、仓位约束与风控红线；保存后将生成独立基因胶囊并随过闸策略卡永久封存。',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        flex: 6,
                        child: TextField(
                          controller: dnaNameCtrl,
                          style: TextStyle(fontSize: 12.8, color: p.textPrimary),
                          decoration: InputDecoration(
                            labelText: '基因名称',
                            hintText: '如：低波红利网格 / 均线斜率趋势',
                            filled: true,
                            fillColor: p.input,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 4,
                        child: DropdownButtonFormField<String>(
                          initialValue: kind,
                          isExpanded: true,
                          isDense: true,
                          decoration: InputDecoration(
                            labelText: '默认回测模板',
                            filled: true,
                            fillColor: p.input,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'dividend_defense', child: Text('均线稳健防守')),
                            DropdownMenuItem(value: 'cross_asset_momentum', child: Text('动量波动率轮动')),
                            DropdownMenuItem(value: 'mean_reversion', child: Text('低波均值回归')),
                          ],
                          onChanged: (v) => setS(() => kind = v ?? 'dividend_defense'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('点击快捷插入结构化变量芯片（实时注入个人交易宪法与市场规则）：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final tok in const [
                        ('{{交易宪法}}', false),
                        ('{{风控红线}}', false),
                        ('{{市场规则}}', false),
                        ('{{SparkData:基础行情}}', true),
                        ('{{SparkData:财务与基本面}}', true),
                      ])
                        InkWell(
                          onTap: () => setS(() => insertToken(tok.$1)),
                          borderRadius: BorderRadius.circular(6),
                          child: _varToken(p, '＋ ${tok.$1}', isData: tok.$2),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: dnaPromptCtrl,
                    maxLines: 5,
                    onChanged: (_) => setS(() {}),
                    style: TextStyle(fontSize: 12.8, color: p.textPrimary, height: 1.58),
                    decoration: InputDecoration(
                      labelText: 'Prompt 基因正文（支持自由编写与 {{变量}} 占位符）',
                      hintText: '例：角色：遵循 {{市场规则}} 的确定性量化工程师。目标：基于 {{SparkData:基础行情}} 编写不超过 3 个参数的周频策略，并严格服从 {{交易宪法}} 与 {{风控红线}}。',
                      alignLabelWithHint: true,
                      filled: true,
                      fillColor: p.input,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: p.elevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.violetLine),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            MiniTag.tone(p, '📜 实时编译 DNA 预览', 'violet'),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '已动态替换为当前个人交易宪法与生效市场规则真实数值',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.8, color: p.textMuted),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.store.compilePromptDna(
                            dnaPromptCtrl.text.trim().isEmpty
                                ? '角色：遵循 {{市场规则}} 的确定性量化工程师。目标：基于 {{SparkData:基础行情}} 构建自由参数 ≤ 4 的策略，并严格服从 {{交易宪法}} 与 {{风控红线}}。'
                                : dnaPromptCtrl.text.trim(),
                          ),
                          style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.48),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('绑定数据枢纽已启用原料（仅已开通且已点亮模块可勾选）：', style: TextStyle(fontSize: 11.4, color: p.textMuted)),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 8,
                    runSpacing: 7,
                    children: hubMods.map((m) {
                      final code = '${m['code'] ?? ''}';
                      final name = '${m['name'] ?? code}';
                      final usable = m['unlocked'] == true && m['enabled'] == true;
                      return FilterChip(
                        label: Text(
                          usable ? name : '🔒 $name',
                          style: TextStyle(fontSize: 11.6, color: usable && selectedTags.contains(code) ? p.emerald : p.textMuted),
                        ),
                        selected: usable && selectedTags.contains(code),
                        selectedColor: p.emeraldSoft,
                        backgroundColor: p.elevated,
                        side: BorderSide(color: usable && selectedTags.contains(code) ? p.emeraldLine : p.borderSubtle),
                        checkmarkColor: p.emerald,
                        onSelected: usable
                            ? (on) {
                                setS(() {
                                  if (on) {
                                    selectedTags.add(code);
                                  } else if (selectedTags.length > 1) {
                                    selectedTags.remove(code);
                                  }
                                });
                              }
                            : null,
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final name = dnaNameCtrl.text.trim().isEmpty ? '自创基因 $nextCode' : dnaNameCtrl.text.trim();
                final tags = selectedTags.isEmpty ? ['basic'] : selectedTags.toList();
                final tagNames = hubMods
                    .where((m) => tags.contains('${m['code']}'))
                    .map((m) => '${m['name']}')
                    .join(', ');
                final prompt = dnaPromptCtrl.text.trim().isEmpty
                    ? '角色：遵循 {{市场规则}} 的确定性量化工程师。目标：基于 {{SparkData:${tagNames.isEmpty ? '基础行情' : tagNames}}} 构建自由参数 ≤ 4 的策略，并严格服从 {{交易宪法}} 与 {{风控红线}}。'
                    : dnaPromptCtrl.text.trim();
                _update(() {
                  if (createNew) {
                    _dnaList.add(
                      _PromptDnaItem(
                        code: nextCode,
                        name: name,
                        strategyKind: kind,
                        prompt: prompt,
                        dataTags: tags,
                        isCustom: true,
                      ),
                    );
                    _nextDnaSeq += 1;
                    _activePreset = _dnaList.length - 1;
                  } else if (editing != null) {
                    editing.name = name;
                    editing.strategyKind = kind;
                    editing.prompt = prompt;
                    editing.dataTags = tags;
                  }
                  _strategyKind = kind;
                  _nameCtrl.text = name;
                });
                Navigator.pop(ctx);
                unawaited(
                  _persistCustomPromptTemplates(
                    toastMsg: createNew ? '✦ 已创建、启用并持久化自定义基因「$name」' : '✓ 已更新并持久化基因「$name」',
                  ),
                );
              },
              child: Text(createNew ? '✦ 创建并启用基因' : '✓ 保存基因改动'),
            ),
          ],
        ),
      ),
    );
    dnaNameCtrl.dispose();
    dnaPromptCtrl.dispose();
  }


  Future<void> _openAddGateDialog(BuildContext context, StudioPalette p) async {
    final gates = widget.store.ensureGatesInitialized();
    if (gates.length >= 10) {
      widget.store.showToast('考场最多支持 10 道闸门（当前已满 10/10），请先拆除任意非锁定闸门或点击「恢复默认闸门」');
      return;
    }
    final nameCtrl = TextEditingController(text: '胜率底线校验');
    final thCtrl = TextEditingController(text: '52.0');
    String metric = 'win_rate';
    String op = '>=';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('＋ 自创考场闸门（${gates.length}/10）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 460),
            child: SingleChildScrollView(
              child: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                  '新增闭合自创闸门（保留全部 6 道官方闭合闸门）属加严考场，仍保留 SSS 冲刺资格；超出当前行后会自动折行至下一行右侧反向衔接。',
                  style: TextStyle(fontSize: 11.4, color: p.textSecondary, height: 1.45),
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '闸门名称')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: metric,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '校验指标'),
                  items: const [
                    DropdownMenuItem(value: 'win_rate', child: Text('胜率 (%)')),
                    DropdownMenuItem(value: 'oos_sharpe', child: Text('样本外 OOS 夏普')),
                    DropdownMenuItem(value: 'max_dd', child: Text('最大回撤 (%)')),
                    DropdownMenuItem(value: 'cagr', child: Text('年化收益 (%)')),
                    DropdownMenuItem(value: 'corr', child: Text('库内低相关性')),
                    DropdownMenuItem(value: 'dsr_prob', child: Text('DSR 防过拟合置信度 (0~1)')),
                  ],
                  onChanged: (v) {
                    setS(() {
                      metric = v ?? 'win_rate';
                      if (metric == 'max_dd' || metric == 'corr') {
                        op = '<=';
                      } else {
                        op = '>=';
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 90,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('op_$op'),
                        initialValue: op,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(value: '>=', child: Text('>=')),
                          DropdownMenuItem(value: '<=', child: Text('<=')),
                        ],
                        onChanged: (v) => setS(() => op = v ?? '>='),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: thCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '通过阈值'),
                      ),
                    ),
                  ],
                ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final cur = widget.store.ensureGatesInitialized();
                if (cur.length >= 10) {
                  Navigator.pop(ctx);
                  widget.store.showToast('考场已达 10 道闸门上限');
                  return;
                }
                final gateName = nameCtrl.text.trim().isEmpty ? '自创闸门' : nameCtrl.text.trim();
                widget.store.addCustomGate({
                  'id': 'diy_${DateTime.now().millisecondsSinceEpoch}',
                  'name': gateName,
                  'metric': metric,
                  'op': op,
                  'threshold': double.tryParse(thCtrl.text) ?? 1.0,
                  'enabled': true,
                  'locked': false,
                  'diy': true,
                });
                _update(() {});
                Navigator.pop(ctx);
              },
              child: const Text('添加闸门'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    thCtrl.dispose();
  }

  void _openCodeEditorDialog(BuildContext context, StudioPalette p, Map<String, String> symbolOptions) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('</> 策略沙箱源码（AST 强隔离）', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.textPrimary)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 480),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 640,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _nameCtrl,
                          decoration: const InputDecoration(labelText: '策略名称', isDense: true),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 190,
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedSymbol,
                          isExpanded: true,
                          dropdownColor: p.surface,
                          style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                          decoration: const InputDecoration(labelText: '回测标的', isDense: true),
                          items: symbolOptions.entries
                              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) _update(() => _selectedSymbol = v);
                          },
                        ),
                      ),
                    ],
                  ),
              const SizedBox(height: 12),
              TextField(
                controller: _codeCtrl,
                maxLines: 12,
                style: const TextStyle(fontFamily: 'Consolas', fontSize: 12.2, color: Color(0xFFE4E4E7)),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: p.codeBg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (_latestCodeDiff.isNotEmpty) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('最近一轮研发代码 Diff 摘要：', style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w700, color: p.textSecondary)),
                ),
                const SizedBox(height: 5),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 120),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.borderSubtle),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _latestCodeDiff.map((d) {
                        final kind = '${d['kind'] ?? 'ctx'}';
                        final prefix = kind == 'add' ? '+ ' : (kind == 'del' ? '- ' : '  ');
                        final col = kind == 'add'
                            ? const Color(0xFF6EE7B7)
                            : (kind == 'del' ? const Color(0xFFFCA5A5) : const Color(0xFF94A3B8));
                        return Text('$prefix${d['line'] ?? ''}', style: TextStyle(fontFamily: 'Consolas', fontSize: 11, color: col));
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _startBoundedResearch();
            },
            child: const Text('保存并启动有界研发'),
          ),
        ],
      ),
    );
  }
}
