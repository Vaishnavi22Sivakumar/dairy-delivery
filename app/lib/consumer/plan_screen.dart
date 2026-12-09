import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';
import '../core/theme.dart';
import 'actions.dart';

class PlanScreen extends StatelessWidget {
  const PlanScreen({super.key});

  Future<Map> _load() async {
    final api = Api.instance;
    final r = await Future.wait([api.get('/me/subscriptions'), api.get('/me/pauses'), api.get('/me/addons')]);
    return {'subs': r[0], 'pauses': r[1], 'addons': r[2]};
  }

  String _freq(Map s) => switch (s['frequency']) {
        'daily' => 'Every day',
        'alternate' => 'Alternate days',
        _ => (s['weekdays'] as List).map((d) => weekdayNames[d as int]).join(', '),
      };

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: _load,
      builder: (context, d, reload) {
        final subs = (d['subs'] as List).cast<Map>();
        final pauses = (d['pauses'] as List).cast<Map>();
        final addons = (d['addons'] as List).cast<Map>();
        return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 16)), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('My plan', style: Brand.display(28)),
              const Text('What arrives each morning, and when it pauses', style: TextStyle(color: Brand.muted, fontSize: 13)),
            ]),
          ),
          Section('Subscriptions',
              trailing: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('New'),
                onPressed: () async {
                  final created = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const NewSubscriptionScreen()));
                  if (created == true) reload();
                },
              )),
          if (subs.isEmpty)
            EmptyState(
              compact: true,
              art: EmptyArt.bottle,
              title: 'No milk planned yet',
              message: 'Pick a product and how often you want it. Your first delivery can be as soon as tomorrow morning.',
              action: 'Start a plan',
              onAction: () async {
                final created = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const NewSubscriptionScreen()));
                if (created == true) reload();
              },
            ),
          for (final s in subs)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: ListTile(
                leading: Container(width: 44, height: 44, decoration: BoxDecoration(color: Brand.sky, borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.local_drink, color: Brand.blue)),
                title: Text('${s['quantity']} × ${s['product_name']} (${s['unit']})'),
                subtitle: Text('${_freq(s)} · from ${prettyDate(s['start_date'] as String)}'
                    '${s['end_date'] != null ? ' to ${prettyDate(s['end_date'] as String)}' : ''}\n${rupees(s['price'] as num)} each'),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'qty') {
                      if (await _changeQty(context, s)) reload();
                    } else if (v == 'stop') {
                      if (await confirm(context, 'Stop subscription?', 'Deliveries already locked will still arrive.', ok: 'Stop')) {
                        final r = await guard(context, () => Api.instance.delete('/me/subscriptions/${s['id']}'));
                        if (r != null && context.mounted) {
                          toast(context, (r['notice'] as String?) ?? 'Subscription stopped.');
                          reload();
                        }
                      }
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'qty', child: Text('Change quantity')),
                    PopupMenuItem(value: 'stop', child: Text('Stop')),
                  ],
                ),
              ),
            ),
          const Section('Skips and vacations'),
          if (pauses.isEmpty) const Notice('Going away? Use Vacation on the Home screen. Deliveries and charges pause, and your streak is frozen, not broken.', color: Colors.blue, icon: Icons.beach_access_outlined),
          for (final p in pauses)
            ListTile(
              leading: Icon(p['kind'] == 'vacation' ? Icons.beach_access : Icons.event_busy),
              title: Text(p['from_date'] == p['to_date']
                  ? 'Skip ${prettyDate(p['from_date'] as String)}'
                  : 'Vacation ${prettyDate(p['from_date'] as String)} – ${prettyDate(p['to_date'] as String)}'),
              trailing: TextButton(
                child: const Text('Cancel'),
                onPressed: () async {
                  final r = await guard(context, () => Api.instance.delete('/me/pauses/${p['id']}'));
                  if (r != null && context.mounted) {
                    toast(context, (r['notice'] as String?) ?? 'Deliveries resume from ${prettyDate(r['resumesFrom'] as String)}.');
                    reload();
                  }
                },
              ),
            ),
          const Section('Upcoming extras'),
          if (addons.isEmpty) const Notice('Need curd or paneer once? Tap Add extra on Home. It comes with your next delivery.', color: Colors.green, icon: Icons.add_shopping_cart),
          for (final a in addons)
            ListTile(
              leading: const Icon(Icons.add_shopping_cart),
              title: Text('${a['quantity']} × ${a['name']} (${a['unit']})'),
              subtitle: Text(prettyDate(a['delivery_date'] as String)),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final r = await guard(context, () => Api.instance.delete('/me/addons/${a['id']}'));
                  if (r != null) reload();
                },
              ),
            ),
          const SizedBox(height: 24),
        ]);
      },
    );
  }

  Future<bool> _changeQty(BuildContext context, Map s) async {
    int qty = s['quantity'] as int;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('${s['product_name']} quantity'),
          content: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton.filledTonal(onPressed: qty > 1 ? () => set(() => qty--) : null, icon: const Icon(Icons.remove)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text('$qty', style: Theme.of(c).textTheme.headlineMedium)),
            IconButton.filledTonal(onPressed: () => set(() => qty++), icon: const Icon(Icons.add)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return false;
    final r = await guard(context, () => Api.instance.patch('/me/subscriptions/${s['id']}', {'quantity': qty}));
    if (r == null || !context.mounted) return false;
    final notice = r['notice'] as String?;
    final msg = 'Quantity $qty applies from ${prettyDate(r['appliesFrom'] as String)}.';
    if (notice != null) {
      await confirm(context, 'Change saved', notice, ok: 'OK');
    } else {
      toast(context, msg);
    }
    return true;
  }
}

