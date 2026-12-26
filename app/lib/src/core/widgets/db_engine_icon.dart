import 'package:flutter/material.dart';

import '../../features/workspace/models/workspace_models.dart';

/// Crisp GPU-rendered vector brand icons for each supported database engine
/// (PostgreSQL, MySQL, MariaDB, SQLite). Zero WebView / zero raster blur at any DPI.
class DbEngineIcon extends StatelessWidget {
  const DbEngineIcon({
    super.key,
    required this.engine,
    this.size = 20,
    this.showBadge = false,
  });

  final DbEngineKind engine;
  final double size;
  final bool showBadge;

  static Color primaryColorFor(DbEngineKind engine) => switch (engine) {
    DbEngineKind.postgres => const Color(0xFF336791),
    DbEngineKind.mysql => const Color(0xFF00758F),
    DbEngineKind.mariaDb => const Color(0xFFC0765A),
    DbEngineKind.sqlite => const Color(0xFF0F80CC),
    DbEngineKind.duckDb => const Color(0xFFEAB308),
    DbEngineKind.mongoDb => const Color(0xFF10AA50),
    DbEngineKind.redis => const Color(0xFFDC382D),
  };

  static Color badgeBgFor(DbEngineKind engine, Brightness brightness) {
    final base = primaryColorFor(engine);
    return base.withValues(alpha: brightness == Brightness.dark ? 0.22 : 0.12);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final glyphSize = showBadge ? size * 0.68 : size;

    final glyph = CustomPaint(
      key: Key('db_engine_icon_${engine.name}'),
      size: Size.square(glyphSize),
      painter: _DbEngineGlyphPainter(engine: engine, brightness: brightness),
    );

    if (!showBadge) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(child: glyph),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: badgeBgFor(engine, brightness),
        borderRadius: BorderRadius.circular(size * 0.26),
        border: Border.all(
          color: primaryColorFor(engine).withValues(
            alpha: brightness == Brightness.dark ? 0.45 : 0.28,
          ),
        ),
      ),
      child: Center(child: glyph),
    );
  }
}

class _DbEngineGlyphPainter extends CustomPainter {
  const _DbEngineGlyphPainter({
    required this.engine,
    required this.brightness,
  });

