import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'theme.dart';

void toast(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Row(children: [
        Icon(error ? Icons.error_outline : Icons.check_circle_outline, color: Colors.white, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(msg)),
      ]),
      backgroundColor: error ? Brand.red : Brand.ink,
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: error ? 5 : 3),
    ));
}

/// Runs an API call and shows its error as a snackbar. Returns null on error.
Future<T?> guard<T>(BuildContext context, Future<T> Function() fn) async {
  try {
    return await fn();
  } on ApiException catch (e) {
    if (context.mounted) toast(context, e.message, error: true);
    return null;
  }
}

/// Loads data with a skeleton, a friendly error + retry, and pull to refresh.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<Loader<T>> createState() => LoaderState<T>();
}

class LoaderState<T> extends State<Loader<T>> {
  T? _data;
  String? _error;
  bool _network = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final d = await widget.load();
      if (mounted) setState(() => _data = d);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _network = e.isNetwork;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (_loading) {
      child = const SkeletonList(key: ValueKey('loading'));
    } else if (_data == null) {
      child = EmptyState(
        key: const ValueKey('error'),
        art: _network ? EmptyArt.offline : EmptyArt.cow,
        title: _network ? "You're offline" : 'Something went wrong',
        message: _network
            ? 'Check your internet connection and try again. Nothing you did was lost.'
            : (_error ?? 'Please try again in a moment.'),
        action: 'Try again',
        onAction: reload,
      );
    } else {
      child = RefreshIndicator(
        key: const ValueKey('data'),
        color: Brand.ink,
        onRefresh: reload,
        child: widget.builder(context, _data as T, reload),
      );
    }
    return AnimatedSwitcher(duration: Brand.medium, switchInCurve: Brand.ease, child: child);
  }
}

class Section extends StatelessWidget {
  const Section(this.title, {super.key, this.trailing, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 16, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19, color: Brand.ink)),
              if (subtitle != null) Text(subtitle!, style: const TextStyle(color: Brand.muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

/// A soft banner for notices like the cutoff message, low balance or a tip.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.color = Colors.amber, this.icon = Icons.info_outline, this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6)});
  final EdgeInsets margin;
  final String text;
  final MaterialColor color;
  final IconData icon;

  (Color, Color) get _tones {
    if (color == Colors.red) return (Brand.redBg, Brand.red);
    if (color == Colors.green) return (Brand.greenBg, Brand.green);
    if (color == Colors.blue || color == Colors.lightBlue) return (Brand.sky, const Color(0xFF24408A));
    return (Brand.amberBg, const Color(0xFF7A4F12));
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _tones;
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: fg, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13, height: 1.4))),
      ]),
    );
  }
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'Confirm'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body, style: const TextStyle(color: Brand.ink2, height: 1.45)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

/// The Worli Dairy ribbon logo.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.height = 44});
  final double height;
  @override
  Widget build(BuildContext context) => Image.asset('assets/worli-logo.png', height: height, filterQuality: FilterQuality.medium);
}

/// Slides and fades a child in, staggered by [index]. Used for list entrances.
class FadeIn extends StatelessWidget {
  const FadeIn({super.key, required this.child, this.index = 0, this.dy = 18});
  final Widget child;
  final int index;
  final double dy;
  @override
  Widget build(BuildContext context) {
    final delay = math.min(index, 10) * 60;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 520 + delay),
      curve: Interval(delay / (520 + delay), 1, curve: Brand.ease),
      builder: (_, v, c) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, (1 - v) * dy), child: c)),
      child: child,
    );
  }
}

/// Shrinks slightly while pressed, for tactile cards and buttons.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;
  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(scale: _down ? 0.97 : 1, duration: const Duration(milliseconds: 120), child: widget.child),
      );
}

/// A rounded paper card with the brand border.
class PaperCard extends StatelessWidget {
  const PaperCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6), this.onTap, this.color});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final VoidCallback? onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final card = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Brand.paper,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Brand.line),
      ),
      child: child,
    );
    return onTap == null ? card : Pressable(onTap: onTap, child: card);
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, required this.fg, required this.bg, this.icon});
  final String label;
  final Color fg;
  final Color bg;
  final IconData? icon;

  factory StatusPill.forStatus(String status) => switch (status) {
        'delivered' => const StatusPill('Delivered', fg: Brand.green, bg: Brand.greenBg, icon: Icons.check_circle),
        'not_delivered' => const StatusPill('Missed', fg: Brand.red, bg: Brand.redBg, icon: Icons.cancel),
        'skipped' => const StatusPill('Skipped', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.event_busy),
        'pending' => const StatusPill('On the way', fg: Brand.blue, bg: Brand.sky, icon: Icons.two_wheeler),
        'scheduled' || 'planned' => const StatusPill('Scheduled', fg: Brand.blue, bg: Brand.sky, icon: Icons.schedule),
        _ => StatusPill(status, fg: Brand.ink2, bg: Brand.cream2),
      };

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 11)),
        ]),
      );
}

