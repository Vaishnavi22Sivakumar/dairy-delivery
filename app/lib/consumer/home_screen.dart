import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'actions.dart';
import 'help_sheet.dart';
import 'notifications_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.onGoTo});
  final void Function(int tab) onGoTo;

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async => (await Api.instance.get('/me/home')) as Map,
      builder: (context, h, reload) {
        final wallet = h['wallet'] as Map;
        final tomorrow = h['tomorrow'] as Map;
        final cutoff = h['cutoff'] as Map;
        final badges = (h['badges'] as List).cast<Map>();
        final unread = h['unreadNotifications'] as int;
        final name = '${Api.instance.user?['name'] ?? ''}'.trim();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            showTipOnce(context, 'tip_home', 'Change of plans?',
                'Tap Skip tomorrow before ${clock12(cutoff['time'] as String)} tonight and you are not charged. Your rider is told automatically, and your streak is safe.');
          }
        });
        var i = 0;
        return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 24)), children: [
          FadeIn(
            index: i++,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_greeting(h['serverTime'] as String?), style: const TextStyle(color: Brand.muted, fontWeight: FontWeight.w600)),
                    Text(name.isEmpty ? 'Welcome' : name.split(' ').first, style: Brand.display(28)),
                  ]),
                ),
                _RoundIcon(icon: Icons.help_outline, onTap: () => showHelp(context)),
                const SizedBox(width: 8),
                _RoundIcon(
                  icon: Icons.notifications_none_rounded,
                  badge: unread,
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen()));
                    reload();
                  },
                ),
              ]),
            ),
          ),
          if (wallet['warning'] != null)
            FadeIn(
              index: i++,
              child: GestureDetector(
                onTap: () => onGoTo(3),
                child: Notice('${wallet['warning']} Tap to recharge.', color: Colors.red, icon: Icons.account_balance_wallet_outlined),
              ),
            ),
          if (((wallet['cashDue'] as num?) ?? 0) > 0)
            FadeIn(
              index: i++,
              child: Notice('Cash on delivery: ${rupees(wallet['cashDue'] as num, decimals: true)} due. Pay your rider in cash, or recharge the wallet.',
                  color: Colors.blue, icon: Icons.payments_outlined),
            ),
          FadeIn(index: i++, child: _TomorrowHero(t: tomorrow, cutoff: cutoff, serverTime: h['serverTime'] as String?, onChanged: reload)),
          FadeIn(index: i++, child: _StreakCard(streak: h['streak'] as int, badges: badges)),
          FadeIn(
            index: i++,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(children: [
                _QuickAction(icon: Icons.event_repeat, label: 'My plan', bg: Brand.sky, onTap: () => onGoTo(1)),
                _QuickAction(icon: Icons.receipt_long, label: 'Orders', bg: const Color(0xFFFCE4EC), onTap: () => onGoTo(2)),
                _QuickAction(icon: Icons.add_shopping_cart, label: 'Add extra', bg: Brand.greenBg, onTap: () async {
                  if (await addExtra(context)) reload();
                }),
                _QuickAction(icon: Icons.beach_access, label: 'Vacation', bg: Brand.amberBg, onTap: () async {
                  if (await pauseRange(context, tomorrow['date'] as String)) reload();
                }),
              ]),
            ),
          ),
          FadeIn(
            index: i++,
            child: PaperCard(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              onTap: () => onGoTo(3),
              child: Row(children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(color: Brand.greenBg, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.account_balance_wallet, color: Brand.green),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Wallet ${rupees(wallet['balance'] as num, decimals: true)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    Text(wallet['daysCovered'] == null ? 'Start a plan to see how long it lasts' : 'Covers about ${wallet['daysCovered']} days of deliveries',
                        style: const TextStyle(color: Brand.muted, fontSize: 12.5)),
                  ]),
                ),
                const Icon(Icons.chevron_right, color: Brand.muted),
              ]),
            ),
          ),
          FadeIn(index: i++, child: Notice(cutoff['message'] as String, color: Colors.blue, icon: Icons.schedule)),
        ]);
      },
    );
  }

  static String _greeting(String? serverTime) {
    final now = (serverTime != null ? DateTime.parse(serverTime) : DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
    if (now.hour < 12) return 'Good morning';
    if (now.hour < 17) return 'Good afternoon';
    return 'Good evening';
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, required this.onTap, this.badge = 0});
  final IconData icon;
  final VoidCallback onTap;
  final int badge;
  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(14), border: Border.all(color: Brand.line)),
          child: Badge(
            isLabelVisible: badge > 0,
            backgroundColor: Brand.orange,
            label: Text('$badge'),
            child: Center(child: Icon(icon, color: Brand.ink, size: 22)),
          ),
        ),
      );
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.icon, required this.label, required this.bg, required this.onTap});
  final IconData icon;
  final String label;
  final Color bg;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Expanded(
        child: Pressable(
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
            child: Column(children: [
              Container(width: 40, height: 40, decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)), child: Icon(icon, size: 20, color: Brand.ink)),
              const SizedBox(height: 6),
              Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );
}

