import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'admin_table.dart';

/// Cash on delivery: what each rider collected on a day, stop by stop,
/// so it can be checked when they hand the cash in.
class CashPage extends StatefulWidget {
  const CashPage({super.key});
  @override
  State<CashPage> createState() => _CashPageState();
}

class _CashPageState extends State<CashPage> {
  String? _date; // null = today on the server (IST)

  void _shift(String current, int days) {
    final d = DateTime.parse(current).add(Duration(days: days));
    setState(() => _date = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      key: ValueKey(_date),
      load: () async => (await Api.instance.get('/admin/cash${_date == null ? '' : '?date=$_date'}')) as Map,
      builder: (context, data, reload) {
        final date = data['date'] as String;
        final riders = (data['riders'] as List).cast<Map>();
        final stops = (data['stops'] as List).cast<Map>();
        final outstanding = data['outstanding'] as Map;
        final isToday = date == istDate(DateTime.now());
        return AdminTable(
          title: 'Cash collection',
          subtitle: '${prettyDate(date)} · cash-on-delivery stops and cash taken by riders',
          searchHint: 'Search customer, rider or address',
          rows: stops,
          emptyTitle: 'No cash stops on this day',
          emptyMessage: 'Switch a customer to cash on delivery from Customers. Their stops show here with the cash the rider took.',
          actions: [
            IconButton(tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: () => _shift(date, -1)),
            IconButton(tooltip: 'Next day', icon: const Icon(Icons.chevron_right), onPressed: isToday ? null : () => _shift(date, 1)),
          ],
          header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TileGrid(children: [
              Kpi(label: 'Cash collected', value: data['total'] as num, money: true, icon: Icons.payments_outlined, note: '${stops.where((s) => (s['cash_collected'] as num) > 0).length} stops paid'),
              Kpi(label: 'COD stops', value: stops.where((s) => s['payment_mode'] == 'cod').length, icon: Icons.two_wheeler, note: 'On this day', noteColor: Brand.ink2),
              Kpi(label: 'Still owed by COD customers', value: outstanding['amount'] as num, money: true, icon: Icons.account_balance_wallet_outlined,
                  note: '${outstanding['customers']} ${outstanding['customers'] == 1 ? 'customer' : 'customers'}, as of now', noteColor: (outstanding['amount'] as num) > 0 ? Brand.red : Brand.green),
            ]),
            if (riders.isNotEmpty) ...[
              const SizedBox(height: 14),
              TileGrid(minTileWidth: 240, maxCols: 3, children: [
                for (final r in riders)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(18), border: Border.all(color: Brand.line)),
                    child: Row(children: [
                      const Icon(Icons.two_wheeler, color: Brand.blue),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['rider_name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${r['stops']} of ${r['cod_stops']} COD stops paid', style: const TextStyle(color: Brand.muted, fontSize: 12.5)),
                        ]),
                      ),
                      Text(rupees(r['collected'] as num, decimals: true), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                    ]),
                  ),
              ]),
            ],
            const SizedBox(height: 18),
            Text('Stops', style: Brand.display(20)),
          ]),
          filters: [
            ('Cash taken', (s) => (s['cash_collected'] as num) > 0),
            ('COD, no cash', (s) => s['payment_mode'] == 'cod' && (s['cash_collected'] as num) == 0),
          ],
          columns: [
            AdminColumn('Rider', (s) => '${s['rider_name'] ?? 'Unassigned'}', flex: 2),
            AdminColumn('Customer', (s) => '${s['customer_name']}', flex: 2),
            AdminColumn('Address', (s) => '${s['address']}', flex: 3),
            AdminColumn('Status', (s) => humanize(s['status'] as String), cell: (s) => StatusPill.forStatus(s['status'] as String)),
            AdminColumn('Milk', (s) => rupees(s['amount'] as num, decimals: true), numeric: true, sortKey: (s) => s['amount'] as num),
            AdminColumn('Cash', (s) => rupees(s['cash_collected'] as num, decimals: true), numeric: true, sortKey: (s) => s['cash_collected'] as num,
                cell: (s) => Text(rupees(s['cash_collected'] as num, decimals: true),
                    style: TextStyle(fontWeight: FontWeight.w800, color: (s['cash_collected'] as num) > 0 ? Brand.green : Brand.muted))),
            AdminColumn('Balance now', (s) => rupees(s['wallet_balance'] as num, decimals: true), numeric: true, sortKey: (s) => s['wallet_balance'] as num,
                cell: (s) => Text(rupees(s['wallet_balance'] as num, decimals: true),
                    style: TextStyle(fontWeight: FontWeight.w700, color: (s['wallet_balance'] as num) < 0 ? Brand.red : Brand.ink))),
          ],
        );
      },
    );
  }
}
