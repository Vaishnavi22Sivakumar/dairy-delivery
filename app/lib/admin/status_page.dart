import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'admin_table.dart';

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
        final pct = total == 0 ? 0 : (100 * sum('delivered') / total).round();
        final todayRevenue = report.isEmpty ? 0 : num.parse('${report.last['revenue']}');
        return AdminTable(
          title: 'Today',
          subtitle: '${prettyDate(s['date'] as String)} · lockout ${istTime(s['lockoutAt'] as String)} IST · refreshes every 15 s',
          searchHint: 'Search customer, address or status',
          rows: stops,
          pageSizes: const [10, 25, 50, 100],
          emptyTitle: 'No stops today',
          emptyMessage: 'Stops appear once tomorrow\'s orders lock at the evening cutoff.',
          header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              Kpi(label: 'Delivered so far (%)', value: pct, icon: Icons.verified_outlined, note: '${sum('delivered')} of $total stops'),
              Kpi(label: 'Pending', value: sum('pending'), icon: Icons.two_wheeler, note: 'On the road now', noteColor: Brand.blue),
              Kpi(label: 'Not delivered', value: sum('not_delivered'), icon: Icons.cancel_outlined, note: 'Never charged', noteColor: Brand.red),
              Kpi(label: 'Revenue (latest day)', value: todayRevenue, icon: Icons.currency_rupee, note: '${sum('skipped')} skipped today', noteColor: Brand.ink2),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final r in routes)
                Container(
                  width: 300,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.two_wheeler, size: 18, color: Brand.blue),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${r['rider_name'] ?? 'Unassigned'}', style: const TextStyle(fontWeight: FontWeight.w800))),
                      if (r['last_update'] != null) Text(istTime(r['last_update'] as String), style: const TextStyle(color: Brand.muted, fontSize: 12)),
                    ]),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Row(children: [
                        for (final (k, c) in [('delivered', Brand.green), ('pending', Brand.blue), ('not_delivered', Brand.red)])
                          if ((r[k] as int) > 0) Expanded(flex: r[k] as int, child: Container(height: 8, color: c)),
                        if ((r['delivered'] as int) + (r['pending'] as int) + (r['not_delivered'] as int) == 0) Expanded(child: Container(height: 8, color: Brand.line)),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      _Count('Delivered', r['delivered'] as int, Brand.green),
                      _Count('Pending', r['pending'] as int, Brand.blue),
                      _Count('Missed', r['not_delivered'] as int, Brand.red),
                    ]),
                  ]),
                ),
            ]),
            const SizedBox(height: 18),
            Text('Stops', style: Brand.display(20)),
          ]),
          filters: [
            ('Pending', (st) => st['status'] == 'pending'),
            ('Delivered', (st) => st['status'] == 'delivered'),
            ('Not delivered', (st) => st['status'] == 'not_delivered'),
          ],
          columns: [
            AdminColumn('Customer', (st) => '${st['customer_name']}', flex: 2),
            AdminColumn('Address', (st) => '${st['address']}', flex: 4),
            AdminColumn('Status', (st) => humanize(st['status'] as String), cell: (st) => StatusPill.forStatus(st['status'] as String)),
            AdminColumn('Reason', (st) => st['reason'] == null ? '' : humanize(st['reason'] as String)),
            AdminColumn('Time', (st) => st['event_at'] == null ? '' : istTime(st['event_at'] as String), numeric: true, flex: 1),
          ],
          footer: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Last 7 days', style: Brand.display(20)),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(headingRowColor: const WidgetStatePropertyAll(Color(0xFFF7F0E2)), columns: const [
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
            ),
          ]),
        );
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
          Text('$n', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color)),
          Text(label, style: const TextStyle(fontSize: 11.5, color: Brand.muted, fontWeight: FontWeight.w600)),
        ]),
      );
}
