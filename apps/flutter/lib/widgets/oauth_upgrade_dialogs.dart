import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/studio_store.dart';
import '../theme/studio_theme.dart';

/// 官网 OAuth 设备授权确认浮层：
/// - 展示 8 位确认码（`XXXX-XXXX`）、剩余有效倒计时与已自动拉起的官网同意页链接；
/// - 后台自动轮询授权结果，授权完成后自动关闭并续跑原操作；
/// - 明确提示凭据落盘保护方式与只读权限范围（`market-data:read`）。
class OAuthLoginModalOverlay extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const OAuthLoginModalOverlay({
    super.key,
    required this.store,
    required this.p,
  });

  @override
  State<OAuthLoginModalOverlay> createState() => _OAuthLoginModalOverlayState();
}

class _OAuthLoginModalOverlayState extends State<OAuthLoginModalOverlay> {
  Timer? _expireTimer;
  int _remainSecs = 0;
  String _trackedSession = '';

  @override
  void initState() {
    super.initState();
    _syncExpireCountdown();
  }

  @override
  void didUpdateWidget(covariant OAuthLoginModalOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncExpireCountdown();
  }

  void _syncExpireCountdown() {
    final s = widget.store;
    if (!s.oauthDialogOpen || s.oauthStatus != 'pending' || s.oauthStarting) {
      _expireTimer?.cancel();
      _expireTimer = null;
      _trackedSession = '';
      return;
    }
    final sig = '${s.oauthSessionId}|${s.oauthUserCode}';
    if (sig != _trackedSession) {
      _trackedSession = sig;
      _remainSecs = s.oauthExpiresIn.clamp(0, 3600);
      _expireTimer?.cancel();
      if (_remainSecs > 0) {
        _expireTimer = Timer.periodic(const Duration(seconds: 1), (t) {
          if (!mounted) {
            t.cancel();
            return;
          }
          setState(() {
            if (_remainSecs > 0) {
              _remainSecs -= 1;
            }
            if (_remainSecs <= 0) {
              t.cancel();
              _expireTimer = null;
            }
          });
        });
      }
    } else if (s.oauthExpiresIn > 0 && (_remainSecs - s.oauthExpiresIn).abs() > 10) {
      _remainSecs = s.oauthExpiresIn.clamp(0, 3600);
    }
  }

