import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';
import 'actions.dart';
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
        final locked = cutoff['tomorrowLocked'] == true;
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
            child: Row(children: [
              Expanded(child: Text('Hello${Api.instance.user?['name'] != null && '${Api.instance.user?['name']}'.isNotEmpty ? ', ${'${Api.instance.user?['name']}'.split(' ').first}' : ''} 👋', style: Theme.of(context).textTheme.headlineSmall)),
              IconButton(
                icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.notifications_outlined)),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen()));
                  reload();
                },
              ),
            ]),
          ),
          if (wallet['warning'] != null)
            InkWell(
              onTap: () => onGoTo(3),
              child: Notice('${wallet['warning']} Tap to recharge.', color: Colors.red, icon: Icons.warning_amber),
            ),
          Notice(cutoff['message'] as String, color: locked ? Colors.orange : Colors.blue, icon: locked ? Icons.lock_clock : Icons.schedule),
          _StreakCard(streak: h['streak'] as int, badges: badges),
          Section("Tomorrow · ${prettyDate(tomorrow['date'] as String)}"),
          _TomorrowCard(t: tomorrow),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.event_busy),
                label: const Text('Skip tomorrow'),
                onPressed: () async {
                  if (await skipDay(context)) reload();
                },
              ),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('Add extra'),
                onPressed: () async {
                  if (await addExtra(context)) reload();
                },
              ),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.beach_access),
                label: const Text('Vacation'),
                onPressed: () async {
                  if (await pauseRange(context, tomorrow['date'] as String)) reload();
                },
              ),
            ]),
          ),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            child: ListTile(
              leading: const Icon(Icons.account_balance_wallet),
              title: Text('Wallet ${rupees(wallet['balance'] as num, decimals: true)}'),
              subtitle: Text(wallet['daysCovered'] == null ? 'No active subscription' : 'Covers about ${wallet['daysCovered']} days'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onGoTo(3),
            ),
          ),
          const SizedBox(height: 24),
        ]);
      },
    );
  }
}

class _StreakCard extends StatelessWidget {
  const _StreakCard({required this.streak, required this.badges});
  final int streak;
  final List<Map> badges;
  @override
  Widget build(BuildContext context) {
    final next = badges.where((b) => b['earned'] != true).cast<Map?>().firstWhere((_) => true, orElse: () => null);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      color: Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Text('🔥', style: TextStyle(fontSize: 36)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$streak-day streak', style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.black87, fontWeight: FontWeight.bold)),
                Text(
                  next == null ? 'All milestones earned. Legend!' : '${(next['days'] as int) - streak} more days to ${next['badge']} (${next['label']})',
                  style: const TextStyle(color: Colors.black87),
                ),
              ]),
            ),
          ]),
          if (next != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: (streak / (next['days'] as int)).clamp(0, 1).toDouble(), minHeight: 6, borderRadius: BorderRadius.circular(3)),
          ],
          const SizedBox(height: 10),
          Wrap(spacing: 8, children: [
            for (final b in badges)
              Chip(
                avatar: Text(b['earned'] == true ? '🏅' : '🔒'),
                label: Text('${b['days']}d ${b['badge']}', style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
              ),
          ]),
          const Text('Skips and vacations pause your streak; they never break it.', style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
      ),
    );
  }
}

class _TomorrowCard extends StatelessWidget {
  const _TomorrowCard({required this.t});
  final Map t;
  @override
  Widget build(BuildContext context) {
    final items = (t['items'] as List).cast<Map>();
    final status = t['status'] as String;
    final discount = (t['discount'] ?? 0) as num;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (status == 'skipped')
            Text(t['reason'] == 'low_balance' ? 'Skipped: wallet balance too low' : 'Skipped. No charge for this day.')
          else if (items.isEmpty)
            const Text('No delivery scheduled.')
          else ...[
            for (final it in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(child: Text('${it['quantity']} × ${it['name']} (${it['unit']})${it['source'] == 'addon' ? '  · extra' : ''}')),
                  Text(rupees((it['unit_price'] as num) * (it['quantity'] as num))),
                ]),
              ),
            const Divider(),
            if (discount > 0)
              Row(children: [
                Expanded(child: Text('Offer${t['offer'] != null ? ': ${t['offer']}' : ''}', style: const TextStyle(color: Colors.green))),
                Text('− ${rupees(discount)}', style: const TextStyle(color: Colors.green)),
              ]),
            Row(children: [
              const Expanded(child: Text('You pay', style: TextStyle(fontWeight: FontWeight.bold))),
              Text(rupees(t['total'] as num, decimals: true), style: const TextStyle(fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 4),
            Text(t['locked'] == true ? 'Locked. Charged only when delivered.' : 'Charged only when delivered.', style: Theme.of(context).textTheme.bodySmall),
          ],
        ]),
      ),
    );
  }
}