enum EmptyArt { cow, wallet, calendar, bell, search, offline, bottle }

/// Friendly empty or error state: small illustration, title, one line of help, one action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message, this.art = EmptyArt.cow, this.action, this.onAction, this.compact = false});
  final String title;
  final String message;
  final EmptyArt art;
  final String? action;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: 28, vertical: compact ? 18 : 36),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.85, end: 1),
          duration: const Duration(milliseconds: 700),
          curve: Curves.elasticOut,
          builder: (_, s, c) => Transform.scale(scale: s, child: c),
          child: SizedBox(width: compact ? 110 : 150, height: compact ? 80 : 110, child: CustomPaint(painter: _EmptyPainter(art))),
        ),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: Brand.display(compact ? 18 : 21)),
        const SizedBox(height: 6),
        Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Brand.muted, fontSize: 13.5, height: 1.45, fontWeight: FontWeight.w500)),
        if (action != null) ...[
          const SizedBox(height: 16),
          FilledButton(onPressed: onAction, child: Text(action!)),
        ],
      ]),
    );
    return compact ? FadeIn(child: body) : Center(child: SingleChildScrollView(child: FadeIn(child: body)));
  }
}

class _EmptyPainter extends CustomPainter {
  _EmptyPainter(this.art);
  final EmptyArt art;
  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final stroke = Paint()
      ..color = Brand.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final white = Paint()..color = Colors.white;
    final ink = Paint()..color = Brand.ink;
    c.drawOval(Rect.fromCenter(center: Offset(w / 2, h * .93), width: w * .8, height: h * .1), Paint()..color = const Color(0xFFEEEEEE));
    switch (art) {
      case EmptyArt.wallet:
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(w * .18, h * .3, w * .64, h * .55), const Radius.circular(14));
        c.drawRRect(r, white);
        c.drawRRect(r, stroke);
        c.drawLine(Offset(w * .18, h * .47), Offset(w * .82, h * .47), stroke);
        c.drawCircle(Offset(w * .7, h * .66), 6, Paint()..color = Brand.orange);
        c.drawCircle(Offset(w * .4, h * .16), 13, Paint()..color = const Color(0xFFFFD88A));
        c.drawCircle(Offset(w * .4, h * .16), 13, Paint()..color = Brand.orange..style = PaintingStyle.stroke..strokeWidth = 3);
      case EmptyArt.calendar || EmptyArt.search:
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(w * .2, h * .2, w * .6, h * .65), const Radius.circular(14));
        c.drawRRect(r, white);
        c.drawRRect(r, stroke);
        c.drawLine(Offset(w * .2, h * .38), Offset(w * .8, h * .38), stroke);
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 2; j++) {
            c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * (.27 + i * .17), h * (.48 + j * .17), w * .1, h * .1), const Radius.circular(3)), Paint()..color = (i + j).isEven ? Brand.pink : Brand.sky);
          }
        }
        if (art == EmptyArt.search) {
          c.drawCircle(Offset(w * .74, h * .66), 14, white);
          c.drawCircle(Offset(w * .74, h * .66), 14, stroke);
          c.drawLine(Offset(w * .83, h * .76), Offset(w * .9, h * .84), stroke);
        }
      case EmptyArt.bell:
        final p = Path()
          ..moveTo(w * .3, h * .7)
          ..quadraticBezierTo(w * .34, h * .62, w * .34, h * .45)
          ..quadraticBezierTo(w * .36, h * .2, w * .5, h * .2)
          ..quadraticBezierTo(w * .64, h * .2, w * .66, h * .45)
          ..quadraticBezierTo(w * .66, h * .62, w * .7, h * .7)
          ..close();
        c.drawPath(p, white);
        c.drawPath(p, stroke);
        c.drawCircle(Offset(w * .5, h * .78), 6, ink);
        c.drawCircle(Offset(w * .68, h * .24), 7, Paint()..color = Brand.orange);
      case EmptyArt.offline:
        for (var i = 0; i < 3; i++) {
          c.drawArc(Rect.fromCenter(center: Offset(w / 2, h * .75), width: w * (.25 + i * .2), height: w * (.25 + i * .2)), math.pi * 1.25, math.pi / 2, false, stroke..color = i == 0 ? Brand.ink : Brand.muted);
        }
        stroke.color = Brand.red;
        c.drawLine(Offset(w * .3, h * .2), Offset(w * .7, h * .8), stroke);
      case EmptyArt.bottle:
        final b = Path()
          ..moveTo(w * .42, h * .1)
          ..lineTo(w * .58, h * .1)
          ..lineTo(w * .58, h * .25)
          ..lineTo(w * .66, h * .38)
          ..lineTo(w * .66, h * .85)
          ..lineTo(w * .34, h * .85)
          ..lineTo(w * .34, h * .38)
          ..lineTo(w * .42, h * .25)
          ..close();
        c.drawPath(b, white);
        c.drawRect(Rect.fromLTWH(w * .34, h * .55, w * .32, h * .3), Paint()..color = Brand.blue);
        c.drawPath(b, stroke);
        c.drawRect(Rect.fromLTWH(w * .41, h * .04, w * .18, h * .07), ink);
      case EmptyArt.cow:
        final body = RRect.fromRectAndRadius(Rect.fromLTWH(w * .14, h * .35, w * .58, h * .45), const Radius.circular(22));
        c.drawRRect(body, white);
        c.drawRRect(body, stroke);
        c.drawOval(Rect.fromLTWH(w * .24, h * .45, w * .14, h * .14), ink);
        c.drawOval(Rect.fromLTWH(w * .48, h * .58, w * .1, h * .12), ink);
        c.drawCircle(Offset(w * .78, h * .38), h * .17, Paint()..color = Brand.pink);
        c.drawCircle(Offset(w * .78, h * .38), h * .17, stroke);
        c.drawLine(Offset(w * .73, h * .36), Offset(w * .75, h * .36), stroke);
        c.drawLine(Offset(w * .81, h * .36), Offset(w * .83, h * .36), stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _EmptyPainter old) => old.art != art;
}

