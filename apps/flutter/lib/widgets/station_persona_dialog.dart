import 'package:flutter/material.dart';
import '../api.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';

/// 轻量工位 `⚙` 按钮：卡片表面绝不铺开提示词噪音，仅在已配置自定义风格/交代时于右上角亮起极小青色圆点。
class StationPersonaGearButton extends StatelessWidget {
  final StudioPalette? p;
  final bool hasCustomPersona;
  final VoidCallback onTap;
  final double size;
  final bool darkSurface;

  const StationPersonaGearButton({
    super.key,
    this.p,
    required this.hasCustomPersona,
    required this.onTap,
    this.size = 24,
    this.darkSurface = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = p?.cyan ?? const Color(0xFF38BDF8);
    final iconColor = hasCustomPersona
        ? accent
        : (darkSurface
            ? const Color(0xCC94A3B8)
            : (p?.textMuted ?? const Color(0xFF94A3B8)));
    final bgColor = hasCustomPersona
        ? accent.withValues(alpha: 0.14)
        : (darkSurface
            ? const Color(0x2294A3B8)
            : (p?.surface.withValues(alpha: 0.65) ?? const Color(0x1E94A3B8)));
    final borderColor = hasCustomPersona
        ? accent.withValues(alpha: 0.62)
        : (darkSurface
            ? const Color(0x3894A3B8)
            : (p?.borderSubtle ?? const Color(0x3894A3B8)));

    return Tooltip(
      message: hasCustomPersona
          ? '配置岗位性格与专属交代（已自定义）'
          : '配置岗位性格与专属交代',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: borderColor, width: 0.9),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.settings_rounded,
                  size: size * 0.56,
                  color: iconColor,
                ),
              ),
              if (hasCustomPersona)
                Positioned(
                  top: -2,
                  right: -2,
                  child: Container(
                    width: 6.5,
                    height: 6.5,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.72),
                          blurRadius: 5,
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
}

/// 打开策略工坊单个工位（writer / reviewer / optimizer）的性格与专属交代弹窗。
Future<void> showWorkshopStationPersonaDialog(
  BuildContext context,
  StudioPalette p,
  StudioStore s, {
  required String slot,
  required String roleName,
  required String assignedModel,
}) async {
  final current = s.workshopPersonaFor(slot);
  final catalog = s.workshopCatalogFor(slot);
  final presets = objects(catalog['presets']);
  await showDialog<void>(
    context: context,
    builder: (_) => _StationPersonaDialog(
      p: p,
      s: s,
      stationTitle: roleName,
      departmentLabel: '${catalog['department'] ?? '策略工坊'}',
      assignedModel: assignedModel,
      initialPreset: '${current['persona_preset'] ?? catalog['default_preset'] ?? 'balanced'}',
      initialInstruction: '${current['custom_instruction'] ?? ''}',
      presets: presets,
      kernelSummary: '${catalog['kernel_summary'] ?? ''}',
      placeholder: '${catalog['placeholder'] ?? '输入你的风格侧重点或偏好（选填）'}',
      onSave: (preset, instruction) => s.saveWorkshopStationPersona(
        slot,
        personaPreset: preset,
        customInstruction: instruction,
      ),
      onReset: () => s.resetWorkshopStationPersona(slot),
    ),
  );
}

/// 打开投资研究部单个工位（5 默认工位或用户自建工位）的性格与专属交代弹窗。
Future<void> showResearchExpertPersonaDialog(
  BuildContext context,
  StudioPalette p,
  StudioStore s, {
  required JsonMap expert,
}) async {
  final expId = '${expert['id'] ?? ''}';
  if (expId.isEmpty) return;
  final catalog = s.researchCatalog();
  final presets = objects(catalog['presets']);
  await showDialog<void>(
    context: context,
    builder: (_) => _StationPersonaDialog(
      p: p,
      s: s,
      stationTitle: '${expert['name'] ?? '投研工位'}',
      departmentLabel: '${catalog['department'] ?? '投资研究部'}',
      assignedModel: '${expert['model'] ?? ''}'.trim(),
      initialPreset: '${expert['persona_preset'] ?? 'default_role'}',
      initialInstruction: '${expert['custom_instruction'] ?? ''}',
      presets: presets,
      kernelSummary: '${catalog['kernel_summary'] ?? ''}',
      placeholder: '${catalog['placeholder'] ?? '输入你最关心的排雷点或分析重点（选填）'}',
      onSave: (preset, instruction) => s.saveResearchExpertPersona(
        expId,
        personaPreset: preset,
        customInstruction: instruction,
      ),
      onReset: () => s.resetResearchExpertPersona(expId),
    ),
  );
}

class _StationPersonaDialog extends StatefulWidget {
  final StudioPalette p;
  final StudioStore s;
  final String stationTitle;
  final String departmentLabel;
  final String assignedModel;
  final String initialPreset;
  final String initialInstruction;
  final List<JsonMap> presets;
  final String kernelSummary;
  final String placeholder;
  final Future<String?> Function(String preset, String instruction) onSave;
  final Future<String?> Function() onReset;

  const _StationPersonaDialog({
    required this.p,
    required this.s,
    required this.stationTitle,
    required this.departmentLabel,
    required this.assignedModel,
    required this.initialPreset,
    required this.initialInstruction,
    required this.presets,
    required this.kernelSummary,
    required this.placeholder,
    required this.onSave,
    required this.onReset,
  });

