part of '../ai_lab_page.dart';

/// 光缆五态动画枚举：
/// - slowAmber：静默待命（极低速流动的黄色光缆）
/// - fastGreenFlash：启动运行中（高速流动的绿色闪动光缆）
/// - greenSolid：两节点已通过（高亮绿色能量光缆）
/// - redFlash：下游节点被挡住/未通过（闪动红色告警光缆）
/// - skipped：手动跳过关口（淡灰虚线直通）
enum _OpticalCableMode { slowAmber, fastGreenFlash, greenSolid, redFlash, skipped }

extension _AiLabArena on _AiLabPageState {
  /// 球形蛇形双向折行策略加工与过关检查赛道：
  /// - 所有节点均为立体球形（起点 AI 球 + 6..10 道检查球 + 终点验收球）
  /// - 加粗加长的双向蛇形拓扑光缆：静默极低速流黄 → 点击启动即转高速流绿闪动 → 已过节点高亮绿、执行中节点闪黄、被挡节点及入缆双闪红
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

    ({bool skipped, bool passed, bool failed, bool testing}) gateStateAt(int gateIdx) {
      final g = displayGates[gateIdx];
      final locked = g['locked'] == true || g['metric'] == 'ast';
      final isOpen = !locked && g['enabled'] == false;
      final gr = gateResults.where((x) => x['id'] == g['id']).firstOrNull;
      final revealed = _revealedGateCount < 0 || gateIdx < _revealedGateCount;
      final testing = _boundedRunning && _activeGateIndex == gateIdx;
      final hasRes = gr != null && revealed;
      final skipped = isOpen || (hasRes && gr['skipped'] == true);
      final passed = !skipped && hasRes && gr['passed'] == true;
      final failed = !skipped && hasRes && gr['passed'] != true;
      return (skipped: skipped, passed: passed, failed: failed, testing: testing);
    }

    Widget buildLogicalNode(int logicalIdx) {
      if (logicalIdx == 0) {
        return _originSphereNode(p, hasRun: hasRun, allPassed: allPassed);
      }
      if (logicalIdx <= gateCount) {
        final gateIdx = logicalIdx - 1;
        return _gateSphereNode(
          p,
          s,
          gateIdx,
          displayGates[gateIdx],
          gateResults,
          totalGates: gateCount,
        );
      }
      return _finalTrophySphereNode(
        p,
        s,
        hasRun: hasRun,
        allPassed: allPassed,
        passedCnt: passedClosedCnt,
        totalCnt: closedTotalCnt,
        sssEligible: sssEligible,
        cagr: cagr,
        maxDd: maxDd,
        tier: tier,
      );
    }

