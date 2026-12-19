import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

/// The ManyKee mark: the brand's K on a rounded square, drawn from
/// brand/marks/manykee.svg in the theme's primary colours.
class ManyKeeMark extends StatelessWidget {
  const ManyKeeMark({this.size = 32, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = MTheme.of(context).colors;
    return Semantics(
      image: true,
      label: 'ManyKee',
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _MarkPainter(
            background: colors.primary,
            glyph: colors.primaryForeground,
          ),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.background, required this.glyph});

  final Color background;
  final Color glyph;

  // The SVG's 64-unit view box.
  static const double _box = 64;

  static final Path _k = Path()
    ..moveTo(47.0, 44.657)
    ..lineTo(47.0, 42.923)
    ..lineTo(45.93, 42.923)
    ..cubicTo(43.974, 42.923, 43.863, 42.775, 43.421, 42.185)
    ..lineTo(33.457, 29.122)
    ..lineTo(42.314, 21.742)
    ..cubicTo(43.125, 21.078, 44.675, 21.078, 45.782, 21.078)
    ..lineTo(46.409, 21.078)
    ..lineTo(46.409, 19.344)
    ..cubicTo(44.933, 19.454, 42.83, 19.454, 42.646, 19.454)
    ..cubicTo(41.243, 19.454, 38.587, 19.454, 37.258, 19.344)
    ..lineTo(37.258, 21.078)
    ..cubicTo(37.738, 21.078, 38.476, 21.078, 39.398, 21.262)
    ..cubicTo(39.989, 21.41, 39.546, 21.373, 39.878, 21.484)
    ..lineTo(26.225, 32.886)
    ..lineTo(26.225, 21.078)
    ..lineTo(30.21, 21.078)
    ..lineTo(30.21, 19.344)
    ..cubicTo(28.808, 19.454, 25.192, 19.454, 23.605, 19.454)
    ..cubicTo(22.018, 19.454, 18.402, 19.454, 17.0, 19.344)
    ..lineTo(17.0, 21.078)
    ..lineTo(20.985, 21.078)
    ..lineTo(20.985, 42.923)
    ..lineTo(17.0, 42.923)
    ..lineTo(17.0, 44.657)
    ..cubicTo(18.402, 44.546, 22.018, 44.546, 23.605, 44.546)
    ..cubicTo(25.192, 44.546, 28.808, 44.546, 30.21, 44.657)
    ..lineTo(30.21, 42.923)
    ..lineTo(26.225, 42.923)
    ..lineTo(26.225, 35.174)
    ..lineTo(29.915, 32.111)
    ..lineTo(37.517, 42.111)
    ..cubicTo(37.701, 42.332, 37.701, 42.406, 37.812, 42.627)
    ..cubicTo(37.148, 42.923, 36.41, 42.923, 35.118, 42.923)
    ..lineTo(35.118, 44.657)
    ..cubicTo(36.631, 44.546, 39.952, 44.546, 41.612, 44.546)
    ..cubicTo(43.088, 44.546, 45.635, 44.546, 47.0, 44.657)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _box, size.height / _box);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, _box, _box),
        const Radius.circular(14),
      ),
      Paint()..color = background,
    );
    canvas.drawPath(_k, Paint()..color = glyph);
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) =>
      oldDelegate.background != background || oldDelegate.glyph != glyph;
}