  @override
  State<_StationPersonaDialog> createState() => _StationPersonaDialogState();
}

class _StationPersonaDialogState extends State<_StationPersonaDialog> {
  late String _selectedPreset;
  late final TextEditingController _instrCtrl;
  bool _kernelExpanded = false;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selectedPreset = widget.initialPreset;
    if (widget.presets.isNotEmpty &&
        !widget.presets.any((item) => '${item['id']}' == _selectedPreset)) {
      _selectedPreset = '${widget.presets.first['id']}';
    }
    _instrCtrl = TextEditingController(text: widget.initialInstruction);
    _instrCtrl.addListener(() {
      if (mounted) {
        setState(() {
          if (_errorText != null) _errorText = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _instrCtrl.dispose();
    super.dispose();
  }

  int get _charCount => _instrCtrl.text.trim().runes.length;
  int get _maxChars => widget.s.personaMaxInstructionChars;

  Future<void> _handleSave() async {
    if (_submitting) return;
    if (_charCount > _maxChars) {
      setState(() => _errorText = '专属交代最多填写 $_maxChars 字，请精简后再保存');
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final err = await widget.onSave(_selectedPreset, _instrCtrl.text.trim());
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _errorText = err.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _handleReset() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final err = await widget.onReset();
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _errorText = err.replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final overLimit = _charCount > _maxChars;
    final modelText = widget.assignedModel.isEmpty ? '暂未安排模型' : widget.assignedModel;

    return AlertDialog(
      key: const Key('station_persona_dialog'),
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.cyanLine.withValues(alpha: 0.7), width: 1.25),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      actionsPadding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 19, color: p.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.stationTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: p.textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              MiniTag.tone(p, widget.departmentLabel, 'violet'),
              const SizedBox(width: 6),
              MiniTag.tone(p, modelText, widget.assignedModel.isEmpty ? 'muted' : 'cyan'),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '更换顶部 AI 员工模型不会丢失本工位的性格与专属交代',
            style: TextStyle(fontSize: 11.8, color: p.textMuted),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 区块 1 · 选一种工作风格
              Text(
                '1. 选一种工作风格',
                style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: widget.presets.map((preset) {
                  final id = '${preset['id'] ?? ''}';
                  final label = '${preset['label'] ?? id}';
                  final desc = '${preset['desc'] ?? ''}';
                  final selected = id == _selectedPreset;
                  return InkWell(
                    key: Key('persona_preset_chip_$id'),
                    onTap: _submitting ? null : () => setState(() => _selectedPreset = id),
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 268,
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      decoration: BoxDecoration(
                        color: selected
                            ? p.cyanSoft.withValues(alpha: p.isDark ? 0.55 : 0.78)
                            : p.elevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected ? p.cyan : p.borderSubtle,
                          width: selected ? 1.4 : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                size: 15,
                                color: selected ? p.cyan : p.textMuted,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.8,
                                    fontWeight: FontWeight.w800,
                                    color: selected ? p.textPrimary : p.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              desc,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.4, color: p.textMuted, height: 1.35),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),

              // 区块 2 · 我给 TA 的专属交代（选填）
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '2. 我给 TA 的专属交代（选填）',
                    style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w800, color: p.textPrimary),
                  ),
                  Text(
                    '$_charCount / $_maxChars',
                    key: const Key('persona_char_counter'),
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                      color: overLimit ? p.coral : p.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              TextField(
                key: const Key('persona_instruction_input'),
                controller: _instrCtrl,
                enabled: !_submitting,
                minLines: 3,
                maxLines: 5,
                style: TextStyle(fontSize: 12.8, color: p.textPrimary, height: 1.48),
                decoration: InputDecoration(
                  hintText: widget.placeholder,
                  hintStyle: TextStyle(fontSize: 12.2, color: p.textMuted),
                  filled: true,
                  fillColor: p.input,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: overLimit ? p.coral : p.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: overLimit ? p.coral : p.borderSubtle),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: overLimit ? p.coral : p.cyan, width: 1.3),
                  ),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 6),
                Text(
                  _errorText!,
                  key: const Key('persona_error_text'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.coral),
                ),
              ],
              const SizedBox(height: 12),

              // 区块 3 · 默认折叠的系统内置安全与岗位规则（含透明隐私说明）
              Container(
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InkWell(
                      key: const Key('persona_kernel_toggle'),
                      onTap: () => setState(() => _kernelExpanded = !_kernelExpanded),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        child: Row(
                          children: [
                            Icon(Icons.shield_outlined, size: 15, color: p.emerald),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '查看系统内置安全与岗位规则（只读保护）',
                                style: TextStyle(
                                  fontSize: 12.3,
                                  fontWeight: FontWeight.w700,
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                            Icon(
                              _kernelExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                              size: 18,
                              color: p.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_kernelExpanded)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 11),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Divider(height: 1, color: p.borderSubtle),
                            const SizedBox(height: 8),
                            Text(
                              widget.kernelSummary,
                              style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.48),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '已自动生效《个人交易铁律》：${widget.s.personaConstitutionDigest}',
                              style: TextStyle(fontSize: 11.6, color: p.cyan, height: 1.45),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '隐私说明：${widget.s.personaPrivacyNotice}',
                              key: const Key('persona_privacy_notice'),
                              style: TextStyle(fontSize: 11.4, color: p.textMuted, height: 1.4),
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
      ),
      actions: [
        Row(
          children: [
            TextButton(
              key: const Key('persona_reset_btn'),
              onPressed: _submitting ? null : _handleReset,
              child: Text('恢复默认', style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w700)),
            ),
            const Spacer(),
            TextButton(
              key: const Key('persona_cancel_btn'),
              onPressed: _submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('persona_save_btn'),
              onPressed: (_submitting || overLimit) ? null : _handleSave,
              child: Text(_submitting ? '保存中…' : '保存设置'),
            ),
          ],
        ),
      ],
    );
  }
}