    /// 精确对应每条连接光缆（node[edgeIdx] -> node[edgeIdx + 1]）的五态着色：
    /// - 目标节点 C 失败/被挡住 -> BC 之间光缆闪动红色（redFlash）
    /// - 源节点与目标节点均已通过 -> AB 之间光缆高亮绿色（running 时高速流绿，完成后稳态高亮绿）
    /// - 用户点击「启动策略生成」后（_boundedRunning == true）-> 活跃链路立即变为高速流动绿色闪动光缆
    /// - 静默态（未启动或未触发）-> 极低速流动的黄色光缆（slowAmber）
    _OpticalCableMode edgeMode(int edgeIdx) {
      // edgeIdx 连接 node[edgeIdx] -> node[edgeIdx + 1]
      // 1) 指向终点验收球（edgeIdx == gateCount）
      if (edgeIdx >= gateCount) {
        if (hasRun && allPassed) {
          return _boundedRunning ? _OpticalCableMode.fastGreenFlash : _OpticalCableMode.greenSolid;
        }
        if (!_boundedRunning && hasRun && !allPassed) {
          final lastSt = gateCount > 0 ? gateStateAt(gateCount - 1) : (skipped: false, passed: false, failed: true, testing: false);
          return lastSt.passed ? _OpticalCableMode.redFlash : _OpticalCableMode.slowAmber;
        }
        if (_boundedRunning) {
          return _OpticalCableMode.fastGreenFlash;
        }
        return _OpticalCableMode.slowAmber;
      }

      // 2) 指向第 gateIdx 道检查球（target = Gate[edgeIdx]）
      final targetSt = gateStateAt(edgeIdx);
      final sourceFailed = edgeIdx > 0 && gateStateAt(edgeIdx - 1).failed;
      final sourcePassed = edgeIdx == 0 ? (hasRun || _boundedRunning) : (gateStateAt(edgeIdx - 1).passed || gateStateAt(edgeIdx - 1).skipped);

      if (targetSt.skipped) {
        return _boundedRunning ? _OpticalCableMode.fastGreenFlash : _OpticalCableMode.skipped;
      }
      if (targetSt.failed) {
        // B 节点通过被 C 节点挡住 -> BC 之间光缆与 C 节点双双闪动红色
        return _OpticalCableMode.redFlash;
      }
      if (sourceFailed) {
        // 上游已经被挡住，后续未触达链路保持低速静默黄
        return _OpticalCableMode.slowAmber;
      }
      if (targetSt.passed && sourcePassed) {
        return _boundedRunning ? _OpticalCableMode.fastGreenFlash : _OpticalCableMode.greenSolid;
      }
      if (_boundedRunning) {
        // 点击启动后立即转为高速流动的绿色闪动光缆
        return _OpticalCableMode.fastGreenFlash;
      }
      return _OpticalCableMode.slowAmber;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 920 ? 4 : 3;
        const slotW = 138.0;
        const turnH = 68.0;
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
                  final reversedRow = r.isOdd; // 奇数行从右向左反向折行

                  int? logicalAtVisualCol(int c) {
                    if (!reversedRow) {
                      return c < count ? start + c : null;
                    }
                    final offsetFromRight = cols - 1 - c;
                    return offsetFromRight < count ? start + offsetFromRight : null;
                  }

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      for (int c = 0; c < cols; c++) ...[
                        SizedBox(
                          width: slotW,
                          child: Center(
                            child: Builder(
                              builder: (_) {
                                final li = logicalAtVisualCol(c);
                                return li != null ? buildLogicalNode(li) : const SizedBox.shrink();
                              },
                            ),
                          ),
                        ),
                        if (c < cols - 1)
                          Expanded(
                            child: Builder(
                              builder: (_) {
                                final leftLogical = logicalAtVisualCol(c);
                                final rightLogical = logicalAtVisualCol(c + 1);
                                if (leftLogical == null || rightLogical == null) {
                                  return const SizedBox.shrink();
                                }
                                final edgeIdx = reversedRow ? rightLogical : leftLogical;
                                final mode = edgeMode(edgeIdx);
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 24),
                                  child: _OpticalCableConnector(
                                    idleAnimation: _idleCableCtrl,
                                    fastAnimation: _beamCtrl,
                                    mode: mode,
                                    reversed: reversedRow,
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ],
                  );
                },
              ),

              // 行间垂直加长加粗 U 型折行光缆（严格居中对齐上一行尾球与下一行首球，撑满全部高度）
              if (r < rows - 1)
                Builder(
                  builder: (_) {
                    final targetCol = r.isEven ? (cols - 1) : 0;
                    final turnEdgeIdx = (r + 1) * cols - 1;
                    final mode = edgeMode(turnEdgeIdx);
                    return SizedBox(
                      height: turnH,
                      child: Row(
                        children: [
                          for (int c = 0; c < cols; c++) ...[
                            SizedBox(
                              width: slotW,
                              height: turnH,
                              child: c == targetCol
                                  ? _OpticalTurnConnector(
                                      idleAnimation: _idleCableCtrl,
                                      fastAnimation: _beamCtrl,
                                      mode: mode,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                            if (c < cols - 1) const Expanded(child: SizedBox.shrink()),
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

  /// 将检查项映射为普通投资者一秒读懂的大白话，悬停保留详细说明。
  String _plainGateName(JsonMap g) {
    final id = '${g['id'] ?? ''}';
    final metric = '${g['metric'] ?? ''}';
    if (id == 'g_ast' || metric == 'ast') return '安全不作弊';
    if (id == 'g_sharpe' || metric == 'oos_sharpe') return '新行情稳健';
    if (id == 'g_dd' || metric == 'max_dd') return '抗跌守底线';
    if (id == 'g_slip' || metric == 'slippage_cagr') return '扣费仍能赚';
    if (id == 'g_corr' || metric == 'corr') return '不与老策略撞车';
    if (id == 'g_dsr' || metric == 'dsr_prob') return '防凑巧蒙对';
    return '${g['name'] ?? ''}';
  }

  String _plainGateRule(JsonMap g, bool locked) {
    if (locked) return '安全·无偷看';
    final metric = '${g['metric'] ?? ''}';
    final op = '${g['op'] ?? '>='}';
    final th = '${g['threshold'] ?? 1.1}';
    if (metric == 'max_dd' || metric == 'slippage_cagr' || metric == 'win_rate' || metric == 'cagr') {
      return '$op $th%';
    }
    return '$op $th';
  }

  String _plainGateExplain(JsonMap g) {
    final metric = '${g['metric'] ?? ''}';
    return switch (metric) {
      'ast' => '检查代码安全且不偷看明天行情价格',
      'oos_sharpe' => '拿没见过的新行情盲考，看赚得稳不稳',
      'max_dd' => '历史从最高点往下最惨不能亏超过这条底线',
      'slippage_cagr' => '扣掉 A 股真实手续费、印花税和买卖价差后平均一年还能赚多少',
      'corr' => '检查是不是和已有策略买法几乎一样',
      'dsr_prob' => '防止反复调参数凑巧蒙对历史行情',
      _ => '${g['name'] ?? ''}',
    };
  }

  /// 起点球形节点：AI 策略加工起点
  Widget _originSphereNode(StudioPalette p, {required bool hasRun, required bool allPassed}) {
    final active = _boundedRunning;
    final passed = hasRun && !active;
    return AnimatedBuilder(
      animation: Listenable.merge([_idleCableCtrl, _beamCtrl]),
      builder: (_, __) {
        final flash = active ? (0.55 + 0.45 * math.sin(_beamCtrl.value * 2 * math.pi)) : 0.0;
        final ringCol = active
            ? Color.lerp(const Color(0xFF10B981), const Color(0xFF6EE7B7), flash)!
            : (passed ? const Color(0xFF34D399) : const Color(0xFFF59E0B));
        final grad = active
            ? const [Color(0xFF1E5B47), Color(0xFF0A2E25), Color(0xFF061B17)]
            : (passed
                ? const [Color(0xFF14533C), Color(0xFF08291E), Color(0xFF051812)]
                : const [Color(0xFF2B2415), Color(0xFF151828), Color(0xFF0B0F1C)]);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 128,
              height: 128,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: const Alignment(-0.32, -0.36),
                  radius: 0.92,
                  colors: grad,
                ),
                border: Border.all(color: ringCol, width: active ? 2.8 : 2.0),
                boxShadow: [
                  BoxShadow(
                    color: ringCol.withValues(alpha: active ? (0.45 + flash * 0.35) : (passed ? 0.34 : 0.18)),
                    blurRadius: active ? (20 + flash * 12) : 14,
                    spreadRadius: active ? (1.2 + flash * 1.4) : 0.4,
                  ),
                ],
              ),
              padding: const EdgeInsets.all(11),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'AI 加工起点',
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w900,
                      color: active ? const Color(0xFFA7F3D0) : (passed ? const Color(0xFF6EE7B7) : const Color(0xFFFDE68A)),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    _orchMode == 'single' ? '单工位' : (_orchMode == 'dual' ? '红蓝互查' : '三工位'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    active ? '第 $_currentRound/$_maxRounds 轮' : (passed ? '✓ 已生成' : '待启动'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w700,
                      color: active ? const Color(0xFF6EE7B7) : const Color(0xFFCBD5E1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 20,
              child: Text(
                '策略起点',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textSecondary),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 检查关口球形节点：
  /// - 通过：高亮绿色发光球
  /// - 正在执行：闪动黄色脉冲球
  /// - 被挡住/未通过：闪动红色告警球 + 震动反馈
  /// - 静默待检：深空玻璃球 + 暖黄细环
  Widget _gateSphereNode(
    StudioPalette p,
    StudioStore s,
    int idx,
    JsonMap g,
    List<JsonMap> gateResults, {
    int totalGates = 6,
  }) {
    final locked = g['locked'] == true || g['metric'] == 'ast';
    final isOpen = !locked && g['enabled'] == false;
    final gr = gateResults.where((x) => x['id'] == g['id']).firstOrNull;
    final revealed = _revealedGateCount < 0 || idx < _revealedGateCount;
    final testingNow = _boundedRunning && _activeGateIndex == idx;
    final hasResult = gr != null && revealed;
    final skippedNow = isOpen || (hasResult && gr['skipped'] == true);
    final passed = !skippedNow && hasResult && gr['passed'] == true;
    final failed = !skippedNow && hasResult && gr['passed'] != true;
    final isShaking = failed && _lastFailedGateId == '${g['id']}';

    final ruleTx = _plainGateRule(g, locked);
    final actualTx = '${gr?['actual_label'] ?? gr?['actual'] ?? ''}';
    final compactActual = actualTx == '0 违规 · 无前视' ? '通过' : actualTx;
    final statusTx = testingNow
        ? (isOpen ? '跳过' : '检查中…')
        : (isOpen
            ? '已跳过'
            : (passed ? '✓ ${compactActual.isEmpty ? '通过' : compactActual}' : (failed ? '✕ 未通过' : ruleTx)));

    final Widget sphere = AnimatedBuilder(
      animation: Listenable.merge([_beamCtrl, _idleCableCtrl]),
      builder: (_, __) {
        final flash = 0.5 + 0.5 * math.sin(_beamCtrl.value * 2 * math.pi);

        Color borderCol;
        List<Color> sphereGrad;
        List<BoxShadow>? shadows;
        Color statusCol;

        if (isOpen) {
          borderCol = const Color(0x5564748B);
          sphereGrad = const [Color(0xFF1D2230), Color(0xFF121622), Color(0xFF0B0E17)];
          shadows = null;
          statusCol = const Color(0xFF94A3B8);
        } else if (testingNow) {
          // 正在执行的节点：闪动的黄色
          borderCol = Color.lerp(const Color(0xFFF59E0B), const Color(0xFFFEF08A), flash)!;
          sphereGrad = [
            Color.lerp(const Color(0xFF78350F), const Color(0xFFB45309), flash)!,
            const Color(0xFF451A03),
            const Color(0xFF1C0E03),
          ];
          shadows = [
            BoxShadow(
              color: const Color(0xFFFACC15).withValues(alpha: 0.42 + flash * 0.48),
              blurRadius: 18 + flash * 16,
              spreadRadius: 1.5 + flash * 2.5,
            ),
          ];
          statusCol = const Color(0xFFFEF08A);
        } else if (failed) {
          // 被挡住/未通过的节点：闪动红色
          borderCol = Color.lerp(const Color(0xFFEF4444), const Color(0xFFFDA4AF), flash)!;
          sphereGrad = [
            Color.lerp(const Color(0xFF7F1D1D), const Color(0xFFB91C1C), flash)!,
            const Color(0xFF450A0A),
            const Color(0xFF1F0608),
          ];
          shadows = [
            BoxShadow(
              color: const Color(0xFFEF4444).withValues(alpha: 0.45 + flash * 0.48),
              blurRadius: 18 + flash * 16,
              spreadRadius: 1.5 + flash * 2.5,
            ),
          ];
          statusCol = const Color(0xFFFECDD3);
        } else if (passed) {
          // 已通过的节点：高亮绿色
          borderCol = const Color(0xFF34D399);
          sphereGrad = const [Color(0xFF10B981), Color(0xFF047857), Color(0xFF052E24)];
          shadows = const [
            BoxShadow(color: Color(0x8810B981), blurRadius: 22, spreadRadius: 1.6),
            BoxShadow(color: Color(0x446EE7B7), blurRadius: 10, spreadRadius: 0.5),
          ];
          statusCol = const Color(0xFFD1FAE5);
        } else {
          // 静默态：深空玻璃球 + 暖黄微光边
          borderCol = const Color(0x88F59E0B);
          sphereGrad = const [Color(0xFF24293D), Color(0xFF13192C), Color(0xFF0A0F1E)];
          shadows = const [
            BoxShadow(color: Color(0x28F59E0B), blurRadius: 12),
          ];
          statusCol = const Color(0xFFFDE68A);
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: '${_plainGateName(g)}（$ruleTx）\n${_plainGateExplain(g)}',
              child: AnimatedScale(
                scale: (testingNow || failed) ? (1.0 + flash * 0.045) : 1.0,
                duration: const Duration(milliseconds: 120),
                child: Container(
                  width: 128,
                  height: 128,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      center: const Alignment(-0.32, -0.36),
                      radius: 0.92,
                      colors: sphereGrad,
                    ),
                    border: Border.all(
                      color: borderCol,
                      width: (testingNow || failed || passed) ? 2.8 : 1.8,
                    ),
                    boxShadow: shadows,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                  child: Opacity(
                    opacity: isOpen ? 0.56 : 1.0,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          locked ? '第01关 🔒' : '第${(idx + 1).toString().padLeft(2, '0')}关',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: passed
                                ? const Color(0xFFD1FAE5)
                                : (testingNow ? const Color(0xFFFEF08A) : (failed ? const Color(0xFFFECDD3) : const Color(0xFFCBD5E1))),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _plainGateName(g),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.4,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            height: 1.18,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          statusTx,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: statusCol,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 20,
              child: !locked && !_boundedRunning
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () => s.toggleGateOpen('${g['id']}'),
                          borderRadius: BorderRadius.circular(5),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: isOpen ? p.amberSoft : p.input,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: isOpen ? p.amberLine : p.borderSubtle),
                            ),
                            child: Text(
                              isOpen ? '恢复' : '跳过',
                              style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: isOpen ? p.amber : p.textMuted),
                            ),
                          ),
                        ),
                        if (totalGates > 3) ...[
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => s.removeGate('${g['id']}'),
                            borderRadius: BorderRadius.circular(5),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(Icons.close_rounded, size: 13, color: p.textMuted),
                            ),
                          ),
                        ],
                      ],
                    )
                  : Text(
                      locked ? '必检安全关' : '',
                      style: TextStyle(fontSize: 10.8, color: p.textMuted),
                    ),
            ),
          ],
        );
      },
    );

    if (!isShaking) return sphere;
    return AnimatedBuilder(
      animation: _shakeCtrl,
      builder: (context, child) {
        final t = _shakeCtrl.value;
        final dx = t > 0 && t < 1 ? math.sin(t * 5 * math.pi) * (1 - t) * 7.0 : 0.0;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: sphere,
    );
  }

  /// 终点球形验收节点：全过即高闪金色/翠绿存入「运行中心」。
  Widget _finalTrophySphereNode(
    StudioPalette p,
    StudioStore s, {
    required bool hasRun,
    required bool allPassed,
    required int passedCnt,
    required int totalCnt,
    bool sssEligible = true,
    required String cagr,
    required String maxDd,
    required String tier,
  }) {
    final bt = s.lastBacktest;
    final mintBlocked = hasRun && !_isResultMintable(bt);
    final unlockedWin = hasRun && allPassed && !mintBlocked;
    final testingFinal = _boundedRunning && _activeGateIndex >= totalCnt;
    final failedFinal = !_boundedRunning && hasRun && !allPassed;

    return AnimatedBuilder(
      animation: Listenable.merge([_celebrateCtrl, _beamCtrl]),
      builder: (context, _) {
        final flash = 0.5 + 0.5 * math.sin(_beamCtrl.value * 2 * math.pi);
        final glowPulse = _celebratingPass ? (0.55 + 0.45 * math.sin(_celebrateCtrl.value * 2 * math.pi)) : 0.0;

        final Color ringCol;
        final List<Color> grad;
        final List<BoxShadow>? shadows;
        if (unlockedWin) {
          ringCol = const Color(0xFF34D399);
          grad = const [Color(0xFF10B981), Color(0xFF047857), Color(0xFF1E290F)];
          shadows = [
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.55 + glowPulse * 0.35),
              blurRadius: 24 + glowPulse * 14,
              spreadRadius: 2.0 + glowPulse * 2.0,
            ),
            const BoxShadow(color: Color(0x66EAB308), blurRadius: 16),
          ];
        } else if (testingFinal) {
          ringCol = Color.lerp(const Color(0xFFF59E0B), const Color(0xFFFEF08A), flash)!;
          grad = const [Color(0xFFB45309), Color(0xFF451A03), Color(0xFF1C0E03)];
          shadows = [
            BoxShadow(color: const Color(0xFFFACC15).withValues(alpha: 0.5 + flash * 0.4), blurRadius: 22),
          ];
        } else if (failedFinal || mintBlocked) {
          ringCol = Color.lerp(const Color(0xFFEF4444), const Color(0xFFFDA4AF), flash)!;
          grad = const [Color(0xFF991B1B), Color(0xFF450A0A), Color(0xFF1F0608)];
          shadows = [
            BoxShadow(color: const Color(0xFFEF4444).withValues(alpha: 0.45 + flash * 0.45), blurRadius: 20),
          ];
        } else {
          ringCol = const Color(0x99F59E0B);
          grad = const [Color(0xFF2E2614), Color(0xFF151929), Color(0xFF0A0F1E)];
          shadows = const [BoxShadow(color: Color(0x33F59E0B), blurRadius: 14)];
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: mintBlocked
                  ? null
                  : (unlockedWin ? () => s.selectNav(3) : (_boundedRunning ? null : _startBoundedResearch)),
              customBorder: const CircleBorder(),
              child: Container(
                width: 134,
                height: 134,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-0.30, -0.35),
                    radius: 0.92,
                    colors: grad,
                  ),
                  border: Border.all(color: ringCol, width: unlockedWin || testingFinal || failedFinal ? 3.0 : 2.0),
                  boxShadow: shadows,
                ),
                padding: const EdgeInsets.all(11),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      unlockedWin
                          ? '🏆 ${StrategyTierSpec.shortLabel(tier)}'
                          : (mintBlocked ? '🚫 暂未入库' : (failedFinal ? '未全过' : '最终验收')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.8,
                        fontWeight: FontWeight.w900,
                        color: unlockedWin ? const Color(0xFFFEF08A) : Colors.white,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      unlockedWin
                          ? '年赚 $cagr'
                          : (hasRun ? '过 $passedCnt/$totalCnt 关' : (sssEligible ? '最高 SSS' : '最高 A 级')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: unlockedWin ? const Color(0xFFD1FAE5) : const Color(0xFFCBD5E1),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      unlockedWin ? '进运行中心 →' : (failedFinal ? '最惨 $maxDd' : '全过自动入库'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.4,
                        fontWeight: FontWeight.w700,
                        color: unlockedWin ? const Color(0xFFFEF08A) : const Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 20,
              child: Text(
                unlockedWin ? '已存入运行中心' : '终点入库',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: unlockedWin ? p.emerald : p.textSecondary,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 加粗加长横向拓扑光缆（支持五态：极低速流黄 / 高速闪绿 / 高亮通绿 / 闪动告警红 / 跳过虚线）。
class _OpticalCableConnector extends StatelessWidget {
  final Animation<double> idleAnimation;
  final Animation<double> fastAnimation;
  final _OpticalCableMode mode;
  final bool reversed;

  const _OpticalCableConnector({
    required this.idleAnimation,
    required this.fastAnimation,
    required this.mode,
    this.reversed = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 36,
      child: AnimatedBuilder(
        animation: Listenable.merge([idleAnimation, fastAnimation]),
        builder: (context, _) => CustomPaint(
          size: Size.infinite,
          painter: _OpticalCablePainter(
            idlePhase: idleAnimation.value,
            fastPhase: fastAnimation.value,
            mode: mode,
            reversed: reversed,
          ),
        ),
      ),
    );
  }
}

class _OpticalCablePainter extends CustomPainter {
  final double idlePhase;
  final double fastPhase;
  final _OpticalCableMode mode;
  final bool reversed;

  _OpticalCablePainter({
    required this.idlePhase,
    required this.fastPhase,
    required this.mode,
    required this.reversed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final dir = reversed ? -1.0 : 1.0;

    if (mode == _OpticalCableMode.skipped) {
      final dash = Paint()
        ..color = const Color(0x6694A3B8)
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round;
      for (double x = 2; x < size.width - 2; x += 9) {
        canvas.drawLine(Offset(x, cy), Offset(math.min(x + 4.5, size.width - 2), cy), dash);
      }
      return;
    }

    final flashWave = 0.5 + 0.5 * math.sin(fastPhase * 2 * math.pi);

    late Color baseCol;
    late Color coreCol;
    late double glowAlpha;
    late double pulsePhase;
    late int cometCount;
    late double tubeW;

    switch (mode) {
      case _OpticalCableMode.slowAmber:
        baseCol = const Color(0xFFF59E0B);
        coreCol = const Color(0xFFFEF08A);
        glowAlpha = 0.22;
        pulsePhase = idlePhase; // 极低速流动的黄色
        cometCount = 1;
        tubeW = 6.2;
      case _OpticalCableMode.fastGreenFlash:
        baseCol = Color.lerp(const Color(0xFF10B981), const Color(0xFF6EE7B7), flashWave)!;
        coreCol = const Color(0xFFD1FAE5);
        glowAlpha = 0.34 + flashWave * 0.36;
        pulsePhase = fastPhase; // 高速流动的绿色闪动光缆
        cometCount = 3;
        tubeW = 7.4;
      case _OpticalCableMode.greenSolid:
        baseCol = const Color(0xFF10B981);
        coreCol = const Color(0xFFA7F3D0);
        glowAlpha = 0.36;
        pulsePhase = idlePhase;
        cometCount = 2;
        tubeW = 7.0;
      case _OpticalCableMode.redFlash:
        baseCol = Color.lerp(const Color(0xFFEF4444), const Color(0xFFFDA4AF), flashWave)!;
        coreCol = const Color(0xFFFFE4E6);
        glowAlpha = 0.34 + flashWave * 0.44;
        pulsePhase = fastPhase; // 闪动红色光缆
        cometCount = 2;
        tubeW = 7.6;
      case _OpticalCableMode.skipped:
        return;
    }

    // 1. 粗光缆外发光鞘层
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = baseCol.withValues(alpha: glowAlpha)
        ..strokeWidth = tubeW + 8.0
        ..strokeCap = StrokeCap.round,
    );
    // 2. 光缆主玻璃管体
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = baseCol.withValues(alpha: mode == _OpticalCableMode.slowAmber ? 0.62 : 0.90)
        ..strokeWidth = tubeW
        ..strokeCap = StrokeCap.round,
    );
    // 3. 光缆内芯导丝
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = coreCol.withValues(alpha: mode == _OpticalCableMode.slowAmber ? 0.50 : 0.80)
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    // 4. 流动能量彗星光束
    for (int i = 0; i < cometCount; i++) {
      final raw = (pulsePhase + i / cometCount) % 1.0;
      final t = reversed ? (1.0 - raw) : raw;
      final headX = t * size.width;
      final tailLen = mode == _OpticalCableMode.slowAmber ? 16.0 : 24.0;
      final tailX = (headX - tailLen * dir).clamp(0.0, size.width);
      canvas.drawLine(
        Offset(tailX, cy),
        Offset(headX, cy),
        Paint()
          ..shader = LinearGradient(
            begin: reversed ? Alignment.centerRight : Alignment.centerLeft,
            end: reversed ? Alignment.centerLeft : Alignment.centerRight,
            colors: [baseCol.withValues(alpha: 0.0), coreCol],
          ).createShader(Rect.fromLTRB(math.min(tailX, headX), cy - 4, math.max(tailX, headX), cy + 4))
          ..strokeWidth = tubeW - 1.0
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(headX, cy),
        mode == _OpticalCableMode.slowAmber ? 6.5 : 9.5,
        Paint()
          ..shader = RadialGradient(
            colors: [coreCol, baseCol.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: Offset(headX, cy), radius: mode == _OpticalCableMode.slowAmber ? 6.5 : 9.5)),
      );
      canvas.drawCircle(
        Offset(headX, cy),
        mode == _OpticalCableMode.slowAmber ? 2.6 : 3.6,
        Paint()..color = Colors.white,
      );
    }

    // 5. 中央方向光箭
    final ax = size.width * 0.5;
    final arrow = Path()
      ..moveTo(ax + 5.5 * dir, cy)
      ..lineTo(ax - 3.5 * dir, cy - 5.2)
      ..lineTo(ax - 3.5 * dir, cy + 5.2)
      ..close();
    canvas.drawPath(arrow, Paint()..color = coreCol);
  }

  @override
  bool shouldRepaint(covariant _OpticalCablePainter old) =>
      old.idlePhase != idlePhase ||
      old.fastPhase != fastPhase ||
      old.mode != mode ||
      old.reversed != reversed;
}

/// 加粗加长垂直折行光缆（严格居中连接上下两行尾球与首球，支持同样五态动效）。
class _OpticalTurnConnector extends StatelessWidget {
  final Animation<double> idleAnimation;
  final Animation<double> fastAnimation;
  final _OpticalCableMode mode;

  const _OpticalTurnConnector({
    required this.idleAnimation,
    required this.fastAnimation,
    required this.mode,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: AnimatedBuilder(
        animation: Listenable.merge([idleAnimation, fastAnimation]),
        builder: (_, __) => CustomPaint(
          size: Size.infinite,
          painter: _OpticalTurnPainter(
            idlePhase: idleAnimation.value,
            fastPhase: fastAnimation.value,
            mode: mode,
          ),
        ),
      ),
    );
  }
}

class _OpticalTurnPainter extends CustomPainter {
  final double idlePhase;
  final double fastPhase;
  final _OpticalCableMode mode;

  _OpticalTurnPainter({
    required this.idlePhase,
    required this.fastPhase,
    required this.mode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;

    if (mode == _OpticalCableMode.skipped) {
      final dash = Paint()
        ..color = const Color(0x6694A3B8)
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round;
      for (double y = 2; y < size.height - 2; y += 9) {
        canvas.drawLine(Offset(cx, y), Offset(cx, math.min(y + 4.5, size.height - 2)), dash);
      }
      return;
    }

    final flashWave = 0.5 + 0.5 * math.sin(fastPhase * 2 * math.pi);

    late Color baseCol;
    late Color coreCol;
    late double glowAlpha;
    late double pulsePhase;
    late int cometCount;
    late double tubeW;

    switch (mode) {
      case _OpticalCableMode.slowAmber:
        baseCol = const Color(0xFFF59E0B);
        coreCol = const Color(0xFFFEF08A);
        glowAlpha = 0.22;
        pulsePhase = idlePhase;
        cometCount = 1;
        tubeW = 6.2;
      case _OpticalCableMode.fastGreenFlash:
        baseCol = Color.lerp(const Color(0xFF10B981), const Color(0xFF6EE7B7), flashWave)!;
        coreCol = const Color(0xFFD1FAE5);
        glowAlpha = 0.34 + flashWave * 0.36;
        pulsePhase = fastPhase;
        cometCount = 2;
        tubeW = 7.4;
      case _OpticalCableMode.greenSolid:
        baseCol = const Color(0xFF10B981);
        coreCol = const Color(0xFFA7F3D0);
        glowAlpha = 0.36;
        pulsePhase = idlePhase;
        cometCount = 2;
        tubeW = 7.0;
      case _OpticalCableMode.redFlash:
        baseCol = Color.lerp(const Color(0xFFEF4444), const Color(0xFFFDA4AF), flashWave)!;
        coreCol = const Color(0xFFFFE4E6);
        glowAlpha = 0.34 + flashWave * 0.44;
        pulsePhase = fastPhase;
        cometCount = 2;
        tubeW = 7.6;
      case _OpticalCableMode.skipped:
        return;
    }

    canvas.drawLine(
      Offset(cx, 0),
      Offset(cx, size.height),
      Paint()
        ..color = baseCol.withValues(alpha: glowAlpha)
        ..strokeWidth = tubeW + 8.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(cx, 0),
      Offset(cx, size.height),
      Paint()
        ..color = baseCol.withValues(alpha: mode == _OpticalCableMode.slowAmber ? 0.62 : 0.90)
        ..strokeWidth = tubeW
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(cx, 0),
      Offset(cx, size.height),
      Paint()
        ..color = coreCol.withValues(alpha: mode == _OpticalCableMode.slowAmber ? 0.50 : 0.80)
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    for (int i = 0; i < cometCount; i++) {
      final raw = (pulsePhase + i / cometCount) % 1.0;
      final headY = raw * size.height;
      final tailY = (headY - 20.0).clamp(0.0, size.height);
      canvas.drawLine(
        Offset(cx, tailY),
        Offset(cx, headY),
        Paint()
          ..color = coreCol
          ..strokeWidth = tubeW - 1.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        Offset(cx, headY),
        8.5,
        Paint()
          ..shader = RadialGradient(
            colors: [coreCol, baseCol.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: Offset(cx, headY), radius: 8.5)),
      );
      canvas.drawCircle(Offset(cx, headY), 3.3, Paint()..color = Colors.white);
    }

    final ay = size.height * 0.56;
    final arrow = Path()
      ..moveTo(cx, ay + 5.5)
      ..lineTo(cx - 5.0, ay - 3.5)
      ..lineTo(cx + 5.0, ay - 3.5)
      ..close();
    canvas.drawPath(arrow, Paint()..color = coreCol);
  }

  @override
  bool shouldRepaint(covariant _OpticalTurnPainter old) =>
      old.idlePhase != idlePhase || old.fastPhase != fastPhase || old.mode != mode;
}