/// Tomorrow's order on a navy card with a live countdown to the cutoff.
class _TomorrowHero extends StatelessWidget {
  const _TomorrowHero({required this.t, required this.cutoff, required this.serverTime, required this.onChanged});
  final Map t;
  final Map cutoff;
  final String? serverTime;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final items = (t['items'] as List).cast<Map>();
    final status = t['status'] as String;
    final discount = (t['discount'] ?? 0) as num;
    final locked = cutoff['tomorrowLocked'] == true;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Brand.ink,
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [BoxShadow(color: Color(0x40283593), blurRadius: 30, offset: Offset(0, 14))],
      ),
      child: Stack(children: [
        Positioned(right: -40, top: -40, child: _Spot(size: 170, opacity: .08)),
        Positioned(left: -30, bottom: -50, child: _Spot(size: 120, opacity: .06)),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('TOMORROW · ${prettyDate(t['date'] as String).toUpperCase()}',
                    style: const TextStyle(color: Color(0xB3FFFFFF), fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: .6)),
              ),
              locked ? _pill(Icons.lock_clock, 'Locked') : _Countdown(cutoff: cutoff['time'] as String, serverTime: serverTime),
            ]),
            const SizedBox(height: 14),
            if (status == 'skipped')
              _line(Icons.event_busy, t['reason'] == 'low_balance' ? 'Skipped: wallet balance too low' : 'Skipped. You will not be charged.')
            else if (items.isEmpty)
              _line(Icons.local_drink_outlined, 'No delivery scheduled. Start a plan to get milk tomorrow.')
            else ...[
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    const _MiniBottle(),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('${it['quantity']} × ${it['name']} ${it['unit']}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15.5)),
                    ),
                    if (it['source'] == 'addon') _pill(null, 'extra'),
                  ]),
                ),
              const SizedBox(height: 10),
              Row(children: [
                if (discount > 0)
                  Expanded(
                    child: Text('Offer saves ${rupees(discount)}', style: const TextStyle(color: Color(0xFF7FE0A8), fontWeight: FontWeight.w700, fontSize: 13)),
                  )
                else
                  const Expanded(child: Text('Charged only when delivered', style: TextStyle(color: Color(0x99FFFFFF), fontSize: 12.5))),
                Text(rupees(t['total'] as num, decimals: true), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 20)),
              ]),
            ],
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: _HeroButton(
                  label: 'Skip tomorrow',
                  filled: true,
                  onTap: () async {
                    if (await skipDay(context)) onChanged();
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeroButton(
                  label: '+ Add extra',
                  onTap: () async {
                    if (await addExtra(context)) onChanged();
                  },
                ),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _line(IconData icon, String text) => Row(children: [
        Icon(icon, color: Colors.white70),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15))),
      ]);

  static Widget _pill(IconData? icon, String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: Colors.white), const SizedBox(width: 4)],
          Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11.5)),
        ]),
      );
}

