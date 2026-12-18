import 'package:flutter/material.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';

/// 人工为主模式下「单次临时借用 AI 员工」守卫弹窗：
/// - 已有可用 AI 员工卡：弹出极简确认窗，完成后继续保持「人工为主模式」，绝不强切模式或自动锁定代码区；
/// - 尚未配置任何可用 AI 员工：就地弹出主流模型快捷配置窗，配通后原地执行，不跳离当前页面。
Future<bool> confirmOrSetupTempAiAssist(
  BuildContext context,
  StudioPalette p,
  StudioStore s, {
  required String taskLabel,
}) async {
  // 已处于 AI 为主模式直接放行
  if (s.collabMode != 'manual') return true;

  final usable = s.providers.where((pr) {
    final st = s.resolveProviderStatus(pr);
    return st.status == 'passed' || pr['key_configured'] == true || pr['is_local'] == true;
  }).toList();

  if (usable.isNotEmpty) {
    final primary = usable.first;
    final modelName = '${primary['model_id'] ?? primary['name'] ?? 'AI 员工'}'.trim();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('manual_temp_ai_confirm_dialog'),
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.cyanLine, width: 1.2),
        ),
        title: Row(
          children: [
            Icon(Icons.smart_toy_outlined, color: p.brandAccent, size: 21),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '临时借用 AI 员工？',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 400,
          child: Text(
            '本次将临时调用「$modelName」执行「$taskLabel」。完成后仍保持「人工为主模式」，不会自动锁定代码区。',
            style: TextStyle(fontSize: 13.2, color: p.textSecondary, height: 1.55),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            key: const Key('manual_temp_ai_confirm_btn'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认执行'),
          ),
        ],
      ),
    );
    if (ok == true) {
      s.tempAiAssistModel = modelName;
    }
    return ok == true;
  }

  // 尚无已配置的 AI 员工：就地提供极简快捷配置弹窗
  const presets = <({String label, String modelId, String baseUrl})>[
    (label: 'DeepSeek', modelId: 'deepseek-reasoner', baseUrl: 'https://api.deepseek.com/v1'),
    (label: 'Qwen 通义', modelId: 'qwen-max', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
    (label: 'Kimi', modelId: 'moonshot-v1-128k', baseUrl: 'https://api.moonshot.cn/v1'),
    (label: 'Ollama 本机', modelId: 'qwen2.5-coder:14b', baseUrl: 'http://127.0.0.1:11434/v1'),
  ];

  final existingFirst = s.providers.isNotEmpty ? s.providers.first : null;
  final midCtrl = TextEditingController(
    text: '${existingFirst?['model_id'] ?? presets.first.modelId}',
  );
  final urlCtrl = TextEditingController(
    text: '${existingFirst?['base_url'] ?? presets.first.baseUrl}',
  );
  final keyCtrl = TextEditingController();
  bool obscureKey = true;
  bool saving = false;

  final configured = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) => AlertDialog(
        key: const Key('manual_temp_ai_setup_dialog'),
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.amberLine, width: 1.2),
        ),
        title: Row(
          children: [
            Icon(Icons.smart_toy_outlined, color: p.amber, size: 21),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '配一张 AI 员工卡即可临时帮忙',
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
              Text(
                '当前处于人工为主模式，还未配置可用 AI 员工。填好后将直接执行「$taskLabel」，并继续保持人工为主模式。',
                style: TextStyle(fontSize: 12.6, color: p.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: presets.map((vp) {
                  final picked = midCtrl.text.trim() == vp.modelId;
                  return InkWell(
                    onTap: () => setDlg(() {
                      midCtrl.text = vp.modelId;
                      urlCtrl.text = vp.baseUrl;
                    }),
                    borderRadius: BorderRadius.circular(7),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                      decoration: BoxDecoration(
                        color: picked ? p.cyanSoft : p.elevated,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: picked ? p.cyanLine : p.borderSubtle),
                      ),
                      child: Text(
                        vp.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: picked ? p.brandAccent : p.textSecondary,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 11),
              TextField(
                controller: midCtrl,
                decoration: const InputDecoration(labelText: '模型 ID 名称', isDense: true),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(labelText: '接口地址 (Base URL)', isDense: true),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: keyCtrl,
                obscureText: obscureKey,
                decoration: InputDecoration(
                  labelText: 'API-KEY（本机 Ollama 可留空）',
                  hintText: 'sk-...',
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(obscureKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 17),
                    onPressed: () => setDlg(() => obscureKey = !obscureKey),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('暂不需要'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    final mid = midCtrl.text.trim();
                    final url = urlCtrl.text.trim();
                    final key = keyCtrl.text.trim();
                    final isLocal = url.contains('127.0.0.1') || url.contains('localhost');
                    if (mid.isEmpty || url.isEmpty) {
                      s.showToast('请填写模型 ID 与接口地址');
                      return;
                    }
                    if (!isLocal && key.isEmpty) {
                      s.showToast('请输入 API-KEY');
                      return;
                    }
                    setDlg(() => saving = true);
                    bool ok;
                    if (existingFirst != null && '${existingFirst['id'] ?? ''}'.isNotEmpty) {
                      ok = await s.updateProviderCredentials(
                        '${existingFirst['id']}',
                        modelId: mid,
                        baseUrl: url,
                        apiKey: key.isEmpty ? null : key,
                      );
                      if (ok) {
                        await s.pingProvider('${existingFirst['id']}');
                      }
                    } else {
                      ok = await s.addProvider(mid, url, mid, key);
                    }
                    if (ok) {
                      s.tempAiAssistModel = mid;
                    }
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx, ok);
                  },
            child: Text(saving ? '保存中…' : '保存并继续执行'),
          ),
        ],
      ),
    ),
  );
  midCtrl.dispose();
  urlCtrl.dispose();
  keyCtrl.dispose();
  return configured == true;
}
