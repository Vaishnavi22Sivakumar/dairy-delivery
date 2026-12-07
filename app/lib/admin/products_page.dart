import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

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
            TextField(controller: unit, decoration: const InputDecoration(labelText: 'Unit, e.g. 500 ml')),
            TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price (₹)')),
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
      builder: (context, list, reload) => ListView(padding: const EdgeInsets.all(12), children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add product'),
            onPressed: () async {
              if (await _edit(context)) reload();
            },
          ),
        ),
        const SizedBox(height: 8),
        for (final p in list.cast<Map>())
          Card(
            child: ListTile(
              title: Text('${p['name']} · ${p['unit']}'),
              subtitle: Text('${rupees(p['price'] as num, decimals: true)} · ${p['category']}'),
              onTap: () async {
                if (await _edit(context, p)) reload();
              },
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(p['is_active'] == true ? 'Active' : 'Inactive'),
                Switch(
                  value: p['is_active'] == true,
                  onChanged: (v) async {
                    final r = await guard(context, () => Api.instance.patch('/admin/products/${p['id']}', {'is_active': v}));
                    if (r != null) reload();
                  },
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
