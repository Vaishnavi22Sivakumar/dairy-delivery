import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';
import 'admin_table.dart';

class ProductsPage extends StatelessWidget {
  const ProductsPage({super.key});

  Future<bool> _edit(BuildContext context, [Map? p]) async {
    final name = TextEditingController(text: p?['name'] as String?);
    final unit = TextEditingController(text: p?['unit'] as String?);
    final price = TextEditingController(text: p == null ? '' : ((p['price'] as num) / 100).toStringAsFixed(2));
    final category = TextEditingController(text: (p?['category'] as String?) ?? 'milk');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(p == null ? 'Add product' : 'Edit product'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 10),
            TextField(controller: unit, decoration: const InputDecoration(labelText: 'Unit, e.g. 500 ml')),
            const SizedBox(height: 10),
            TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price (₹)')),
            const SizedBox(height: 10),
            TextField(controller: category, decoration: const InputDecoration(labelText: 'Category (milk, curd, paneer…)')),
            const SizedBox(height: 8),
            const Text('Price changes apply to orders locked after now.', style: TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    final body = {'name': name.text, 'unit': unit.text, 'price': double.tryParse(price.text) ?? 0, 'category': category.text};
    final r = await guard(context, () => p == null ? Api.instance.post('/admin/products', body) : Api.instance.patch('/admin/products/${p['id']}', body));
    return r != null;
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      load: () async => (await Api.instance.get('/admin/products')) as List,
      builder: (context, list, reload) {
        final products = list.cast<Map>();
        return AdminTable(
          title: 'Products',
          subtitle: '${products.where((p) => p['is_active'] == true).length} active of ${products.length}',
          searchHint: 'Search name, unit or category',
          rows: products,
          filters: [('Active', (p) => p['is_active'] == true), ('Inactive', (p) => p['is_active'] != true)],
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add product'),
              onPressed: () async {
                if (await _edit(context)) reload();
              },
            ),
          ],
          onRowTap: (p) async {
            if (await _edit(context, p)) reload();
          },
          columns: [
            AdminColumn('Product', (p) => '${p['name']}', flex: 3),
            AdminColumn('Unit', (p) => '${p['unit']}'),
            AdminColumn('Category', (p) => '${p['category']}'),
            AdminColumn('Price', (p) => rupees(p['price'] as num, decimals: true), numeric: true, sortKey: (p) => p['price'] as num),
            AdminColumn('Status', (p) => p['is_active'] == true ? 'Active' : 'Inactive', numeric: true, cell: (p) => Switch(
                  value: p['is_active'] == true,
                  onChanged: (v) async {
                    final r = await guard(context, () => Api.instance.patch('/admin/products/${p['id']}', {'is_active': v}));
                    if (r != null) reload();
                  },
                )),
          ],
        );
      },
    );
  }
}