/// Shimmering placeholder rows shown while a screen loads.
class SkeletonList extends StatefulWidget {
  const SkeletonList({super.key, this.rows = 5});
  final int rows;
  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final shader = LinearGradient(
          colors: const [Brand.cream2, Color(0xFFFAFAFA), Brand.cream2],
          stops: const [0.1, 0.5, 0.9],
          begin: Alignment(-1 + 3 * _c.value - 1, 0),
          end: Alignment(1 + 3 * _c.value - 1, 0),
        );
        Widget bar(double w, double h, {double r = 12}) => Container(
              width: w,
              height: h,
              decoration: BoxDecoration(gradient: shader, borderRadius: BorderRadius.circular(r)),
            );
        return ListView(physics: const NeverScrollableScrollPhysics(), padding: const EdgeInsets.all(16), children: [
          bar(160, 26),
          const SizedBox(height: 16),
          bar(double.infinity, 150, r: 24),
          const SizedBox(height: 14),
          for (var i = 0; i < widget.rows; i++) ...[
            Row(children: [
              bar(46, 46, r: 14),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [bar(double.infinity, 14), const SizedBox(height: 8), bar(120, 12)])),
            ]),
            const SizedBox(height: 16),
          ],
        ]);
      },
    );
  }
}

/// A one-time coach mark: shows [tip] in a dark bubble the first time, then never again.
Future<void> showTipOnce(BuildContext context, String key, String title, String tip) async {
  final seen = await Api.instance.flag(key);
  if (seen || !context.mounted) return;
  await Api.instance.setFlag(key);
  if (!context.mounted) return;
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tip',
    barrierColor: const Color(0x8C11162E),
    transitionDuration: Brand.medium,
    pageBuilder: (c, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 110),
          child: Material(
            color: Brand.ink,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.lightbulb_outline, color: Color(0xFFFFD88A)),
                  const SizedBox(width: 8),
                  Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
                ]),
                const SizedBox(height: 8),
                Text(tip, style: const TextStyle(color: Color(0xFFD5DAF2), height: 1.45, fontWeight: FontWeight.w500)),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: () => Navigator.pop(c), child: const Text('Got it', style: TextStyle(color: Color(0xFFA9C3FF)))),
                ),
              ]),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, a, _, child) {
      final v = CurvedAnimation(parent: a, curve: Brand.ease);
      return FadeTransition(opacity: v, child: SlideTransition(position: Tween(begin: const Offset(0, .15), end: Offset.zero).animate(v), child: child));
    },
  );
}

/// Adds the bottom system inset (gesture bar, 3-button bar, and the floating
/// tab bar on consumer tabs) to a scroll view's padding, so the last item can
/// always scroll clear of it.
EdgeInsets safePad(BuildContext context, [EdgeInsets base = EdgeInsets.zero]) =>
    base.copyWith(bottom: base.bottom + MediaQuery.paddingOf(context).bottom);
