import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'media.dart';
import 'theme.dart';
import 'ui.dart';

/// Short brand splash: the sunrise bottles video with the logo dropping in.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..forward();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) _finish();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Warm the next screens' posters so the onboarding never flashes empty.
    for (final n in ['ob2-farm', 'ob1-doorstep', 'ob3-breakfast', 'rider']) {
      precacheImage(AssetImage('assets/media/$n.jpg'), context);
    }
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final logo = CurvedAnimation(parent: _c, curve: const Interval(0.1, 0.55, curve: Curves.easeOutBack));
    final text = CurvedAnimation(parent: _c, curve: const Interval(0.35, 0.75, curve: Brand.ease));
    return GestureDetector(
      onTap: _finish,
      child: Scaffold(
        backgroundColor: Brand.ink,
        body: Stack(fit: StackFit.expand, children: [
          const LoopVideo('splash'),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x33283593), Color(0xE6283593)],
                stops: [0.35, 0.6, 1],
              ),
            ),
          ),
          SafeArea(
            child: Column(children: [
              const Spacer(flex: 5),
              AnimatedBuilder(
                animation: logo,
                builder: (_, c) => Opacity(
                  opacity: logo.value.clamp(0, 1),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX((1 - logo.value) * 1.2)
                      ..scaleByDouble(0.7 + 0.3 * logo.value, 0.7 + 0.3 * logo.value, 1, 1),
                    child: c,
                  ),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                  decoration: BoxDecoration(color: Brand.cream, borderRadius: BorderRadius.circular(24), boxShadow: const [
                    BoxShadow(color: Color(0x55000000), blurRadius: 30, offset: Offset(0, 16)),
                  ]),
                  child: const BrandLogo(height: 70),
                ),
              ),
              const SizedBox(height: 18),
              FadeTransition(
                opacity: text,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, .4), end: Offset.zero).animate(text),
                  child: const Text('Fresh milk at your door by 7 AM',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 16)),
                ),
              ),
              const Spacer(),
              const SizedBox(height: 40),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Slide {
  const _Slide(this.video, this.kicker, this.title, this.body, this.chips);
  final String video;
  final String kicker;
  final String title;
  final String body;
  final List<(IconData, String)> chips;
}

const _slides = [
  _Slide('ob2-farm', 'FROM OUR FARM', 'Milked at sunrise,\nbottled in glass', 'Pure milk, chilled and bottled within hours. No preservatives, no plastic pouches.', [
    (Icons.eco_outlined, 'No preservatives'),
    (Icons.water_drop_outlined, 'Glass bottles'),
  ]),
  _Slide('ob1-doorstep', 'EVERY MORNING', 'At your door\nby 7 AM', 'Plan once: daily, alternate days or your own days. Your rider hangs it on the door, so nobody has to wake up.', [
    (Icons.event_repeat, 'Daily · 1 × Cow milk'),
    (Icons.notifications_active_outlined, 'Delivered 6:41 AM'),
  ]),
  _Slide('ob3-breakfast', 'YOU ARE IN CONTROL', 'Skip, pause or\ntop up in one tap', 'Change tomorrow until 8 PM tonight. Pay only for what is delivered, and earn wallet credit for streaks.', [
    (Icons.local_fire_department_outlined, '7-day streak · +₹20'),
    (Icons.beach_access_outlined, 'Vacation 12–18 Dec'),
  ]),
];