  String _formatCountdown(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _expireTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final p = widget.p;
    if (!store.oauthDialogOpen) return const SizedBox.shrink();
    final isPending = store.oauthStatus == 'pending';
    final isError = store.oauthStatus == 'error' ||
        store.oauthStatus == 'denied' ||
        store.oauthStatus == 'expired';
    final codeText = store.oauthUserCode.isNotEmpty ? store.oauthUserCode : '正在申请…';
    final verifyUrl = store.oauthVerifyUrl;

    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: p.isDark ? 0.62 : 0.44),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              margin: const EdgeInsets.all(20),
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isError ? p.coralLine : p.cyanLine,
                  width: 1.35,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: p.isDark ? 0.55 : 0.20),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: isError ? p.coralSoft : p.cyanSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isError ? p.coralLine : p.cyanLine),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          isError ? Icons.error_outline_rounded : Icons.verified_user_outlined,
                          size: 19,
                          color: isError ? p.coral : p.brandAccent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '使用 SparkData 账号一键登录',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: p.textPrimary,
                                  ),
                                ),
                                if (isPending && !store.oauthStarting && _remainSecs > 0)
                                  MiniTag.tone(
                                    p,
                                    '⏱ 有效 ${_formatCountdown(_remainSecs)}',
                                    _remainSecs <= 60 ? 'amber' : 'cyan',
                                  ),
                              ],
                            ),
                            Text(
                              '系统浏览器安全授权 · 自动同步全部已开通模块权限',
                              style: TextStyle(fontSize: 11.4, color: p.textMuted),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '取消登录',
                        onPressed: () => store.cancelOAuthLogin(),
                        icon: Icon(Icons.close_rounded, size: 18, color: p.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 确认码高亮框
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: p.elevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isError ? p.coralLine : p.borderStrong),
                    ),
                    child: Column(
                      children: [
                        Text(
                          '请在浏览器授权页面核对以下确认码',
                          style: TextStyle(fontSize: 11.6, color: p.textSecondary),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (store.oauthStarting) ...[
                              SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: p.brandAccent),
                              ),
                              const SizedBox(width: 10),
                            ],
                            SelectableText(
                              codeText,
                              style: TextStyle(
                                fontFamily: 'Consolas',
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 4.5,
                                color: isError ? p.coral : p.brandAccent,
                              ),
                            ),
                          ],
                        ),
                        if (verifyUrl.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SelectableText(
                            verifyUrl,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: p.textMuted,
                              fontFamily: 'Consolas',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 状态提示栏
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: isError ? p.coralSoft : p.cyanSoft.withValues(alpha: p.isDark ? 0.5 : 0.7),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: isError ? p.coralLine : p.cyanLine),
                    ),
                    child: Row(
                      children: [
                        if (isPending && !store.oauthStarting) ...[
                          SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2, color: p.brandAccent),
                          ),
                          const SizedBox(width: 9),
                        ] else ...[
                          Icon(
                            isError ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
                            size: 15,
                            color: isError ? p.coral : p.brandAccent,
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            store.oauthMessage.isNotEmpty
                                ? store.oauthMessage
                                : '等待你在系统浏览器点击「确认授权」…',
                            style: TextStyle(
                              fontSize: 12,
                              color: isError ? p.coral : p.textPrimary,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 按钮区
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      if (verifyUrl.isNotEmpty && isPending) ...[
                        StudioBtn(
                          p: p,
                          label: '📋 复制授权链接',
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: verifyUrl));
                            store.showToast('✓ 已复制官网授权链接，可粘贴至浏览器打开');
                          },
                        ),
                        StudioBtn(
                          p: p,
                          label: '🌐 重新打开浏览器',
                          variant: 'cta',
                          onTap: () => store.openExternalOfficialUrl(verifyUrl),
                        ),
                      ],
                      if (isError) ...[
                        StudioBtn(
                          p: p,
                          label: '⚙ 改为手动填 Key',
                          onTap: () {
                            store.cancelOAuthLogin();
                            store.selectNav(7);
                          },
                        ),
                        StudioBtn(
                          p: p,
                          label: '🔄 重新获取授权码',
                          variant: 'cta',
                          onTap: () => store.startOAuthLogin(openBrowser: true, preservePendingResume: true),
                        ),
                      ],
                      StudioBtn(
                        p: p,
                        label: isPending ? '取消' : '关闭',
                        onTap: () => store.cancelOAuthLogin(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '🔒 仅申请只读行情权限（market-data:read）；凭据经${store.secretStorageLabel}保护，绝不托管密码或交易权限。',
                    style: TextStyle(fontSize: 10.8, color: p.textMuted, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 全局「登录 / 开通模块 / 升级配额 → 买完原地续跑」统一弹窗：
/// 覆盖 `login_required`、`subscribe_module`、`upgrade_quota`、`reauth_required` 四种结构化场景。
class UpgradeEntitlementModalOverlay extends StatefulWidget {
  final StudioStore store;
  final StudioPalette p;

  const UpgradeEntitlementModalOverlay({
    super.key,
    required this.store,
    required this.p,
  });

  @override
  State<UpgradeEntitlementModalOverlay> createState() =>
      _UpgradeEntitlementModalOverlayState();
}

class _UpgradeEntitlementModalOverlayState
    extends State<UpgradeEntitlementModalOverlay> {
  Timer? _countdownTimer;
  int _remainingSecs = 0;
  String _trackedPromptSig = '';

  @override
  void initState() {
    super.initState();
    _syncCountdownIfNeeded();
  }

  @override
  void didUpdateWidget(covariant UpgradeEntitlementModalOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCountdownIfNeeded();
  }

  void _syncCountdownIfNeeded() {
    final prompt = widget.store.activeUpgradePrompt;
    if (prompt == null || widget.store.oauthDialogOpen) {
      _stopCountdown();
      _trackedPromptSig = '';
      return;
    }
    final sig = '${prompt['kind']}|${prompt['reason']}|${prompt['missing_module']}|${prompt['retry_after_secs']}';
    if (sig == _trackedPromptSig) return;
    _trackedPromptSig = sig;
    _stopCountdown();
    final retrySecs = (prompt['retry_after_secs'] as num?)?.toInt() ?? 0;
    if (prompt['kind'] == 'upgrade_quota' && retrySecs > 0) {
      _remainingSecs = retrySecs;
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          if (_remainingSecs > 0) {
            _remainingSecs -= 1;
          }
          if (_remainingSecs <= 0) {
            timer.cancel();
            _countdownTimer = null;
          }
        });
      });
    } else {
      _remainingSecs = 0;
    }
  }

  void _stopCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  @override
  void dispose() {
    _stopCountdown();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final p = widget.p;
    final prompt = s.activeUpgradePrompt;
    if (prompt == null || s.oauthDialogOpen) return const SizedBox.shrink();

    final kind = '${prompt['kind'] ?? 'login_required'}';
    final title = '${prompt['title'] ?? '需要升级权限以继续'}';
    final detail = '${prompt['detail'] ?? ''}';
    final primaryLabel = '${prompt['primary_label'] ?? '继续'}';
    final upgradeUrl = '${prompt['upgrade_url'] ?? 'https://spark-data.cn/plans'}';
    final missingModName = '${prompt['missing_module_name'] ?? ''}'.trim();
    final hasResume = s.hasPendingUpgradeResume;

    final (IconData iconData, Color accent, Color softBg, Color borderCol) = switch (kind) {
      'subscribe_module' => (Icons.lock_open_rounded, p.gold, p.amberSoft, p.amberLine),
      'upgrade_quota' => (Icons.speed_rounded, p.brandAccent, p.cyanSoft, p.cyanLine),
      'reauth_required' => (Icons.key_off_rounded, p.coral, p.coralSoft, p.coralLine),
      _ => (Icons.bolt_rounded, p.brandAccent, p.cyanSoft, p.cyanLine),
    };

    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: p.isDark ? 0.62 : 0.44),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Container(
              margin: const EdgeInsets.all(20),
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: borderCol, width: 1.35),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: p.isDark ? 0.55 : 0.20),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 头部
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderCol),
                        ),
                        alignment: Alignment.center,
                        child: Icon(iconData, size: 20, color: accent),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                if (missingModName.isNotEmpty)
                                  MiniTag.tone(p, '🔒 需开通：$missingModName', 'amber'),
                                if (kind == 'upgrade_quota' && _remainingSecs > 0)
                                  MiniTag.tone(p, '⏱ 频控倒计时 ${_remainingSecs}s', 'cyan'),
                                if (hasResume)
                                  MiniTag.tone(p, '✓ 完成后自动原地续跑', 'green'),
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭弹窗',
                        onPressed: () => s.dismissUpgradePrompt(),
                        icon: Icon(Icons.close_rounded, size: 18, color: p.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 详情正文
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12.8,
                      color: p.textSecondary,
                      height: 1.56,
                    ),
                  ),

                  // 等待订阅生效或刷新反馈条
                  if (s.upgradeStatusHint.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: p.elevated,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: s.waitingForSubscription ? p.emeraldLine : p.amberLine),
                      ),
                      child: Row(
                        children: [
                          if (s.refreshingEntitlements) ...[
                            SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2, color: p.emerald),
                            ),
                            const SizedBox(width: 8),
                          ] else ...[
                            Icon(
                              s.waitingForSubscription ? Icons.open_in_new_rounded : Icons.schedule_rounded,
                              size: 15,
                              color: s.waitingForSubscription ? p.emerald : p.amber,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              s.upgradeStatusHint,
                              style: TextStyle(
                                fontSize: 11.8,
                                color: p.textPrimary,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // 按场景定制主次按钮区
                  if (kind == 'login_required' || kind == 'reauth_required')
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        StudioBtn(
                          p: p,
                          label: '⚙ 手动填 API Key',
                          onTap: () {
                            s.dismissUpgradePrompt();
                            s.selectNav(7);
                          },
                        ),
                        if (missingModName.isNotEmpty && upgradeUrl.isNotEmpty)
                          StudioBtn(
                            p: p,
                            label: '🌐 前往官网订阅 ↗',
                            onTap: () => s.openExternalOfficialUrl(upgradeUrl, markWaitingSubscription: true),
                          ),
                        StudioBtn(
                          p: p,
                          label: primaryLabel.isNotEmpty ? primaryLabel : '⚡ 用 SparkData 账号一键登录',
                          variant: 'cta',
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          onTap: () => s.startOAuthLogin(openBrowser: true, preservePendingResume: true),
                        ),
                      ],
                    )
                  else if (kind == 'subscribe_module')
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            StudioBtn(
                              p: p,
                              label: '📋 复制链接',
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: upgradeUrl));
                                s.showToast('✓ 已复制官网订阅链接：$upgradeUrl');
                              },
                            ),
                            if (!s.waitingForSubscription) ...[
                              StudioBtn(
                                p: p,
                                label: s.refreshingEntitlements ? '正在刷新权限…' : '✓ 我已买完，刷新并继续',
                                variant: 'emerald',
                                onTap: s.refreshingEntitlements
                                    ? null
                                    : () => s.refreshEntitlementsAndResume(),
                              ),
                              StudioBtn(
                                p: p,
                                label: primaryLabel.isNotEmpty ? primaryLabel : '前往官网开通模块 →',
                                variant: 'cta',
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                onTap: () => s.openExternalOfficialUrl(
                                  upgradeUrl,
                                  markWaitingSubscription: true,
                                ),
                              ),
                            ] else ...[
                              StudioBtn(
                                p: p,
                                label: '🌐 重新打开订阅页',
                                onTap: () => s.openExternalOfficialUrl(
                                  upgradeUrl,
                                  markWaitingSubscription: true,
                                ),
                              ),
                              StudioBtn(
                                p: p,
                                label: s.refreshingEntitlements ? '正在刷新权限…' : '✓ 我已买完，刷新并继续',
                                variant: 'cta',
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                onTap: s.refreshingEntitlements
                                    ? null
                                    : () => s.refreshEntitlementsAndResume(),
                              ),
                            ],
                          ],
                        ),
                      ],
                    )
                  else
                    // upgrade_quota（429 频控或批量上限）
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.end,
                      children: [
                        if (hasResume)
                          StudioBtn(
                            p: p,
                            label: _remainingSecs > 0
                                ? '⏱ ${_remainingSecs}s 后重试'
                                : '▶ 立即重试原操作',
                            variant: _remainingSecs == 0 ? 'emerald' : 'default',
                            onTap: _remainingSecs > 0
                                ? null
                                : () => s.resumePendingUpgradeActionDirectly(),
                          ),
                        StudioBtn(
                          p: p,
                          label: s.refreshingEntitlements ? '刷新中…' : '✓ 我已升级，刷新并继续',
                          variant: s.waitingForSubscription ? 'cta' : 'emerald',
                          onTap: s.refreshingEntitlements
                              ? null
                              : () => s.refreshEntitlementsAndResume(),
                        ),
                        StudioBtn(
                          p: p,
                          label: primaryLabel.isNotEmpty ? primaryLabel : '前往官网升级配额档 →',
                          variant: s.waitingForSubscription ? 'default' : 'cta',
                          onTap: () => s.openExternalOfficialUrl(
                            upgradeUrl,
                            markWaitingSubscription: true,
                          ),
                        ),
                      ],
                    ),

                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '登录与支付均在系统默认浏览器官网完成，实时生效，无需重启或重新登录。',
                          style: TextStyle(fontSize: 10.6, color: p.textMuted),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => s.dismissUpgradePrompt(),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          child: Text(
                            '暂不处理',
                            style: TextStyle(fontSize: 11.2, color: p.textMuted, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
