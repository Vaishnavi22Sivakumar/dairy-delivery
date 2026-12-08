import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';
import 'admin_table.dart';

/// Tomorrow's procurement and packing sheet.
class DemandPage extends StatelessWidget {
  const DemandPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async => (await Api.instance.get('/admin/demand')) as Map,
      builder: (context, d, _) {
        final products = (d['products'] as List).cast<Map>();
        final locked = d['locked'] == true;
        final units = products.fold<num>(0, (a, p) => a + (p['quantity'] as num));
        return AdminTable(
          title: "Tomorrow's demand",
          subtitle: 'Deliveries on ${prettyDate(d['date'] as String)}',
          searchHint: 'Search product',
          rows: products,
          emptyTitle: 'Nothing to pack yet',
          emptyMessage: 'Products appear here as customers plan deliveries for tomorrow.',
          header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 12, runSpacing: 12, children: [
              Kpi(label: 'Units to pack', value: units, icon: Icons.inventory_2_outlined, note: '${products.length} products'),
              Kpi(label: 'Customers', value: products.fold<num>(0, (a, p) => a > (p['customers'] as num) ? a : p['customers'] as num), icon: Icons.people_outline, note: 'On the largest line'),
            ]),
            const SizedBox(height: 8),
            locked
                ? Notice('Locked at ${istTime(d['cutoffAt'] as String)} IST. This is the final packing sheet.', color: Colors.green, icon: Icons.lock)
                : Notice('Live: changes until ${istTime(d['cutoffAt'] as String)} IST tonight. Skips and pauses update this sheet immediately.', icon: Icons.lock_open),
          ]),
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.table_view_outlined, size: 18),
              label: const Text('CSV'),
              onPressed: () async {
                // The CSV endpoint needs the token, so fetch it and show it for copying.
                final csv = await guard(context, () => Api.instance.get('/admin/demand?format=csv'));
                if (csv == null || !context.mounted) return;
                final uri = Uri.dataFromString('$csv', mimeType: 'text/csv');
                if (!await launchUrl(uri) && context.mounted) {
                  showDialog(context: context, builder: (_) => AlertDialog(title: const Text('Demand CSV'), content: SelectableText('$csv')));
                }
              },
            ),
          ],
          columns: [
            AdminColumn('Product', (p) => '${p['name']} (${p['unit']})', flex: 4),
            AdminColumn('Quantity', (p) => '${p['quantity']}', numeric: true, sortKey: (p) => p['quantity'] as num,
                cell: (p) => Text('${p['quantity']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
            AdminColumn('Customers', (p) => '${p['customers']}', numeric: true, sortKey: (p) => p['customers'] as num),
          ],
        );
      },
    );
  }
}