/// Three full-screen video slides with a 3D cube turn between them,
/// floating parallax chips, and a button that grows into "Get started".
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pc = PageController();
  double _page = 0;

  @override
  void initState() {
    super.initState();
    _pc.addListener(() => setState(() => _page = _pc.page ?? 0));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final s in _slides) {
      precacheImage(AssetImage('assets/media/${s.video}.jpg'), context);
    }
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  void _next() {
    final i = _page.round();
    if (i >= _slides.length - 1) {
      widget.onDone();
    } else {
      _pc.animateToPage(i + 1, duration: const Duration(milliseconds: 750), curve: Curves.easeInOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _page.round();
    final last = current == _slides.length - 1;
    return Scaffold(
      backgroundColor: Brand.ink,
      body: Stack(children: [
        PageView.builder(
          controller: _pc,
          itemCount: _slides.length,
          itemBuilder: (_, i) {
            final d = (i - _page).clamp(-1.0, 1.0);
            // Cube turn: each page rotates on its outer edge as it leaves.
            return Transform(
              alignment: d > 0 ? Alignment.centerLeft : Alignment.centerRight,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateY(d * math.pi / 5),
              child: _SlideView(slide: _slides[i], offset: d, playing: i == current),
            );
          },
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: Brand.cream.withValues(alpha: .94), borderRadius: BorderRadius.circular(14)),
                child: const BrandLogo(height: 30),
              ),
              const Spacer(),
              AnimatedOpacity(
                opacity: last ? 0 : 1,
                duration: Brand.fast,
                child: TextButton(
                  onPressed: last ? null : widget.onDone,
                  child: const Text('Skip', style: TextStyle(color: Colors.white, fontSize: 15)),
                ),
              ),
            ]),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Row(children: [
                for (var i = 0; i < _slides.length; i++)
                  AnimatedContainer(
                    duration: Brand.medium,
                    curve: Brand.ease,
                    margin: const EdgeInsets.only(right: 7),
                    width: i == current ? 28 : 8,
                    height: 8,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: i == current ? 1 : .4), borderRadius: BorderRadius.circular(8)),
                  ),
                const Spacer(),
                Pressable(
                  onTap: _next,
                  child: AnimatedContainer(
                    duration: Brand.medium,
                    curve: Brand.ease,
                    height: 60,
                    width: last ? 170 : 60,
                    decoration: BoxDecoration(
                      color: last ? Brand.orange : Colors.white,
                      borderRadius: BorderRadius.circular(30),
                      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(0, 10))],
                    ),
                    alignment: Alignment.center,
                    child: AnimatedSwitcher(
                      duration: Brand.fast,
                      child: last
                          ? const Text('Get started', key: ValueKey('go'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16))
                          : const Icon(Icons.arrow_forward_rounded, key: ValueKey('next'), color: Brand.ink, size: 26),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _SlideView extends StatelessWidget {
  const _SlideView({required this.slide, required this.offset, required this.playing});
  final _Slide slide;
  final double offset;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final fade = (1 - offset.abs() * 1.6).clamp(0.0, 1.0);
    return Stack(fit: StackFit.expand, children: [
      // Background moves slower than the page: depth.
      Transform.translate(offset: Offset(offset * -80, 0), child: Transform.scale(scale: 1.12, child: LoopVideo(slide.video, playing: playing))),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x59283593), Color(0x00283593), Color(0x26283593), Color(0xF2283593)],
            stops: [0, 0.22, 0.5, 0.86],
          ),
        ),
      ),
      // Floating glass chips at two depths.
      for (var k = 0; k < slide.chips.length; k++)
        Positioned(
          left: k.isEven ? 22 + offset * 160 : null,
          right: k.isOdd ? 22 - offset * 220 : null,
          top: MediaQuery.sizeOf(context).height * (k.isEven ? .2 : .32),
          child: Opacity(opacity: fade, child: _FloatChip(icon: slide.chips[k].$1, label: slide.chips[k].$2, phase: k * 1.7, tilt: k.isEven ? -1 : 1)),
        ),
      Positioned(
        left: 24,
        right: 24,
        bottom: 110,
        child: Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(offset * 120, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(slide.kicker, style: const TextStyle(color: Color(0xFFFFC98F), fontWeight: FontWeight.w800, fontSize: 12.5, letterSpacing: 1.6)),
              const SizedBox(height: 10),
              Text(slide.title, style: Brand.display(34, color: Colors.white)),
              const SizedBox(height: 12),
              Text(slide.body, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 15, height: 1.5, fontWeight: FontWeight.w500)),
            ]),
          ),
        ),
      ),
    ]);
  }
}

/// A frosted card that bobs and tilts in 3D.
class _FloatChip extends StatefulWidget {
  const _FloatChip({required this.icon, required this.label, required this.phase, required this.tilt});
  final IconData icon;
  final String label;
  final double phase;
  final double tilt;
  @override
  State<_FloatChip> createState() => _FloatChipState();
}

class _FloatChipState extends State<_FloatChip> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = _c.value * 2 * math.pi + widget.phase;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.002)
              ..translateByDouble(0, math.sin(t) * 8, 0, 1)
              ..rotateY(widget.tilt * (0.35 + math.sin(t) * 0.08))
              ..rotateX(0.12),
            child: child,
          );
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .92),
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 24, offset: Offset(0, 12))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(widget.icon, size: 18, color: Brand.blue),
            const SizedBox(width: 8),
            Text(widget.label, style: const TextStyle(color: Brand.ink, fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
        ),
      );
}
