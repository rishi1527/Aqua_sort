import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../config/release_config.dart';
import '../models/leaderboard_entry.dart';
import '../services/haptic_service.dart';
import '../services/sound_service.dart';
import '../widgets/adaptive_banner_ad.dart';

/// Aqua Sort Leaderboard Coming Soon Screen.
///
/// Preserves the public [LeaderboardScreen] signature (`mockProvider`,
/// `showBackButton`, and `enableAnimations`) for seamless future backend
/// integration while presenting a polished glassmorphism Coming Soon view.
class LeaderboardScreen extends StatefulWidget {
  final ILeaderboardProvider? mockProvider;
  final bool showBackButton;
  static bool enableAnimations = true;

  const LeaderboardScreen({
    super.key,
    this.mockProvider,
    this.showBackButton = true,
  });

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen>
    with TickerProviderStateMixin {
  static const Color _bgAbyss = Color(0xFF040B1A);
  static const Color _bgMidNavy = Color(0xFF091834);
  static const Color _bgTopGlow = Color(0xFF102A5C);
  static const Color _cardTop = Color(0xFF122852);
  static const Color _cardBottom = Color(0xFF0A1734);
  static const Color _cyanAccent = Color(0xFF38BDF8);
  static const Color _royalBlue = Color(0xFF2563EB);
  static const Color _softIce = Color(0xFFE0F2FE);

  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;
  late final AnimationController _entranceController;
  late final Animation<double> _entranceAnimation;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _pulseAnimation = Tween<double>(begin: 0.72, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOutSine),
    );

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
    _entranceAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOutCubic,
    );

    if (LeaderboardScreen.enableAnimations) {
      _pulseController.repeat(reverse: true);
      _entranceController.forward();
    } else {
      _entranceController.value = 1.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  bool get _shouldAnimate {
    if (!LeaderboardScreen.enableAnimations) return false;
    return !MediaQuery.disableAnimationsOf(context);
  }

  @override
  Widget build(BuildContext context) {
    final bool animate = _shouldAnimate;

    return Scaffold(
      backgroundColor: _bgAbyss,
      body: Stack(
        children: [
          // 1. Deep Navy -> Abyssal Blue Radial Backdrop
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.35),
                  radius: 1.35,
                  colors: [_bgTopGlow, _bgMidNavy, _bgAbyss],
                ),
              ),
            ),
          ),

          // 2. Subtle Bioluminescent Sapphire Depth Glows
          Positioned.fill(
            child: IgnorePointer(
              child: animate
                  ? AnimatedBuilder(
                      animation: _pulseAnimation,
                      builder: (context, _) => CustomPaint(
                        painter: _AmbientOceanPainter(
                          pulse: _pulseAnimation.value,
                        ),
                      ),
                    )
                  : CustomPaint(painter: _AmbientOceanPainter(pulse: 0.85)),
            ),
          ),

          // 3. Main SafeArea Layout
          SafeArea(
            child: Column(
              children: [
                if (widget.showBackButton)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _GlassHeaderIconButton(
                        icon: Icons.arrow_back_rounded,
                        iconColor: Colors.white,
                        onTap: () {
                          SoundService.instance.playButtonTap();
                          HapticService.instance.buttonTap();
                          Navigator.of(context).pop();
                        },
                      ),
                    ),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return SingleChildScrollView(
                        physics: const BouncingScrollPhysics(),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                                vertical: 16,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 420,
                                ),
                                child: _buildComingSoonCard(animate: animate),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (ReleaseConfig.enableAds && widget.showBackButton)
                  const AdaptiveBannerAd(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComingSoonCard({required bool animate}) {
    final Widget card = ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          key: const ValueKey('leaderboard_coming_soon_card'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(26, 32, 26, 30),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                _cardTop.withValues(alpha: 0.74),
                _cardBottom.withValues(alpha: 0.88),
              ],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: _cyanAccent.withValues(alpha: 0.34),
              width: 1.3,
            ),
            boxShadow: [
              BoxShadow(
                color: _royalBlue.withValues(alpha: 0.28),
                blurRadius: 34,
                offset: const Offset(0, 14),
              ),
              BoxShadow(
                color: _cyanAccent.withValues(alpha: 0.14),
                blurRadius: 22,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTrophyHero(animate: animate),
              const SizedBox(height: 22),
              Container(
                width: 48,
                height: 3.5,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: const LinearGradient(
                    colors: [_cyanAccent, _royalBlue],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: _cyanAccent.withValues(alpha: 0.55),
                      blurRadius: 10,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Coming Soon',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: Colors.white,
                  shadows: [
                    Shadow(color: Color(0x9938BDF8), blurRadius: 16),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Aqua Sort Leaderboard is on its way!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: Color(0xFF7DD3FC),
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 310),
                child: Text(
                  'Compete with players around the world and climb the rankings in a future update.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Manrope',
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: _softIce.withValues(alpha: 0.84),
                    height: 1.55,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!animate) return card;

    return FadeTransition(
      opacity: _entranceAnimation,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(_entranceAnimation),
        child: card,
      ),
    );
  }

  Widget _buildTrophyHero({required bool animate}) {
    Widget buildVisual(double pulse) {
      return SizedBox(
        key: const ValueKey('coming_soon_trophy'),
        width: 132,
        height: 132,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Soft outer bioluminescent aura
            Container(
              width: 126,
              height: 126,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFFDE047).withValues(alpha: 0.22 * pulse),
                    _cyanAccent.withValues(alpha: 0.14 * pulse),
                    Colors.transparent,
                  ],
                ),
              ),
            ),

            // Outer sapphire glass medallion ring
            Container(
              width: 108,
              height: 108,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    const Color(0xFF1A3A75).withValues(alpha: 0.88),
                    const Color(0xFF0A1938).withValues(alpha: 0.94),
                  ],
                ),
                border: Border.all(
                  color: _cyanAccent.withValues(alpha: 0.42),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: _cyanAccent.withValues(alpha: 0.22 * pulse),
                    blurRadius: 24,
                  ),
                  BoxShadow(
                    color: const Color(
                      0xFFF59E0B,
                    ).withValues(alpha: 0.18 * pulse),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: CustomPaint(
                painter: _TrophyIllustrationPainter(glowPulse: pulse),
              ),
            ),
          ],
        ),
      );
    }

    if (!animate) {
      return buildVisual(0.88);
    }

    return AnimatedBuilder(
      animation: _pulseAnimation,
      builder: (context, _) => buildVisual(_pulseAnimation.value),
    );
  }
}

