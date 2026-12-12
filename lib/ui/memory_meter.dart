import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/api.dart';
import 'design.dart';

class MemoryMeter extends StatelessWidget {
  const MemoryMeter({super.key, required this.plan, this.compact = false});
  final ContextPlan plan;
  final bool compact;
  static const colors = [
    Color(0xffad90de),
    Color(0xff65bba8),
    Color(0xffdcad73),
    Color(0xff82a7d6),
  ];
  @override
  Widget build(BuildContext c) {
    final amounts = [
      plan.foundation,
      plan.factTokens,
      plan.historyTokens,
      plan.archiveTokens,
    ];
    final percent = plan.total / plan.limit * 100;
    final labels = [
      c.t('Мир и карточка', 'World & card'),
      c.t('Факты', 'Facts'),
      c.t('Диалог', 'Conversation'),
      c.t('Архив сцен', 'Earlier scenes'),
    ];
    final ring = TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: percent),
      duration: MediaQuery.disableAnimationsOf(c)
          ? Duration.zero
          : const Duration(milliseconds: 820),
      curve: Curves.easeOutCubic,
      builder: (context, phase, child) => SizedBox.square(
        dimension: compact ? 52 : 112,
        child: CustomPaint(
          painter: _Orbit(
            amounts,
            plan.limit,
            c.line,
            percent == 0 ? 0 : phase / percent,
          ),
          child: Center(
            child: Text(
              '${phase < 1 ? phase.toStringAsFixed(1) : phase.round()}%',
              style: TextStyle(
                fontSize: compact ? 11 : 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 9 : 16),
      child: Row(
        children: [
          ring,
          SizedBox(width: compact ? 10 : 22),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.t('Контекст запроса', 'Prompt context'),
                  style: TextStyle(
                    color: c.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: compact ? 12 : 16,
                  ),
                ),
                Text(
                  '≈ ${plan.total} / ${plan.limit}',
                  style: TextStyle(color: c.muted, fontSize: compact ? 11 : 14),
                ),
                if (!compact) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 5,
                      child: Row(
                        children: [
                          for (var i = 0; i < 4; i++)
                            if (amounts[i] > 0)
                              Expanded(
                                flex: amounts[i],
                                child: ColoredBox(
                                  color: colors[i],
                                  child: const SizedBox.expand(),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 14,
                    runSpacing: 5,
                    children: [
                      for (var i = 0; i < 4; i++)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, color: colors[i], size: 8),
                            const SizedBox(width: 5),
                            Text(
                              '${labels[i]} · ${amounts[i]}',
                              style: TextStyle(color: c.muted, fontSize: 12),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Orbit extends CustomPainter {
  _Orbit(this.amounts, this.limit, this.track, this.phase);
  final List<int> amounts;
  final int limit;
  final Color track;
  final double phase;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero),
        radius = size.width * .422,
        stroke = size.width * .07;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(center, radius, pen..color = track);
    final rect = Rect.fromCircle(center: center, radius: radius);
    var angle = -math.pi / 2;
    for (var i = 0; i < amounts.length; i++) {
      final sweep = math.min(amounts[i] / limit, 1.0) * 2 * math.pi * phase;
      if (sweep > 0) {
        canvas.drawArc(
          rect,
          angle,
          sweep,
          false,
          pen..color = MemoryMeter.colors[i],
        );
        angle += sweep;
      }
    }
    final point = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    canvas.drawCircle(
      point,
      stroke * .92,
      Paint()
        ..color = MemoryMeter.colors.first.withValues(alpha: .28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      point,
      stroke * .47,
      Paint()..color = MemoryMeter.colors.first,
    );
  }

  @override
  bool shouldRepaint(_Orbit old) => true;
}