  final DbEngineKind engine;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    switch (engine) {
      case DbEngineKind.postgres:
        _paintPostgres(canvas, s);
      case DbEngineKind.mysql:
        _paintMySql(canvas, s);
      case DbEngineKind.mariaDb:
        _paintMariaDb(canvas, s);
      case DbEngineKind.sqlite:
        _paintSqlite(canvas, s);
      case DbEngineKind.duckDb:
        _paintDuckDb(canvas, s);
      case DbEngineKind.mongoDb:
        _paintMongoDb(canvas, s);
      case DbEngineKind.redis:
        _paintRedis(canvas, s);
    }
  }

  /// PostgreSQL — stylized Slonik elephant silhouette in signature PG blue.
  void _paintPostgres(Canvas canvas, double s) {
    final mainBlue =
        brightness == Brightness.dark
            ? const Color(0xFF5CA4E6)
            : const Color(0xFF336791);
    final lightBlue =
        brightness == Brightness.dark
            ? const Color(0xFF93C5FD)
            : const Color(0xFF5A9BD4);

    final fill = Paint()..color = mainBlue..style = PaintingStyle.fill;
    final stroke =
        Paint()
          ..color = lightBlue
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.075
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    // Large sweeping ear (left) + dome head
    final head =
        Path()
          ..moveTo(s * 0.24, s * 0.62)
          ..cubicTo(s * 0.06, s * 0.56, s * 0.06, s * 0.22, s * 0.28, s * 0.14)
          ..cubicTo(s * 0.44, s * 0.08, s * 0.72, s * 0.10, s * 0.82, s * 0.26)
          ..cubicTo(s * 0.90, s * 0.39, s * 0.84, s * 0.54, s * 0.74, s * 0.60)
          ..cubicTo(s * 0.73, s * 0.74, s * 0.80, s * 0.86, s * 0.66, s * 0.90)
          ..cubicTo(s * 0.54, s * 0.92, s * 0.50, s * 0.80, s * 0.56, s * 0.70)
          ..cubicTo(s * 0.44, s * 0.72, s * 0.34, s * 0.68, s * 0.24, s * 0.62)
          ..close();
    canvas.drawPath(head, fill);

    // Inner ear curve highlight
    final earCurve =
        Path()
          ..moveTo(s * 0.32, s * 0.25)
          ..quadraticBezierTo(s * 0.18, s * 0.36, s * 0.28, s * 0.52);
    canvas.drawPath(earCurve, stroke);

    // Tusk accent
    final tusk =
        Path()
          ..moveTo(s * 0.58, s * 0.60)
          ..quadraticBezierTo(s * 0.44, s * 0.64, s * 0.42, s * 0.78);
    canvas.drawPath(
      tusk,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.075
        ..strokeCap = StrokeCap.round,
    );

    // Eye dot
    canvas.drawCircle(
      Offset(s * 0.64, s * 0.36),
      s * 0.055,
      Paint()..color = Colors.white,
    );
  }

  /// MySQL — stylized leaping dolphin in MySQL teal with signature orange fin.
  void _paintMySql(Canvas canvas, double s) {
    final teal =
        brightness == Brightness.dark
            ? const Color(0xFF38BDF8)
            : const Color(0xFF00758F);
    const orange = Color(0xFFF29111);

    final body =
        Path()
          ..moveTo(s * 0.12, s * 0.72)
          ..cubicTo(s * 0.16, s * 0.36, s * 0.42, s * 0.14, s * 0.74, s * 0.22)
          ..cubicTo(s * 0.84, s * 0.25, s * 0.90, s * 0.34, s * 0.92, s * 0.44)
          ..quadraticBezierTo(s * 0.82, s * 0.42, s * 0.74, s * 0.48)
          ..cubicTo(s * 0.60, s * 0.36, s * 0.38, s * 0.44, s * 0.32, s * 0.68)
          ..quadraticBezierTo(s * 0.24, s * 0.80, s * 0.10, s * 0.82)
          ..quadraticBezierTo(s * 0.14, s * 0.76, s * 0.12, s * 0.72)
          ..close();
    canvas.drawPath(body, Paint()..color = teal);

    // Signature orange dorsal fin & wave underline
    final fin =
        Path()
          ..moveTo(s * 0.46, s * 0.22)
          ..quadraticBezierTo(s * 0.56, s * 0.06, s * 0.64, s * 0.18)
          ..close();
    canvas.drawPath(fin, Paint()..color = orange);

    final wave =
        Path()
          ..moveTo(s * 0.18, s * 0.88)
          ..quadraticBezierTo(s * 0.46, s * 0.78, s * 0.86, s * 0.86);
    canvas.drawPath(
      wave,
      Paint()
        ..color = orange
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.085
        ..strokeCap = StrokeCap.round,
    );

    // Eye
    canvas.drawCircle(
      Offset(s * 0.75, s * 0.32),
      s * 0.045,
      Paint()..color = Colors.white,
    );
  }

  /// MariaDB — stylized sea lion / seal silhouette in deep marine & warm copper.
  void _paintMariaDb(Canvas canvas, double s) {
    final marine =
        brightness == Brightness.dark
            ? const Color(0xFF4FB3D9)
            : const Color(0xFF003545);
    const copper = Color(0xFFC0765A);

    final seal =
        Path()
          ..moveTo(s * 0.10, s * 0.76)
          ..cubicTo(s * 0.22, s * 0.72, s * 0.34, s * 0.66, s * 0.44, s * 0.46)
          ..cubicTo(s * 0.50, s * 0.32, s * 0.56, s * 0.16, s * 0.68, s * 0.16)
          ..cubicTo(s * 0.78, s * 0.16, s * 0.84, s * 0.24, s * 0.90, s * 0.28)
          ..quadraticBezierTo(s * 0.82, s * 0.36, s * 0.74, s * 0.38)
          ..cubicTo(s * 0.70, s * 0.54, s * 0.70, s * 0.72, s * 0.80, s * 0.82)
          ..quadraticBezierTo(s * 0.56, s * 0.84, s * 0.34, s * 0.84)
          ..quadraticBezierTo(s * 0.18, s * 0.84, s * 0.10, s * 0.76)
          ..close();
    canvas.drawPath(seal, Paint()..color = marine);

    // Copper whiskered snout / flipper accent
    final flipper =
        Path()
          ..moveTo(s * 0.48, s * 0.64)
          ..quadraticBezierTo(s * 0.62, s * 0.76, s * 0.84, s * 0.82);
    canvas.drawPath(
      flipper,
      Paint()
        ..color = copper
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.095
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(
      Offset(s * 0.72, s * 0.25),
      s * 0.045,
      Paint()..color = Colors.white,
    );
  }

  /// SQLite — signature blue feather sweeping over a lightweight rounded badge.
  void _paintSqlite(Canvas canvas, double s) {
    final deepBlue =
        brightness == Brightness.dark
            ? const Color(0xFF38BDF8)
            : const Color(0xFF0F80CC);
    const skyCyan = Color(0xFF7DD3FC);

    // Rounded document/DB tile backdrop
    final cardRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.10, s * 0.14, s * 0.64, s * 0.74),
      Radius.circular(s * 0.14),
    );
    canvas.drawRRect(cardRect, Paint()..color = deepBlue);

    // Subtle database disc bands inside tile
    final bandPaint =
        Paint()
          ..color = Colors.white.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.06
          ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(s * 0.22, s * 0.36), Offset(s * 0.54, s * 0.36), bandPaint);
    canvas.drawLine(Offset(s * 0.22, s * 0.54), Offset(s * 0.48, s * 0.54), bandPaint);

    // Sweeping SQLite feather plume on right
    final feather =
        Path()
          ..moveTo(s * 0.44, s * 0.86)
          ..cubicTo(s * 0.48, s * 0.52, s * 0.64, s * 0.20, s * 0.92, s * 0.10)
          ..cubicTo(s * 0.88, s * 0.36, s * 0.74, s * 0.62, s * 0.52, s * 0.78)
          ..close();
    canvas.drawPath(feather, Paint()..color = skyCyan);

    // Feather quill spine
    final spine =
        Path()
          ..moveTo(s * 0.40, s * 0.90)
          ..quadraticBezierTo(s * 0.60, s * 0.46, s * 0.88, s * 0.14);
    canvas.drawPath(
      spine,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.06
        ..strokeCap = StrokeCap.round,
    );
  }

  /// DuckDB — signature golden yellow circle with crisp duck head & beak silhouette.
  void _paintDuckDb(Canvas canvas, double s) {
    const duckYellow = Color(0xFFFACC15);
    const beakOrange = Color(0xFFEA580C);
    final circleBg =
        brightness == Brightness.dark
            ? const Color(0xFF1F2937)
            : const Color(0xFF18181B);

    canvas.drawCircle(Offset(s * 0.50, s * 0.50), s * 0.44, Paint()..color = circleBg);

    // Stylized duck head circle (left-center)
    canvas.drawCircle(Offset(s * 0.40, s * 0.50), s * 0.24, Paint()..color = duckYellow);

    // Capsule beak pointing right
    final beak = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.56, s * 0.40, s * 0.28, s * 0.19),
      Radius.circular(s * 0.095),
    );
    canvas.drawRRect(beak, Paint()..color = beakOrange);

    // Eye dot
    canvas.drawCircle(Offset(s * 0.45, s * 0.45), s * 0.048, Paint()..color = circleBg);
  }

  /// MongoDB — signature green botanical leaf with lighter half & central stem.
  void _paintMongoDb(Canvas canvas, double s) {
    final leafDark =
        brightness == Brightness.dark
            ? const Color(0xFF22C55E)
            : const Color(0xFF10AA50);
    const leafLight = Color(0xFF4ADE80);

    // Left half of leaf
    final leftHalf =
        Path()
          ..moveTo(s * 0.50, s * 0.08)
          ..cubicTo(s * 0.20, s * 0.30, s * 0.16, s * 0.64, s * 0.50, s * 0.84)
          ..close();
    canvas.drawPath(leftHalf, Paint()..color = leafDark);

    // Right half of leaf (brighter highlight)
    final rightHalf =
        Path()
          ..moveTo(s * 0.50, s * 0.08)
          ..cubicTo(s * 0.80, s * 0.30, s * 0.84, s * 0.64, s * 0.50, s * 0.84)
          ..close();
    canvas.drawPath(rightHalf, Paint()..color = leafLight);

    // Central vein & stem
    canvas.drawLine(
      Offset(s * 0.50, s * 0.24),
      Offset(s * 0.50, s * 0.94),
      Paint()
        ..color = brightness == Brightness.dark ? const Color(0xFFD1FAE5) : const Color(0xFF166534)
        ..strokeWidth = s * 0.07
        ..strokeCap = StrokeCap.round,
    );
  }

  /// Redis — signature crimson isometric stacked layers with crisp white top facets.
  void _paintRedis(Canvas canvas, double s) {
    const redisRed = Color(0xFFDC382D);
    const redisDark = Color(0xFFA8241C);
    const redisLight = Color(0xFFEF5348);

    // Bottom isometric diamond layer
    Path diamond(double cy, double rx, double ry) =>
        Path()
          ..moveTo(s * 0.50, cy - ry)
          ..lineTo(s * 0.50 + rx, cy)
          ..lineTo(s * 0.50, cy + ry)
          ..lineTo(s * 0.50 - rx, cy)
          ..close();

    canvas.drawPath(diamond(s * 0.72, s * 0.40, s * 0.18), Paint()..color = redisDark);
    canvas.drawPath(diamond(s * 0.52, s * 0.40, s * 0.18), Paint()..color = redisRed);
    canvas.drawPath(diamond(s * 0.32, s * 0.40, s * 0.18), Paint()..color = redisLight);

    // Crisp white Redis glyph dots on top face
    final dotPaint = Paint()..color = Colors.white;
    canvas.drawCircle(Offset(s * 0.50, s * 0.27), s * 0.055, dotPaint);
    canvas.drawCircle(Offset(s * 0.36, s * 0.33), s * 0.045, dotPaint);
    canvas.drawCircle(Offset(s * 0.64, s * 0.33), s * 0.045, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _DbEngineGlyphPainter oldDelegate) =>
      oldDelegate.engine != engine || oldDelegate.brightness != brightness;
}
