import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'complaints_screen.dart';
import 'edit_profile_screen.dart';
import 'help_sheet.dart';
import 'notifications_screen.dart';
import 'statement_screen.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.onLogout, required this.onGoTo});
  final VoidCallback onLogout;
  final void Function(int tab) onGoTo;

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async => (await Api.instance.get('/me/profile')) as Map,
      builder: (context, p, reload) {
        final name = '${p['name'] ?? ''}'.trim();
        final incomplete = name.isEmpty || '${p['address'] ?? ''}'.trim().isEmpty;
        Future<void> edit() async {
          final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => EditProfileScreen(profile: p)));
          if (saved == true) reload();
        }

        return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 24)), children: [
          FadeIn(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Text('Account', style: Brand.display(28)),
            ),
          ),
          FadeIn(
            index: 1,
            child: PaperCard(
              onTap: edit,
              child: Row(children: [
                Hero(tag: 'avatar', child: Avatar(name: name, size: 64)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name.isEmpty ? 'Add your name' : name, style: Brand.display(20)),
                    const SizedBox(height: 2),
                    Text('+91 ${p['phone']}', style: const TextStyle(color: Brand.muted, fontWeight: FontWeight.w600)),
                    if ('${p['address'] ?? ''}'.isNotEmpty)
                      Text('${p['address']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.ink2, fontSize: 12.5)),
                  ]),
                ),
                const Icon(Icons.edit_outlined, color: Brand.blue),
              ]),
            ),
          ),
          if (incomplete)
            FadeIn(
              index: 2,
              child: GestureDetector(
                onTap: edit,
                child: const Notice('Add your name and full address so your rider finds you on the first try.', icon: Icons.person_pin_circle_outlined),
              ),
            ),
          FadeIn(
            index: 3,
            child: PaperCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(children: [
                _Item(icon: Icons.person_outline, label: 'Edit profile', sub: 'Name, address and rider note', onTap: edit),
                _Item(icon: Icons.receipt_long_outlined, label: 'Order history', sub: 'Deliveries, skips and extras', onTap: () => onGoTo(2)),
                _Item(
                  icon: Icons.description_outlined,
                  label: 'Monthly statement',
                  sub: 'What you paid, month by month',
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StatementScreen())),
                ),
                _Item(
                  icon: Icons.report_problem_outlined,
                  label: 'Problems & refunds',
                  sub: 'Spoilt, leaking or missed milk',
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ComplaintsScreen())),
                ),
                _Item(
                  icon: Icons.notifications_none,
                  label: 'Notifications',
                  sub: 'Delivery updates and reminders',
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
                ),
                _Item(icon: Icons.help_outline, label: 'Help & FAQ', sub: 'Cutoffs, charges, vacations', onTap: () => showHelp(context), last: true),
              ]),
            ),
          ),
          FadeIn(
            index: 4,
            child: PaperCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: _Item(
                icon: Icons.logout,
                label: 'Sign out',
                danger: true,
                last: true,
                onTap: () async {
                  if (await confirm(context, 'Sign out?', 'Your plan keeps running. Sign in again any time with your mobile number.', ok: 'Sign out')) {
                    onLogout();
                  }
                },
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: Opacity(opacity: .6, child: BrandLogo(height: 34))),
          ),
        ]);
      },
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.size = 48});
  final String name;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: Brand.pink, borderRadius: BorderRadius.circular(size * .32)),
        alignment: Alignment.center,
        child: Text(name.isEmpty ? '?' : name[0].toUpperCase(), style: Brand.display(size * .42)),
      );
}

class _Item extends StatelessWidget {
  const _Item({required this.icon, required this.label, required this.onTap, this.sub, this.danger = false, this.last = false});
  final IconData icon;
  final String label;
  final String? sub;
  final VoidCallback onTap;
  final bool danger;
  final bool last;
  @override
  Widget build(BuildContext context) => Column(children: [
        ListTile(
          onTap: onTap,
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: danger ? Brand.redBg : Brand.cream2, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 20, color: danger ? Brand.red : Brand.ink),
          ),
          title: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: danger ? Brand.red : Brand.ink)),
          subtitle: sub == null ? null : Text(sub!, style: const TextStyle(color: Brand.muted, fontSize: 12.5)),
          trailing: danger ? null : const Icon(Icons.chevron_right, color: Brand.muted),
        ),
        if (!last) const Divider(height: 1, indent: 70, endIndent: 16),
      ]);
}
