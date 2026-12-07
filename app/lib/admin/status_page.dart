import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

/// Live delivery status per route. Refreshes every 15 seconds.
class StatusPage extends StatefulWidget {
  const StatusPage({super.key});
  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  final _key = GlobalKey<LoaderState<Map>>();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _key.currentState?.reload());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      key: _key,
      load: () async {
        final r = await Future.wait([Api.instance.get('/admin/status'), Api.instance.get('/admin/reports/daily')]);
        return {...(r[0] as Map), 'report': r[1]};
      },
      builder: (context, s, _) {
        final routes = (s['routes'] as List).cast<Map>();
        final stops = (s['stops'] as List).cast<Map>();
        final report = (s['report'] as List).cast<Map>();
        int sum(String k) => routes.fold(0, (a, r) => a + (r[k] as int));
        final total = sum('delivered') + sum('pending') + sum('not_delivered');
        return ListView(padding: const EdgeInsets.all(16), children: [
          Text('${prettyDate(s['date'] as String)} · lockout ${istTime(s['lockoutAt'] as String)} IST · live',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          // Headline metric: delivered on time so far.
          Card(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                Text(total == 0 ? '–' : '${(100 * sum('delivered') / total).round()}%', style: Theme.of(context).textTheme.displayMedium),
                const SizedBox(width: 16),
                Expanded(child: Text('of today\'s ${total} stops delivered\n${sum('pending')} pending · ${sum('not_delivered')} not delivered · ${sum('skipped')} skipped')),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (final r in routes)
              SizedBox(
                width: 320,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${r['rider_name'] ?? 'Unassigned'}', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Row(children: [
                        _Count('Delivered', r['delivered'] as int, Colors.green),
                        _Count('Pending', r['pending'] as int, Colors.blue),
                        _Count('Not delivered', r['not_delivered'] as int, Colors.red),
                      ]),
                      if (r['last_update'] != null) Text('Last update ${istTime(r['last_update'] as String)}', style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                ),
              ),
          ]),
          const Section('Stops'),
          for (final st in stops)
            ListTile(
              dense: true,
              leading: Icon(switch (st['status']) { 'delivered' => Icons.check_circle, 'not_delivered' => Icons.cancel, _ => Icons.schedule },
                  color: switch (st['status']) { 'delivered' => Colors.green, 'not_delivered' => Colors.red, _ => Colors.grey }),
              title: Text('${st['customer_name']} · ${st['address']}'),
              subtitle: Text([humanize(st['status'] as String), if (st['reason'] != null) humanize(st['reason'] as String), if (st['event_at'] != null) istTime(st['event_at'] as String)].join(' · ')),
            ),
          const Section('Last 7 days'),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(columns: const [
              DataColumn(label: Text('Date')),
              DataColumn(label: Text('Revenue'), numeric: true),
              DataColumn(label: Text('Offer discounts'), numeric: true),
              DataColumn(label: Text('Delivered'), numeric: true),
              DataColumn(label: Text('Not delivered'), numeric: true),
              DataColumn(label: Text('Not-delivered rate'), numeric: true),
            ], rows: [
              for (final d in report)
                DataRow(cells: [
                  DataCell(Text(prettyDate(d['date'] as String))),
                  DataCell(Text(rupees(num.parse('${d['revenue']}')))),
                  DataCell(Text(rupees(num.parse('${d['discounts']}')))),
                  DataCell(Text('${d['delivered']}')),
                  DataCell(Text('${d['not_delivered']}')),
                  DataCell(Text(d['not_delivered_rate'] == null ? '–' : '${d['not_delivered_rate']}%')),
                ]),
            ]),
          ),
        ]);
      },
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.n, this.color);
  final String label;
  final int n;
  final Color color;
  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text('$n', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: color)),
          Text(label, style: const TextStyle(fontSize: 12)),
        ]),
      );
}