class _TrophyIllustrationPainter extends CustomPainter {
  final double glowPulse;

  _TrophyIllustrationPainter({required this.glowPulse});

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final Offset center = Offset(w * 0.5, h * 0.5);

    // 1. Subtle sparkling accent dots around the trophy
    final sparklePaint = Paint()
      ..color = const Color(0xFFFEF08A).withValues(alpha: 0.72 * glowPulse);
    canvas.drawCircle(Offset(w * 0.24, h * 0.27), 2.1, sparklePaint);
    canvas.drawCircle(Offset(w * 0.78, h * 0.25), 2.5, sparklePaint);
    sparklePaint.color = const Color(0xFF38BDF8).withValues(alpha: 0.75);
    canvas.drawCircle(Offset(w * 0.80, h * 0.58), 1.8, sparklePaint);

    // 2. Sculpted left & right trophy handles
    final handlePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.052
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFEF08A), Color(0xFFF59E0B), Color(0xFFB45309)],
      ).createShader(Rect.fromLTWH(w * 0.16, h * 0.26, w * 0.68, h * 0.34));

    final leftHandle = Path()
      ..moveTo(center.dx - w * 0.15, h * 0.31)
      ..cubicTo(
        center.dx - w * 0.29,
        h * 0.30,
        center.dx - w * 0.29,
        h * 0.49,
        center.dx - w * 0.11,
        h * 0.50,
      );
    canvas.drawPath(leftHandle, handlePaint);

    final rightHandle = Path()
      ..moveTo(center.dx + w * 0.15, h * 0.31)
      ..cubicTo(
        center.dx + w * 0.29,
        h * 0.30,
        center.dx + w * 0.29,
        h * 0.49,
        center.dx + w * 0.11,
        h * 0.50,
      );
    canvas.drawPath(rightHandle, handlePaint);

    // 3. Trophy chalice body
    final cupRect = Rect.fromLTWH(w * 0.32, h * 0.26, w * 0.36, h * 0.34);
    final cupPath = Path()
      ..moveTo(center.dx - w * 0.17, h * 0.27)
      ..lineTo(center.dx + w * 0.17, h * 0.27)
      ..cubicTo(
        center.dx + w * 0.17,
        h * 0.46,
        center.dx + w * 0.10,
        h * 0.57,
        center.dx,
        h * 0.59,
      )
      ..cubicTo(
        center.dx - w * 0.10,
        h * 0.57,
        center.dx - w * 0.17,
        h * 0.46,
        center.dx - w * 0.17,
        h * 0.27,
      )
      ..close();

    final goldGradientPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFFFEF9C3),
          Color(0xFFFDE047),
          Color(0xFFF59E0B),
          Color(0xFFB45309),
        ],
        stops: [0.0, 0.32, 0.72, 1.0],
      ).createShader(cupRect);
    canvas.drawPath(cupPath, goldGradientPaint);

    // Metallic rim highlight along top of chalice
    final rimRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, h * 0.265),
        width: w * 0.38,
        height: h * 0.055,
      ),
      Radius.circular(h * 0.03),
    );
    canvas.drawRRect(
      rimRect,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFEF08A), Color(0xFFFDE047), Color(0xFFD97706)],
        ).createShader(rimRect.outerRect),
    );

    // Specular shine ribbon on left curve of cup
    final highlightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.028
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.48);
    final highlightPath = Path()
      ..moveTo(center.dx - w * 0.11, h * 0.33)
      ..quadraticBezierTo(
        center.dx - w * 0.11,
        h * 0.44,
        center.dx - w * 0.06,
        h * 0.51,
      );
    canvas.drawPath(highlightPath, highlightPaint);

    // 4. Center star emblem inside chalice
    final starPath = _buildStarPath(
      center: Offset(center.dx, h * 0.415),
      outerRadius: w * 0.078,
      innerRadius: w * 0.036,
    );
    canvas.drawPath(
      starPath,
      Paint()..color = const Color(0xFF78350F).withValues(alpha: 0.35),
    );
    canvas.drawPath(
      starPath.shift(const Offset(0, -0.8)),
      Paint()..color = const Color(0xFFFEF9C3),
    );

    // 5. Trophy stem & two-tier pedestal
    final stemPath = Path()
      ..moveTo(center.dx - w * 0.042, h * 0.575)
      ..lineTo(center.dx + w * 0.042, h * 0.575)
      ..lineTo(center.dx + w * 0.056, h * 0.675)
      ..lineTo(center.dx - w * 0.056, h * 0.675)
      ..close();
    canvas.drawPath(
      stemPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF59E0B), Color(0xFFB45309)],
        ).createShader(Rect.fromLTWH(w * 0.44, h * 0.57, w * 0.12, h * 0.11)),
    );

    final upperBase = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, h * 0.69),
        width: w * 0.25,
        height: h * 0.055,
      ),
      Radius.circular(h * 0.025),
    );
    canvas.drawRRect(
      upperBase,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFDE047), Color(0xFFD97706)],
        ).createShader(upperBase.outerRect),
    );

    final lowerPlinth = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, h * 0.75),
        width: w * 0.35,
        height: h * 0.075,
      ),
      Radius.circular(h * 0.03),
    );
    canvas.drawRRect(
      lowerPlinth,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF38BDF8), Color(0xFF1D4ED8)],
        ).createShader(lowerPlinth.outerRect),
    );
    canvas.drawRRect(
      lowerPlinth,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0xFFE0F2FE).withValues(alpha: 0.65),
    );
  }

  Path _buildStarPath({
    required Offset center,
    required double outerRadius,
    required double innerRadius,
  }) {
    final path = Path();
    const int points = 5;
    final double step = math.pi / points;
    for (int i = 0; i < points * 2; i++) {
      final double r = i.isEven ? outerRadius : innerRadius;
      final double angle = -math.pi / 2 + i * step;
      final double x = center.dx + r * math.cos(angle);
      final double y = center.dy + r * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _TrophyIllustrationPainter oldDelegate) =>
      oldDelegate.glowPulse != glowPulse;
}

class _GlassHeaderIconButton extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final VoidCallback onTap;

  const _GlassHeaderIconButton({
    required this.icon,
    required this.iconColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF152E60).withValues(alpha: 0.78),
                const Color(0xFF0A1938).withValues(alpha: 0.88),
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: const Color(0xFF38BDF8).withValues(alpha: 0.35),
              width: 1.2,
            ),
          ),
          child: Center(child: Icon(icon, color: iconColor, size: 21)),
        ),
      ),
    );
  }
}

class _AmbientOceanPainter extends CustomPainter {
  final double pulse;
  _AmbientOceanPainter({required this.pulse});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF2563EB).withValues(alpha: 0.14 * pulse)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 70);

    canvas.drawCircle(Offset(size.width * 0.18, size.height * 0.18), 110, paint);

    paint.color = const Color(0xFF38BDF8).withValues(alpha: 0.10 * pulse);
    canvas.drawCircle(Offset(size.width * 0.85, size.height * 0.58), 120, paint);
  }

  @override
  bool shouldRepaint(covariant _AmbientOceanPainter oldDelegate) =>
      oldDelegate.pulse != pulse;
}
