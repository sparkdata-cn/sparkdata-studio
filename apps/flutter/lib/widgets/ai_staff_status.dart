import 'package:flutter/material.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';
import 'studio_fx.dart';

/// 顶部工位条共用的 5 态 AI 员工连通性状态标签（与第 2 幕红黄绿灯 100% 拉齐）：
/// - 空位：待安排（灰）
/// - 探测中：测通中（蓝脉冲）
/// - 已通过：已通（绿，悬停可看延迟）
/// - 未通过：断开（红，悬停可看原因）
/// - 未测试：未测（黄）
class AiStationStatusBadge extends StatelessWidget {
  final StudioPalette p;
  final bool assigned;
  final bool isPinging;
  final String status; // 'passed' | 'failed' | 'untested' | 'unassigned'
  final int latencyMs;
  final String message;

  const AiStationStatusBadge({
    super.key,
    required this.p,
    required this.assigned,
    required this.isPinging,
    required this.status,
    this.latencyMs = 0,
    this.message = '',
  });

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color fg;
    final Color bg;
    final Color border;
    final String tip;

    if (!assigned) {
      label = '待安排';
      fg = p.textMuted;
      bg = p.surface.withValues(alpha: p.isDark ? 0.5 : 0.7);
      border = p.borderSubtle;
      tip = '该工位尚未安排 AI 员工';
    } else if (isPinging) {
      label = '测通中';
      fg = p.brandAccent;
      bg = p.cyanSoft;
      border = p.cyanLine;
      tip = '正在快速检测 AI 模型连通性…';
    } else if (status == 'passed') {
      label = '已通';
      fg = p.emerald;
      bg = p.emeraldSoft;
      border = p.emeraldLine;
      tip = latencyMs > 0 ? '连通正常 · ${latencyMs}ms' : '连通正常';
    } else if (status == 'failed') {
      label = '断开';
      fg = p.coral;
      bg = p.coralSoft;
      border = p.coralLine;
      tip = message.trim().isNotEmpty ? '连通失败：${message.trim()}' : '连通未通过，请检查 API-KEY 或接口地址';
    } else {
      label = '未测';
      fg = p.amber;
      bg = p.amberSoft;
      border = p.amberLine;
      tip = '尚未测通，点击主按钮时将自动静默快测';
    }

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPinging)
            PulsingBeacon(color: fg, size: 6.2)
          else
            StudioDot(color: fg, size: 6.0),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.8,
              fontWeight: FontWeight.w800,
              color: fg,
              height: 1.1,
            ),
          ),
        ],
      ),
    );

    return Tooltip(message: tip, child: pill);
  }
}

/// 投资研究与策略工坊共用的双行等高 AI 员工工位卡：
/// - 左侧：机器人状态头像（仅已通/测通中运转）
/// - 右侧第 1 行：工位角色名称（完整展示不挤占）
/// - 右侧第 2 行：模型名称 + 5 态连通状态标签（空位仅展示「待安排」标签，上下齐平零冗余）
class AiStationCard extends StatelessWidget {
  final StudioPalette p;
  final String roleName;
  final String assignedModel;
  final bool isPinging;
  final String status; // 'passed' | 'failed' | 'untested' | 'unassigned'
  final int latencyMs;
  final String message;

  const AiStationCard({
    super.key,
    required this.p,
    required this.roleName,
    required this.assignedModel,
    required this.isPinging,
    required this.status,
    this.latencyMs = 0,
    this.message = '',
  });

  @override
  Widget build(BuildContext context) {
    final assigned = assignedModel.trim().isNotEmpty;
    final dotCol = !assigned
        ? p.textMuted
        : (isPinging
            ? p.brandAccent
            : (status == 'passed'
                ? p.emerald
                : (status == 'failed' ? p.coral : p.amber)));
    final borderCol = !assigned
        ? p.borderSubtle
        : (isPinging
            ? p.cyanLine
            : (status == 'passed'
                ? p.emeraldLine
                : (status == 'failed' ? p.coralLine : p.amberLine)));

    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderCol),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          WorkingRobotAvatar(
            statusColor: dotCol,
            working: assigned && (status == 'passed' || isPinging),
            isDark: p.isDark,
            size: 28,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  roleName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.4,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (assigned) ...[
                      Flexible(
                        child: Text(
                          assignedModel.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.3,
                            fontWeight: FontWeight.w600,
                            color: p.brandAccent,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    AiStationStatusBadge(
                      p: p,
                      assigned: assigned,
                      isPinging: isPinging,
                      status: status,
                      latencyMs: latencyMs,
                      message: message,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 当主按钮前置静默快测发现工位为空或 AI 员工连通失败时的极简提示小窗：
/// - 主按钮：「去配置 AI 员工」（直跳第 2 幕，改完一键返回原页面）
/// - 次按钮：「仅用本机数据先跑」（免死胡同） + 「取消」
Future<String?> showAiPreflightBlockedDialog(
  BuildContext context,
  StudioPalette p,
  StudioStore s, {
  required AiPreflightResult result,
  required String fallbackLabel,
}) {
  final title = result.allEmpty ? '还没有安排 AI 员工' : 'AI 员工连通测试未通过';
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('ai_preflight_blocked_dialog'),
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: result.allEmpty ? p.amberLine : p.coralLine, width: 1.25),
      ),
      title: Row(
        children: [
          Icon(
            result.allEmpty ? Icons.smart_toy_outlined : Icons.wifi_off_rounded,
            size: 20,
            color: result.allEmpty ? p.amber : p.coral,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final issue in result.issues)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: p.elevated,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: result.allEmpty ? p.amberLine : p.coralLine),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StudioDot(color: result.allEmpty ? p.amber : p.coral, size: 6.5),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            issue.modelName == '未安排'
                                ? '${issue.role} · 未安排'
                                : '${issue.role}（${issue.modelName}）',
                            style: TextStyle(
                              fontSize: 12.6,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      issue.reason,
                      style: TextStyle(fontSize: 11.8, color: p.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('ai_preflight_cancel_btn'),
          onPressed: () => Navigator.pop(ctx, 'cancel'),
          child: const Text('取消'),
        ),
        OutlinedButton(
          key: const Key('ai_preflight_fallback_local_btn'),
          onPressed: () => Navigator.pop(ctx, 'fallback_local'),
          child: Text(fallbackLabel),
        ),
        FilledButton(
          key: const Key('ai_preflight_config_ai_btn'),
          onPressed: () => Navigator.pop(ctx, 'config_ai'),
          child: const Text('去配置 AI 员工'),
        ),
      ],
    ),
  );
}
