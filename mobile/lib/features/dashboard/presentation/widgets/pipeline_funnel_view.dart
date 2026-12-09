import 'package:flutter/material.dart';

import '../../../../core/theme/funnel_colors.dart';
import '../../domain/entities/pipeline_funnel.dart';

/// The Home "Pipeline distribution" funnel: six stacked, tapering bands (Allocated … Not interested), each
/// showing its name and "count | percent of allocated" (Allocated shows only its count).
class PipelineFunnelView extends StatelessWidget {
  const PipelineFunnelView({super.key, required this.funnel});

  final PipelineFunnel funnel;

  static const double _height = 330;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Pipeline funnel: ${funnel.stages.map((s) => '${s.label} ${s.count}').join(', ')}',
      child: SizedBox(
        height: _height,
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: CustomPaint(painter: _FunnelPainter(funnel.stages)),
        ),
      ),
    );
  }
}

class _FunnelPainter extends CustomPainter {
  _FunnelPainter(this.stages);

  final List<FunnelStage> stages;

  @override
  void paint(Canvas canvas, Size size) {
    // Half-width at the very top and the very bottom of the funnel; it narrows evenly in between.
    final topHalf = size.width / 2 - 6;
    final bottomHalf = size.width * 0.2;
    const curve = 0.17; // how far each band's curved edge sags, as a share of its half-width
    final bandsTop = topHalf * curve + 4; // room above for the funnel's opening
    final bandsBottom = size.height - bottomHalf * curve - 4; // room below for the last band's curve
    final bandsHeight = bandsBottom - bandsTop;
    final bandHeight = bandsHeight / stages.length;
    double halfAt(double y) => topHalf + (bottomHalf - topHalf) * ((y - bandsTop) / bandsHeight);
    final cx = size.width / 2;

    for (var i = 0; i < stages.length; i++) {
      final color = FunnelColors.colorAt(FunnelColors.indexOfName(stages[i].label) ?? i);
      final y0 = bandsTop + i * bandHeight;
      final y1 = y0 + bandHeight;
      final h0 = halfAt(y0);
      final h1 = halfAt(y1);
      final rim0 = h0 * curve; // vertical radius of the curved edges, so each band looks like a ring
      final rim1 = h1 * curve;

      final band = Path()
        ..moveTo(cx - h0, y0)
        ..quadraticBezierTo(cx, y0 + rim0 * 2, cx + h0, y0)
        ..lineTo(cx + h1, y1)
        ..quadraticBezierTo(cx, y1 + rim1 * 2, cx - h1, y1)
        ..close();
      canvas.drawPath(
        band,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Color.lerp(color, Colors.black, 0.18)!,
              color,
              Color.lerp(color, Colors.white, 0.1)!,
              Color.lerp(color, Colors.black, 0.22)!,
            ],
            stops: const [0, 0.35, 0.6, 1],
          ).createShader(Rect.fromLTRB(cx - h0, y0, cx + h0, y1 + rim1 * 2)),
      );

      final textColor = stages[i].label == 'Called' ? const Color(0xFF3A2D00) : Colors.white;
      final stage = stages[i];
      final lines = <String>[stage.label, i == 0 ? '${stage.count}' : '${stage.count} | ${stage.percent}%'];
      final labelSize = (15.0 - i * 0.9).clamp(10.5, 15.0);
      final centerY = (y0 + y1) / 2 + rim0;
      final first = TextPainter(
        text: TextSpan(
          text: lines[0],
          style: TextStyle(color: textColor, fontSize: labelSize, fontWeight: FontWeight.w700),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: h1 * 2 - 12);
      final second = TextPainter(
        text: TextSpan(
          text: lines[1],
          style: TextStyle(color: textColor, fontSize: labelSize - 1, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: h1 * 2 - 12);
      final total = first.height + second.height;
      first.paint(canvas, Offset(cx - first.width / 2, centerY - total / 2));
      second.paint(canvas, Offset(cx - second.width / 2, centerY - total / 2 + first.height));
    }

    // The funnel's opening: a lighter ellipse over the top band.
    final top = Color.lerp(FunnelColors.colorAt(0), Colors.white, 0.35)!;
    final rim = Rect.fromCenter(center: Offset(cx, bandsTop), width: topHalf * 2, height: topHalf * curve * 2);
    canvas.drawOval(rim, Paint()..color = top);
    canvas.drawOval(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = FunnelColors.colorAt(0),
    );
  }

  @override
  bool shouldRepaint(covariant _FunnelPainter old) {
    if (old.stages.length != stages.length) return true;
    for (var i = 0; i < stages.length; i++) {
      if (old.stages[i].count != stages[i].count || old.stages[i].total != stages[i].total) return true;
    }
    return false;
  }
}