class _HeroButton extends StatelessWidget {
  const _HeroButton({required this.label, required this.onTap, this.filled = false});
  final String label;
  final VoidCallback onTap;
  final bool filled;
  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: filled ? Colors.white : Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(14)),
          child: Text(label, style: TextStyle(color: filled ? Brand.ink : Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5)),
        ),
      );
}

class _Countdown extends StatefulWidget {
  const _Countdown({required this.cutoff, required this.serverTime});
  final String cutoff;
  final String? serverTime;
  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final Duration _skew = widget.serverTime == null ? Duration.zero : DateTime.parse(widget.serverTime!).difference(DateTime.now());
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ist = DateTime.now().add(_skew).toUtc().add(const Duration(hours: 5, minutes: 30));
    final parts = widget.cutoff.split(':');
    final cut = DateTime.utc(ist.year, ist.month, ist.day, int.parse(parts[0]), int.parse(parts.length > 1 ? parts[1] : '0'));
    final left = cut.difference(ist);
    final text = left.isNegative ? 'Cutoff passed' : '${left.inHours}h ${left.inMinutes % 60}m to edit';
    return _TomorrowHero._pill(Icons.timer_outlined, text);
  }
}

class _Spot extends StatelessWidget {
  const _Spot({required this.size, required this.opacity});
  final double size;
  final double opacity;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size * .82,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: opacity), borderRadius: BorderRadius.all(Radius.elliptical(size, size * .7))),
      );
}

class _MiniBottle extends StatelessWidget {
  const _MiniBottle();
  @override
  Widget build(BuildContext context) => Container(
        width: 22,
        height: 32,
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(6), bottom: Radius.circular(5)),
          gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white, Colors.white, Brand.blue], stops: [0, .5, .5]),
          border: Border.all(color: Colors.white, width: 1.5),
        ),
      );
}

/// Streak with an animated progress ring and milestone badges.
class _StreakCard extends StatelessWidget {
  const _StreakCard({required this.streak, required this.badges});
  final int streak;
  final List<Map> badges;
  @override
  Widget build(BuildContext context) {
    final next = badges.where((b) => b['earned'] != true).cast<Map?>().firstWhere((_) => true, orElse: () => null);
    final goal = next == null ? math.max(streak, 1) : next['days'] as int;
    final progress = (streak / goal).clamp(0.0, 1.0);
    return PaperCard(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SizedBox(
            width: 64,
            height: 64,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress),
              duration: const Duration(milliseconds: 1400),
              curve: Brand.ease,
              builder: (_, v, _) => Stack(alignment: Alignment.center, children: [
                SizedBox.expand(child: CircularProgressIndicator(value: v, strokeWidth: 7, color: Brand.orange, backgroundColor: const Color(0xFFFFE0B2), strokeCap: StrokeCap.round)),
                const Text('🔥', style: TextStyle(fontSize: 22)),
              ]),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$streak-day streak', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              const SizedBox(height: 2),
              Text(
                next == null ? 'Every milestone earned. Legend!' : '${(next['days'] as int) - streak} more deliveries to ${next['badge']} (${next['label']})',
                style: const TextStyle(color: Brand.ink2, fontSize: 13, height: 1.35),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final b in badges)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: b['earned'] == true ? Brand.amberBg : Brand.cream2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('${b['earned'] == true ? '🏅' : '🔒'} ${b['days']}d ${b['badge']}',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: b['earned'] == true ? Brand.amber : Brand.ink2)),
            ),
        ]),
        const SizedBox(height: 8),
        const Text('Skips and vacations pause your streak; they never break it.', style: TextStyle(fontSize: 12, color: Brand.muted)),
      ]),
    );
  }
}