class NewSubscriptionScreen extends StatefulWidget {
  const NewSubscriptionScreen({super.key});
  @override
  State<NewSubscriptionScreen> createState() => _NewSubscriptionScreenState();
}

class _NewSubscriptionScreenState extends State<NewSubscriptionScreen> {
  Map? _product;
  int _qty = 1;
  String _frequency = 'daily';
  final Set<int> _weekdays = {};
  String? _start;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    final r = await guard(context, () => Api.instance.post('/me/subscriptions', {
          'product_id': _product!['id'],
          'quantity': _qty,
          'frequency': _frequency,
          if (_frequency == 'weekdays') 'weekdays': _weekdays.toList(),
          if (_start != null) 'start_date': _start,
        }));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r == null) return;
    final notice = r['notice'] as String?;
    await confirm(context, 'Subscribed 🎉',
        '${notice ?? ''}${notice != null ? '\n\n' : ''}First delivery from ${prettyDate(r['appliesFrom'] as String)}.', ok: 'OK');
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New subscription')),
      body: Loader<List>(
        load: () async => (await Api.instance.get('/me/products')) as List,
        builder: (context, products, _) => ListView(padding: safePad(context, const EdgeInsets.all(16)), children: [
          const Text('Product', style: TextStyle(fontWeight: FontWeight.bold)),
          RadioGroup<Map>(
            groupValue: _product,
            onChanged: (v) => setState(() => _product = v),
            child: Column(children: [
              for (final p in products)
                RadioListTile<Map>(
                  value: p as Map,
                  title: Text('${p['name']} · ${p['unit']}'),
                  secondary: Text(rupees(p['price'] as num), style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(child: Text('Quantity', style: TextStyle(fontWeight: FontWeight.bold))),
            IconButton.filledTonal(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('$_qty', style: Theme.of(context).textTheme.titleLarge)),
            IconButton.filledTonal(onPressed: () => setState(() => _qty++), icon: const Icon(Icons.add)),
          ]),
          const SizedBox(height: 16),
          const Text('How often', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'daily', label: Text('Daily')),
              ButtonSegment(value: 'alternate', label: Text('Alternate')),
              ButtonSegment(value: 'weekdays', label: Text('Pick days')),
            ],
            selected: {_frequency},
            onSelectionChanged: (s) => setState(() => _frequency = s.first),
          ),
          if (_frequency == 'weekdays')
            Wrap(spacing: 6, children: [
              for (var i = 0; i < 7; i++)
                FilterChip(
                  label: Text(weekdayNames[i]),
                  selected: _weekdays.contains(i),
                  onSelected: (on) => setState(() => on ? _weekdays.add(i) : _weekdays.remove(i)),
                ),
            ]),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Start date', style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(_start == null ? 'Earliest possible (tomorrow, or the day after if past 8 PM)' : prettyDate(_start!)),
            trailing: const Icon(Icons.edit_calendar),
            onTap: () async {
              final d = await pickDate(context, first: istDate(DateTime.now().add(const Duration(days: 1))), help: 'Start date');
              if (d != null) setState(() => _start = d);
            },
          ),
          if (_product != null)
            Notice('About ${rupees((_product!['price'] as num) * _qty)} per delivery, paid from your wallet only when delivered.'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy || _product == null || (_frequency == 'weekdays' && _weekdays.isEmpty) ? null : _save,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: const Text('Subscribe'),
          ),
        ]),
      ),
    );
  }
}
