part of '../ai_lab_page.dart';

extension _AiLabArena on _AiLabPageState {
  /// 蛇形双向折行策略闯关赛道：
  /// - 偶数行（0, 2...）：从左向右流动（→）
  /// - 奇数行（1, 3...）：紧贴上一行最右侧垂直 U 型折行弯道，从右向左反向流动（←）
  /// - 任意新增自创闸门（最高 10 道）绝不横向顶出屏幕，且每张闸门卡均有充裕宽度容纳「大门敞开」与「拆除」按钮。
  Widget _buildSnakePipeline({
    required StudioPalette p,
    required StudioStore s,
    required List<JsonMap> displayGates,
    required List<JsonMap> gateResults,
    required bool hasRun,
    required bool allPassed,
    required int passedClosedCnt,
    required int closedTotalCnt,
    required int openGateCnt,
    required bool sssEligible,
    required String cagr,
    required String oos,
    required String maxDd,
    required String tier,
  }) {
    final gateCount = displayGates.length;
    final totalItems = gateCount + 2; // 0=Origin, 1..G=Gates, G+1=Trophy

    Widget buildLogicalNode(int logicalIdx) {
      if (logicalIdx == 0) {
        return _originNode(p, compact: true);
      }
      if (logicalIdx <= gateCount) {
        final gateIdx = logicalIdx - 1;
        return _gateStageCard(
          p,
          s,
          gateIdx,
          displayGates[gateIdx],
          gateResults,
          totalGates: gateCount,
          compact: true,
        );
      }
      return _finalTrophyForgeNode(
        p,
        s,
        hasRun: hasRun,
        allPassed: allPassed,
        passedCnt: passedClosedCnt,
        totalCnt: closedTotalCnt,
        openCnt: openGateCnt,
        sssEligible: sssEligible,
        cagr: cagr,
        oos: oos,
        maxDd: maxDd,
        tier: tier,
        compact: true,
      );
    }

    ({Color color, bool flowing, bool glowing, bool skippedBypass}) edgeSpec(int logicalEdgeIdx) {
      // logicalEdgeIdx = e 表示连接 item[e] -> item[e+1]
      // e < gateCount 表示馈入 Gate[e]；e == gateCount 表示馈入终点 Trophy
      if (logicalEdgeIdx >= gateCount) {
        final isTraveling = _boundedRunning && _activeGateIndex >= gateCount;
        final doneWin = hasRun && allPassed;
        final doneFail = hasRun && !allPassed && !_boundedRunning;
        return (
          color: doneWin
              ? const Color(0xFFEAB308)
              : (isTraveling ? p.cyan : (doneFail ? p.coral.withValues(alpha: 0.72) : p.borderStrong)),
          flowing: isTraveling || _celebratingPass,
          glowing: doneWin || isTraveling,
          skippedBypass: false,
        );
      }
      final isTraveling = _boundedRunning && _activeGateIndex == logicalEdgeIdx;
      if (logicalEdgeIdx == 0) {
        final started = gateResults.isNotEmpty || _boundedRunning;
        return (
          color: isTraveling ? p.cyan : (started ? p.emerald : p.borderStrong),
          flowing: isTraveling,
          glowing: started || isTraveling,
          skippedBypass: false,
        );
      }
      final prevGate = displayGates[logicalEdgeIdx - 1];
      final prevOpen = prevGate['enabled'] == false && prevGate['locked'] != true;
      final prevGr = gateResults.where((x) => x['id'] == prevGate['id']).firstOrNull;
      final prevRevealed = _revealedGateCount < 0 || logicalEdgeIdx <= _revealedGateCount;
      final prevSkipped = prevOpen || (prevGr != null && prevGr['skipped'] == true && prevRevealed);
      final prevPassed = !prevSkipped && prevGr != null && prevGr['passed'] == true && prevRevealed;
      final prevFailed = !prevSkipped && prevGr != null && prevGr['passed'] != true && prevRevealed;

      return (
        color: isTraveling
            ? p.cyan
            : (prevFailed
                ? p.coral
                : (prevSkipped ? p.textMuted : (prevPassed ? p.emerald : p.borderStrong))),
        flowing: isTraveling,
        glowing: prevPassed || isTraveling,
        skippedBypass: prevSkipped && !isTraveling,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 1060 ? 5 : (constraints.maxWidth >= 780 ? 4 : 3);
        const connW = 28.0;
        final rows = (totalItems / cols).ceil();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int r = 0; r < rows; r++) ...[
              Builder(
                builder: (_) {
                  final start = r * cols;
                  final end = math.min(start + cols, totalItems);
                  final count = end - start;
                  final reversedRow = r.isOdd; // 奇数行从右向左反向流动！

                  int? logicalAtVisualCol(int c) {
                    if (!reversedRow) {
                      return c < count ? start + c : null;
                    }
                    final offsetFromRight = cols - 1 - c;
                    return offsetFromRight < count ? start + offsetFromRight : null;
                  }

                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int c = 0; c < cols; c++) ...[
                          Expanded(
                            child: Builder(
                              builder: (_) {
                                final li = logicalAtVisualCol(c);
                                return li != null ? buildLogicalNode(li) : const SizedBox.shrink();
                              },
                            ),
                          ),
                          if (c < cols - 1)
                            Builder(
                              builder: (_) {
                                final leftLogical = logicalAtVisualCol(c);
                                final rightLogical = logicalAtVisualCol(c + 1);
                                if (leftLogical == null || rightLogical == null) {
                                  return const SizedBox(width: connW);
                                }
                                // 正向行：left -> right，逻辑边为 leftLogical；反向行：right -> left，逻辑边为 rightLogical
                                final edgeIdx = reversedRow ? rightLogical : leftLogical;
                                final spec = edgeSpec(edgeIdx);
                                return _PipelineBeamConnector(
                                  animation: _beamCtrl,
                                  color: spec.color,
                                  trackColor: p.borderSubtle,
                                  flowing: spec.flowing,
                                  glowing: spec.glowing,
                                  reversed: reversedRow,
                                  skippedBypass: spec.skippedBypass,
                                  width: connW,
                                );
                              },
                            ),
                        ],
                      ],
                    ),
                  );
                },
              ),

              // 行间垂直 U 型折行流光衔接轨道（严格居中对齐于右侧最后一列或左侧第一列！）
              if (r < rows - 1)
                Builder(
                  builder: (_) {
                    final targetCol = r.isEven ? (cols - 1) : 0;
                    final turnEdgeIdx = (r + 1) * cols - 1;
                    final spec = edgeSpec(turnEdgeIdx);
                    return SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          for (int c = 0; c < cols; c++) ...[
                            Expanded(
                              child: c == targetCol
                                  ? _SnakeTurnConnector(
                                      animation: _beamCtrl,
                                      color: spec.color,
                                      trackColor: p.borderSubtle,
                                      flowing: spec.flowing,
                                      glowing: spec.glowing,
                                      skippedBypass: spec.skippedBypass,
                                      turnLabel: r.isEven ? '↙ 反向衔接' : '↘ 折行衔接',
                                      labelColor: p.textMuted,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            if (c < cols - 1) const SizedBox(width: connW),
                          ],
                        ],
                      ),
                    );
                  },
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _originNode(StudioPalette p, {bool compact = false}) {
    final active = _boundedRunning;
    return Container(
      width: compact ? null : 158,
      padding: EdgeInsets.all(compact ? 11 : 13),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.violetSoft.withValues(alpha: active ? 0.85 : 0.45), p.elevated],
        ),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: active ? p.violet : p.violetLine, width: active ? 1.6 : 1.15),
        boxShadow: active ? [BoxShadow(color: p.violet.withValues(alpha: 0.28), blurRadius: 16)] : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              MiniTag.tone(
                p,
                _orchMode == 'single' ? '单模型' : (_orchMode == 'dual' ? '双模型攻防' : '多模型协作'),
                'violet',
              ),
              active ? PulsingBeacon(color: p.violet, size: 6.5) : StudioDot(color: p.violet, size: 6.5),
            ],
          ),
          const SizedBox(height: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('写：$_effectiveWriter', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.textPrimary)),
              if (_orchMode != 'single') ...[
                const SizedBox(height: 3),
                Text('审：$_effectiveAudit', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.brandAccent, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4.5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: p.borderSubtle),
            ),
            child: Text(
              active ? 'R$_currentRound/$_maxRounds 冲关中' : (_currentRound > 0 ? 'R$_currentRound/$_maxRounds 完成' : '待命 · 最多 $_maxRounds 轮'),
              style: TextStyle(fontSize: 10.6, fontWeight: FontWeight.w700, color: active ? p.violet : p.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _gateStageCard(
    StudioPalette p,
    StudioStore s,
    int idx,
    JsonMap g,
    List<JsonMap> gateResults, {
    int totalGates = 6,
    bool compact = false,
  }) {
    final locked = g['locked'] == true || g['metric'] == 'ast';
    final isOpen = !locked && g['enabled'] == false;
    final isDiy = g['diy'] == true || '${g['id']}'.startsWith('diy_');
    final gr = gateResults.where((x) => x['id'] == g['id']).firstOrNull;
    final revealed = _revealedGateCount < 0 || idx < _revealedGateCount;
    final testingNow = _boundedRunning && _activeGateIndex == idx;
    final hasResult = gr != null && revealed;
    final skippedNow = isOpen || (hasResult && gr['skipped'] == true);
    final passed = !skippedNow && hasResult && gr['passed'] == true;
    final failed = !skippedNow && hasResult && gr['passed'] != true;
    final isShaking = failed && _lastFailedGateId == '${g['id']}';

    final ruleTx = locked ? '零联网 · 零密钥' : '${g['op'] ?? '>='} ${g['threshold'] ?? 1.1}';
    final actualTx = '${gr?['actual_label'] ?? gr?['actual'] ?? ''}';
    final compactActual = actualTx == '0 违规 · 无前视' ? '0违规' : actualTx;
    final badgeText = testingNow
        ? (isOpen ? '⏩ 敞开直通' : '⚡ 急速冲刺中')
        : (isOpen
            ? '🔓 大门敞开 · 跳过'
            : (passed
                ? '✓ 击破 · ${compact ? compactActual : actualTx}'
                : (failed ? '✕ 拦截 · ${compact ? compactActual : actualTx}' : '待闯关')));

    final borderCol = isOpen
        ? (testingNow ? p.textSecondary : p.borderSubtle)
        : (testingNow
            ? p.cyan
            : (passed ? p.emeraldLine : (failed ? p.coral : (isDiy ? p.violetLine : p.borderStrong))));

    final cardBg = isOpen
        ? (p.isDark ? const Color(0xFF141821) : const Color(0xFFEFEDE8))
        : (testingNow
            ? p.cyanSoft.withValues(alpha: p.isDark ? 0.62 : 0.78)
            : (passed
                ? p.emeraldSoft.withValues(alpha: p.isDark ? 0.38 : 0.56)
                : (failed
                    ? p.coralSoft.withValues(alpha: p.isDark ? 0.48 : 0.72)
                    : (locked ? (p.isDark ? const Color(0xFF0D172B) : const Color(0xFFF3EFE6)) : p.elevated))));

    final Widget card = AnimatedScale(
      scale: testingNow && !isOpen ? 1.03 : 1.0,
      duration: const Duration(milliseconds: 160),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: compact ? null : 168,
        padding: EdgeInsets.all(compact ? 11 : 12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: borderCol,
            width: testingNow && !isOpen ? 1.8 : ((passed || failed) ? 1.45 : 1.0),
          ),
          boxShadow: testingNow && !isOpen
              ? [BoxShadow(color: p.cyan.withValues(alpha: 0.42), blurRadius: 18, spreadRadius: 1)]
              : (passed
                  ? [BoxShadow(color: p.emerald.withValues(alpha: 0.20), blurRadius: 12)]
                  : (failed ? [BoxShadow(color: p.coral.withValues(alpha: 0.24), blurRadius: 12)] : null)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (testingNow && !isOpen) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  minHeight: 2.5,
                  backgroundColor: p.cyan.withValues(alpha: 0.16),
                  valueColor: AlwaysStoppedAnimation<Color>(p.cyan),
                ),
              ),
              const SizedBox(height: 6),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    locked
                        ? '闸门 01 🔒'
                        : '闸门 ${(idx + 1).toString().padLeft(2, '0')}${isDiy ? '·自创' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.4,
                      fontWeight: FontWeight.w800,
                      color: isOpen
                          ? p.textMuted
                          : (testingNow ? p.cyan : (isDiy ? p.violet : p.textMuted)),
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!locked && !_boundedRunning) ...[
                      Tooltip(
                        message: isOpen
                            ? '当前为「大门敞开」状态（闯关跳过）；点击重新闭合恢复校验'
                            : '点击设为「大门敞开」（闯关跳过本关；放宽官方基准将触发公平性封顶最高 A 级）',
                        child: InkWell(
                          onTap: () => s.toggleGateOpen('${g['id']}'),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                            decoration: BoxDecoration(
                              color: isOpen ? p.amberSoft : p.input,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: isOpen ? p.amberLine : p.borderSubtle),
                            ),
                            child: Text(
                              isOpen ? '🔒 闭合' : '🔓 敞开',
                              style: TextStyle(
                                fontSize: 9.8,
                                fontWeight: FontWeight.w800,
                                color: isOpen ? p.amber : p.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: totalGates <= 3 ? '考场至少须保留 3 道闸门' : '拆除该闸门',
                        child: InkWell(
                          onTap: () => s.removeGate('${g['id']}'),
                          borderRadius: BorderRadius.circular(5),
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.close_rounded,
                              size: 13.5,
                              color: totalGates <= 3 ? p.borderStrong : p.textMuted,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    testingNow
                        ? PulsingBeacon(color: isOpen ? p.textMuted : p.cyan, size: 6.5)
                        : StudioDot(
                            color: isOpen
                                ? p.borderStrong
                                : (passed ? p.emerald : (failed ? p.coral : p.textMuted)),
                            size: 6.5,
                          ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Opacity(
              opacity: isOpen ? 0.56 : 1.0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${g['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.6,
                      fontWeight: FontWeight.w800,
                      color: isOpen ? p.textSecondary : p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isOpen ? '$ruleTx（已豁免）' : ruleTx,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.6,
                      color: p.textSecondary,
                      decoration: isOpen ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isOpen
                    ? p.surface.withValues(alpha: 0.72)
                    : (testingNow
                        ? p.cyanSoft
                        : (passed ? p.emeraldSoft : (failed ? p.coralSoft : p.surface))),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: isOpen
                      ? p.borderSubtle
                      : (testingNow ? p.cyanLine : (passed ? p.emeraldLine : (failed ? p.coralLine : p.borderSubtle))),
                ),
              ),
              child: Text(
                badgeText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.6,
                  fontWeight: FontWeight.w800,
                  color: isOpen
                      ? p.textMuted
                      : (testingNow ? p.cyan : (passed ? p.emerald : (failed ? p.coral : p.textMuted))),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (!isShaking) return card;
    return AnimatedBuilder(
      animation: _shakeCtrl,
      builder: (context, child) {
        final t = _shakeCtrl.value;
        final dx = t > 0 && t < 1 ? math.sin(t * 5 * math.pi) * (1 - t) * 7.0 : 0.0;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: card,
    );
  }

  /// 终点站：整合过关卡至流水线最后一步！过闸成功高闪高亮 + 放射星尘爆闪 + 自动直接入库策略资产库。
  Widget _finalTrophyForgeNode(
    StudioPalette p,
    StudioStore s, {
    required bool hasRun,
    required bool allPassed,
    required int passedCnt,
    required int totalCnt,
    int openCnt = 0,
    bool sssEligible = true,
    required String cagr,
    required String oos,
    required String maxDd,
    required String tier,
    bool compact = false,
  }) {
    final bt = s.lastBacktest;
    final mintBlocked = hasRun && !_isResultMintable(bt);
    final unlockedWin = hasRun && allPassed && !mintBlocked;

    return AnimatedBuilder(
      animation: _celebrateCtrl,
      builder: (context, _) {
        final glowPulse = _celebratingPass ? (0.55 + 0.45 * math.sin(_celebrateCtrl.value * 2 * math.pi)) : 0.0;
        final sweepAngle = _celebratingPass ? _celebrateCtrl.value * 2 * math.pi : 0.0;

        return Container(
          width: compact ? null : 242,
          padding: EdgeInsets.all(unlockedWin ? 2.4 : 1.2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            gradient: unlockedWin
                ? SweepGradient(
                    transform: GradientRotation(sweepAngle),
                    colors: const [
                      Color(0xFFFEF08A),
                      Color(0xFFEAB308),
                      Color(0xFF34D399),
                      Color(0xFF38BDF8),
                      Color(0xFFFEF08A),
                    ],
                  )
                : null,
            color: unlockedWin ? null : (hasRun && !allPassed ? p.coralLine : const Color(0x448AB4F8)),
            boxShadow: unlockedWin
                ? [
                    BoxShadow(
                      color: const Color(0xFFEAB308).withValues(alpha: 0.38 + glowPulse * 0.42),
                      blurRadius: 20 + glowPulse * 20,
                      spreadRadius: glowPulse * 3.0,
                    ),
                  ]
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13.5),
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: unlockedWin
                            ? const [Color(0xFF2B220B), Color(0xFF14151E), Color(0xFF11231E)]
                            : (hasRun && !allPassed
                                ? const [Color(0xFF261318), Color(0xFF12121A)]
                                : const [Color(0xFF161A26), Color(0xFF0E1119)]),
                      ),
                    ),
                  ),
                ),
                if (unlockedWin)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _VictoryStarburstPainter(phase: _celebrateCtrl.value),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
                              decoration: BoxDecoration(
                                gradient: unlockedWin
                                    ? const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFEAB308)])
                                    : null,
                                color: unlockedWin
                                    ? null
                                    : (hasRun && !allPassed ? const Color(0x33F43F5E) : const Color(0x22FFFFFF)),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                unlockedWin
                                    ? '🏆 ${StrategyTierSpec.shortLabel(tier)} 晋级'
                                    : (mintBlocked
                                        ? '🚫 证据受限禁铸'
                                        : (hasRun && !allPassed ? '💥 拦截未入库' : '🔒 终极过关卡')),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.2,
                                  fontWeight: FontWeight.w900,
                                  color: unlockedWin
                                      ? const Color(0xFF1C1403)
                                      : (hasRun && !allPassed ? const Color(0xFFFDA4AF) : const Color(0xFFCBD5E1)),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            hasRun ? '$passedCnt/$totalCnt 过闸' : (sssEligible ? '最高 SSS' : '最高 A 级'),
                            style: TextStyle(
                              fontSize: 10.2,
                              fontWeight: FontWeight.w700,
                              color: unlockedWin
                                  ? const Color(0xFFFEF08A)
                                  : (!sssEligible ? const Color(0xFFFBBF24) : const Color(0xFF94A3B8)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        unlockedWin && _lastPromotedName.isNotEmpty ? _lastPromotedName : _nameCtrl.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.2,
                          fontWeight: FontWeight.w800,
                          color: unlockedWin ? const Color(0xFFFEFCE8) : const Color(0xFFE2E8F0),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        unlockedWin
                            ? '年化 $cagr · 夏普 $oos · 回撤 $maxDd\n已通过证据验印入库策略资产库'
                            : (mintBlocked
                                ? '当前受证据链或宪法红线限制（如合成数据/无Python沙箱/禁买黑名单），禁止铸卡入库'
                                : (hasRun
                                    ? '本轮未突破全部闭合硬闸门，禁止铸卡入库'
                                    : (sssEligible
                                        ? '全闸通过保底定 S，具备充分真实证据可晋升 SS / SSS'
                                        : '当前考场含${openCnt > 0 ? '$openCnt道敞开/' : ''}放宽项，公平性封顶最高 A 级'))),
                        style: TextStyle(
                          fontSize: 10.4,
                          height: 1.4,
                          color: unlockedWin
                              ? const Color(0xFFA7F3D0)
                              : (!sssEligible ? const Color(0xFFFDE68A) : const Color(0xFF94A3B8)),
                        ),
                      ),
                      const SizedBox(height: 9),
                      InkWell(
                        onTap: mintBlocked
                            ? null
                            : (unlockedWin ? () => s.selectNav(3) : (_boundedRunning ? null : _startBoundedResearch)),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 6.5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: unlockedWin
                                ? const LinearGradient(colors: [Color(0xFFFEF08A), Color(0xFFEAB308)])
                                : null,
                            color: unlockedWin ? null : const Color(0x1EFFFFFF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: unlockedWin ? const Color(0xFFFEF08A) : const Color(0x33FFFFFF),
                            ),
                          ),
                          child: Text(
                            unlockedWin
                                ? '✦ 前往策略资产库管理 →'
                                : (mintBlocked
                                    ? '🚫 铸卡已禁用（证据受限）'
                                    : (_boundedRunning ? '⚡ 冲刺闯关中…' : '▶ 启动闯关解锁入库')),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: unlockedWin ? const Color(0xFF140E02) : const Color(0xFFE2E8F0),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

}

/// 高燃策略闯关双向流光连接轨道（支持左→右与右→左反向折行流光、大门敞开低阻虚线穿行及多粒子彗星尾迹）。
class _PipelineBeamConnector extends StatelessWidget {
  final Animation<double> animation;
  final Color color;
  final Color trackColor;
  final bool flowing;
  final bool glowing;
  final bool reversed;
  final bool skippedBypass;
  final double width;

  const _PipelineBeamConnector({
    required this.animation,
    required this.color,
    required this.trackColor,
    required this.flowing,
    required this.glowing,
    this.reversed = false,
    this.skippedBypass = false,
    this.width = 28,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Center(
        child: SizedBox(
          width: width,
          height: 28,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) => CustomPaint(
              painter: _ConnectorPainter(
                phase: flowing ? animation.value : 0.0,
                color: color,
                trackColor: trackColor,
                flowing: flowing,
                glowing: glowing,
                reversed: reversed,
                skippedBypass: skippedBypass,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectorPainter extends CustomPainter {
  final double phase;
  final Color color;
  final Color trackColor;
  final bool flowing;
  final bool glowing;
  final bool reversed;
  final bool skippedBypass;

  _ConnectorPainter({
    required this.phase,
    required this.color,
    required this.trackColor,
    required this.flowing,
    required this.glowing,
    required this.reversed,
    required this.skippedBypass,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;

    if (skippedBypass) {
      // 大门敞开：灰阶低阻虚线直通轨
      final dashPaint = Paint()
        ..color = color.withValues(alpha: 0.52)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      for (double x = 2; x < size.width - 2; x += 6.5) {
        canvas.drawLine(Offset(x, cy), Offset(math.min(x + 3.2, size.width - 2), cy), dashPaint);
      }
    } else {
      // 能量轨底层柔光
      if (glowing) {
        canvas.drawLine(
          Offset(0, cy),
          Offset(size.width, cy),
          Paint()
            ..color = color.withValues(alpha: 0.24)
            ..strokeWidth = 7.0
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawLine(
        Offset(0, cy),
        Offset(size.width, cy),
        Paint()
          ..color = glowing ? color.withValues(alpha: 0.72) : trackColor
          ..strokeWidth = glowing ? 3.2 : 2.2
          ..strokeCap = StrokeCap.round,
      );
    }

    // 清晰方向箭头（偶数行指向右 →，奇数行指向左 ←）
    final arrowX = size.width * 0.5;
    final dir = reversed ? -1.0 : 1.0;
    final arrowPath = Path()
      ..moveTo(arrowX + 4.0 * dir, cy)
      ..lineTo(arrowX - 2.6 * dir, cy - 4.0)
      ..lineTo(arrowX - 2.6 * dir, cy + 4.0)
      ..close();
    canvas.drawPath(
      arrowPath,
      Paint()..color = glowing ? color : (skippedBypass ? color.withValues(alpha: 0.55) : trackColor),
    );

    if (flowing) {
      // 3 粒子高速彗星光束 + 拖尾能量线
      final t = reversed ? (1.0 - phase) : phase;
      final headX = t * size.width;
      final tailX = (headX - 13.0 * dir).clamp(0.0, size.width);
      canvas.drawLine(
        Offset(tailX, cy),
        Offset(headX, cy),
        Paint()
          ..shader = LinearGradient(
            begin: reversed ? Alignment.centerRight : Alignment.centerLeft,
            end: reversed ? Alignment.centerLeft : Alignment.centerRight,
            colors: [color.withValues(alpha: 0.0), color],
          ).createShader(Rect.fromLTRB(math.min(tailX, headX), cy - 3, math.max(tailX, headX), cy + 3))
          ..strokeWidth = 4.4
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(headX, cy),
        8.5,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: Offset(headX, cy), radius: 8.5)),
      );
      canvas.drawCircle(Offset(headX, cy), 3.6, Paint()..color = Colors.white);

      // 第二跟随微光脉冲粒子，强化急速冲刺感
      final t2 = reversed ? (1.0 - ((phase + 0.5) % 1.0)) : ((phase + 0.5) % 1.0);
      final bx2 = t2 * size.width;
      canvas.drawCircle(Offset(bx2, cy), 2.4, Paint()..color = color.withValues(alpha: 0.85));
    }
  }

  @override
  bool shouldRepaint(covariant _ConnectorPainter old) =>
      old.phase != phase ||
      old.color != color ||
      old.flowing != flowing ||
      old.glowing != glowing ||
      old.reversed != reversed ||
      old.skippedBypass != skippedBypass;
}

/// 蛇形赛道行间垂直 U 型折行流光轨道（严密居中于上一行末尾列与下一行首列之间，带流光彗星与方向标识）。
class _SnakeTurnConnector extends StatelessWidget {
  final Animation<double> animation;
  final Color color;
  final Color trackColor;
  final bool flowing;
  final bool glowing;
  final bool skippedBypass;
  final String turnLabel;
  final Color labelColor;

  const _SnakeTurnConnector({
    required this.animation,
    required this.color,
    required this.trackColor,
    required this.flowing,
    required this.glowing,
    required this.skippedBypass,
    required this.turnLabel,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) => CustomPaint(
              painter: _SnakeTurnPainter(
                phase: flowing ? animation.value : 0.0,
                color: color,
                trackColor: trackColor,
                flowing: flowing,
                glowing: glowing,
                skippedBypass: skippedBypass,
              ),
            ),
          ),
        ),
        Transform.translate(
          offset: const Offset(48, 0),
          child: Text(
            turnLabel,
            style: TextStyle(
              fontSize: 9.8,
              fontWeight: FontWeight.w800,
              color: glowing ? color : labelColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _SnakeTurnPainter extends CustomPainter {
  final double phase;
  final Color color;
  final Color trackColor;
  final bool flowing;
  final bool glowing;
  final bool skippedBypass;

  _SnakeTurnPainter({
    required this.phase,
    required this.color,
    required this.trackColor,
    required this.flowing,
    required this.glowing,
    required this.skippedBypass,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    if (skippedBypass) {
      final dashPaint = Paint()
        ..color = color.withValues(alpha: 0.52)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      for (double y = 2; y < size.height - 2; y += 6.5) {
        canvas.drawLine(Offset(cx, y), Offset(cx, math.min(y + 3.2, size.height - 2)), dashPaint);
      }
    } else {
      if (glowing) {
        canvas.drawLine(
          Offset(cx, 0),
          Offset(cx, size.height),
          Paint()
            ..color = color.withValues(alpha: 0.24)
            ..strokeWidth = 7.5
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawLine(
        Offset(cx, 0),
        Offset(cx, size.height),
        Paint()
          ..color = glowing ? color.withValues(alpha: 0.78) : trackColor
          ..strokeWidth = glowing ? 3.2 : 2.2
          ..strokeCap = StrokeCap.round,
      );
    }

    // 向下流动箭头
    final ay = size.height * 0.56;
    final arrow = Path()
      ..moveTo(cx, ay + 4.5)
      ..lineTo(cx - 4.2, ay - 2.5)
      ..lineTo(cx + 4.2, ay - 2.5)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()..color = glowing ? color : (skippedBypass ? color.withValues(alpha: 0.55) : trackColor),
    );

    if (flowing) {
      final by = phase * size.height;
      final tailY = (by - 14.0).clamp(0.0, size.height);
      canvas.drawLine(
        Offset(cx, tailY),
        Offset(cx, by),
        Paint()
          ..color = color
          ..strokeWidth = 4.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(cx, by),
        8.0,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: Offset(cx, by), radius: 8.0)),
      );
      canvas.drawCircle(Offset(cx, by), 3.4, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant _SnakeTurnPainter old) =>
      old.phase != phase ||
      old.color != color ||
      old.flowing != flowing ||
      old.glowing != glowing ||
      old.skippedBypass != skippedBypass;
}

/// 过闸胜利星尘放射微光（装饰终点过关卡，强化破闸胜利喜悦感）。
class _VictoryStarburstPainter extends CustomPainter {
  final double phase;

  _VictoryStarburstPainter({required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.82;
    final cy = size.height * 0.24;
    for (int i = 0; i < 8; i++) {
      final angle = (i / 8.0) * 2 * math.pi + phase * 1.4;
      final pulse = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi + i * 1.1));
      final dist = 14.0 + pulse * 26.0;
      final px = cx + math.cos(angle) * dist;
      final py = cy + math.sin(angle) * dist;
      final col = i.isEven ? const Color(0xFFFEF08A) : const Color(0xFF6EE7B7);
      canvas.drawCircle(
        Offset(px, py),
        1.5 + pulse * 1.4,
        Paint()..color = col.withValues(alpha: 0.25 + pulse * 0.55),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VictoryStarburstPainter old) => old.phase != phase;
}
