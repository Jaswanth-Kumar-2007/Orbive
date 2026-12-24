import 'dart:math' as math;
import 'package:flutter/material.dart';

enum OrbMode { idle, listening, working }

/// Animated monochrome "core": wobbling outer rings, a tick ring and a dotted
/// sphere. [level] (0..1) drives the wobble while listening.
class Orb extends StatefulWidget {
  const Orb({
    super.key,
    this.size = 200,
    this.mode = OrbMode.idle,
    this.level = 0,
    this.onTap,
  });
  final double size;
  final OrbMode mode;
  final double level;
  final VoidCallback? onTap;

  @override
  State<Orb> createState() => _OrbState();
}

class _OrbState extends State<Orb> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  )..repeat();
  double _smooth = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    return Semantics(
      button: widget.onTap != null,
      label: widget.mode == OrbMode.listening
          ? 'Listening. Tap to stop'
          : 'Tap to speak',
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: widget.size,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, _) {
                final target = switch (widget.mode) {
                  OrbMode.listening => 0.25 + widget.level * 0.75,
                  OrbMode.working => 0.45,
                  OrbMode.idle => 0.0,
                };
                _smooth += (target - _smooth) * 0.12;
                return CustomPaint(
                  painter: _OrbPainter(
                    t: _c.value,
                    energy: _smooth,
                    speed: widget.mode == OrbMode.working ? 3 : 1,
                    ink: ink,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  _OrbPainter({
    required this.t,
    required this.energy,
    required this.speed,
    required this.ink,
  });
  final double t;
  final double energy;
  final double speed;
  final Color ink;

  static const _tau = math.pi * 2;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final ph = t * _tau * 24 * speed / 4; // phase

    // Soft glow.
    canvas.drawCircle(
      c,
      r * 0.95,
      Paint()
        ..shader = RadialGradient(
          colors: [
            ink.withValues(alpha: 0.10 + energy * 0.14),
            ink.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    // Wobbling outer rings.
    for (var i = 0; i < 4; i++) {
      final path = Path();
      final base = r * (0.90 - i * 0.012);
      final amp = r * (0.010 + energy * 0.045) * (1 + i * 0.35);
      const n = 96;
      for (var k = 0; k <= n; k++) {
        final a = k / n * _tau;
        final w =
            math.sin(a * 3 + ph * (0.6 + i * 0.15) + i) * amp +
            math.sin(a * 5 - ph * 0.8 + i * 2) * amp * 0.6 +
            math.sin(a * 8 + ph * 1.3) * amp * 0.3;
        final p = c + Offset(math.cos(a), math.sin(a)) * (base + w);
        k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = i == 0 ? 1.6 : 0.8
          ..color = ink.withValues(alpha: (0.55 - i * 0.11) + energy * 0.2),
      );
    }

    // Thick dim ring with rotating tick marks.
    final ringR = r * 0.72;
    canvas.drawCircle(
      c,
      ringR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.085
        ..color = ink.withValues(alpha: 0.10),
    );
    final tick = Paint()
      ..strokeWidth = 1.2
      ..color = ink.withValues(alpha: 0.45);
    for (var k = 0; k < 72; k++) {
      final a = k / 72 * _tau - ph * 0.15;
      final long = k % 6 == 0;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(
        c + d * (ringR - r * (long ? 0.05 : 0.025)),
        c + d * (ringR + r * (long ? 0.05 : 0.025)),
        tick,
      );
    }
    // Broken arc segments counter-rotating.
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = ink.withValues(alpha: 0.75);
    for (var k = 0; k < 3; k++) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * 0.62),
        ph * 0.35 + k * _tau / 3,
        0.9,
        false,
        arc,
      );
    }
    canvas.drawCircle(
      c,
      r * 0.55,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withValues(alpha: 0.5),
    );

    // Dotted globe core (latitude/longitude grid, rotating).
    final coreR = r * 0.50;
    final spin = ph * 0.12;
    final dot = Paint();
    const latStep = 0.21; // radians
    for (
      var lat = -math.pi / 2 + latStep / 2;
      lat < math.pi / 2;
      lat += latStep
    ) {
      final ring = math.cos(lat);
      final n = math.max(1, (ring * _tau / latStep).round());
      for (var k = 0; k < n; k++) {
        final lon = k / n * _tau + spin;
        final x = ring * math.sin(lon);
        final z = ring * math.cos(lon);
        final y = math.sin(lat);
        if (z < -0.15) continue;
        final depth = ((z + 1) / 2).clamp(0.0, 1.0);
        dot.color = ink.withValues(
          alpha: (0.10 + depth * 0.85).clamp(0.0, 1.0),
        );
        canvas.drawCircle(
          c + Offset(x, -y) * coreR,
          (0.6 + depth * 1.7 + energy * 0.8) * (r / 100).clamp(0.35, 1.5),
          dot,
        );
      }
    }
    canvas.drawCircle(
      c,
      coreR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      c,
      coreR * 1.05,
      Paint()
        ..color = ink.withValues(alpha: 0.05 + energy * 0.08)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.08),
    );
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.t != t || old.energy != energy || old.ink != ink;
}
