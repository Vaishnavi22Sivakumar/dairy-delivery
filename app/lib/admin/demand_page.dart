import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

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
        return ListView(padding: const EdgeInsets.all(16), children: [
          Text('Deliveries on ${prettyDate(d['date'] as String)}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          locked
              ? Notice('LOCKED at ${istTime(d['cutoffAt'] as String)} IST. This is the final packing sheet.', color: Colors.green, icon: Icons.lock)
              : Notice('Live: changes until ${istTime(d['cutoffAt'] as String)} IST tonight. Skips and pauses update this sheet immediately.',
                  icon: Icons.lock_open),
          const SizedBox(height: 8),
          DataTable(columns: const [
            DataColumn(label: Text('Product')),
            DataColumn(label: Text('Quantity'), numeric: true),
            DataColumn(label: Text('Customers'), numeric: true),
          ], rows: [
            for (final p in products)
              DataRow(cells: [
                DataCell(Text('${p['name']} (${p['unit']})')),
                DataCell(Text('${p['quantity']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
                DataCell(Text('${p['customers']}')),
              ]),
          ]),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.download),
              label: const Text('Download CSV'),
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
          ),
        ]);
      },
    );
  }
}
