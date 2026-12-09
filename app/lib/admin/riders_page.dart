import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/ui.dart';

/// Add riders and assign customers (in order) to a rider's route.
class RidersPage extends StatelessWidget {
  const RidersPage({super.key});

  Future<Map> _load() async {
    final r = await Future.wait([Api.instance.get('/admin/riders'), Api.instance.get('/admin/customers')]);
    return {'riders': r[0], 'customers': r[1]};
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: _load,
      builder: (context, d, reload) {
        final riders = (d['riders'] as List).cast<Map>();
        final customers = (d['customers'] as List).cast<Map>();
        return ListView(padding: safePad(context, const EdgeInsets.all(12)), children: [
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              icon: const Icon(Icons.person_add),
              label: const Text('Add rider'),
              onPressed: () async {
                if (await _addRider(context)) reload();
              },
            ),
          ),
          const Notice('Route changes apply from the next locked day. Today\'s route is already locked.'),
          for (final r in riders)
            Card(
              child: ExpansionTile(
                leading: const Icon(Icons.two_wheeler),
                title: Text('${r['name']} · ${r['phone']}'),
                subtitle: Text('${(r['customers'] as List).length} customers'),
                children: [
                  for (final c in (r['customers'] as List).cast<Map>())
                    ListTile(dense: true, leading: Text('${c['route_order']}'), title: Text('${c['name']}'), subtitle: Text('${c['address']}')),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.edit_road),
                      label: const Text('Edit route'),
                      onPressed: () async {
                        final changed = await Navigator.push<bool>(
                          context,
                          MaterialPageRoute(builder: (_) => _RouteEditor(rider: r, customers: customers)),
                        );
                        if (changed == true) reload();
                      },
                    ),
                  ),
                ],
              ),
            ),
        ]);
      },
    );
  }

  Future<bool> _addRider(BuildContext context) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Add rider'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone (10 digits)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    final r = await guard(context, () => Api.instance.post('/admin/riders', {'name': name.text, 'phone': phone.text}));
    if (r != null && context.mounted) toast(context, 'Rider added. They sign in with ${phone.text} and OTP 123456.');
    return r != null;
  }
}

class _RouteEditor extends StatefulWidget {
  const _RouteEditor({required this.rider, required this.customers});
  final Map rider;
  final List<Map> customers;
  @override
  State<_RouteEditor> createState() => _RouteEditorState();
}

class _RouteEditorState extends State<_RouteEditor> {
  late final List<Map> _route = widget.customers.where((c) => c['rider_id'] == widget.rider['id']).toList()
    ..sort((a, b) => (a['route_order'] as int).compareTo(b['route_order'] as int));

  @override
  Widget build(BuildContext context) {
    final others = widget.customers.where((c) => !_route.contains(c)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.rider['name']} · route'),
        actions: [
          TextButton(
            onPressed: () async {
              final r = await guard(context, () => Api.instance.put('/admin/riders/${widget.rider['id']}/route', {
                    'customer_ids': _route.map((c) => c['id']).toList(),
                  }));
              if (r != null && context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
      body: Column(children: [
        const Padding(padding: EdgeInsets.all(8), child: Text('Drag to set stop order. Remove with ✕, add from the list below.')),
        Expanded(
          flex: 3,
          child: ReorderableListView(
            onReorderItem: (o, n) => setState(() => _route.insert(n, _route.removeAt(o))),
            children: [
              for (var i = 0; i < _route.length; i++)
                ListTile(
                  key: ValueKey(_route[i]['id']),
                  leading: Text('${i + 1}'),
                  title: Text('${_route[i]['name']}'),
                  subtitle: Text('${_route[i]['address']}'),
                  trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _route.removeAt(i))),
                ),
            ],
          ),
        ),
        const Divider(),
        const Text('Other customers (tap to add to this route)'),
        Expanded(
          flex: 2,
          child: ListView(children: [
            for (final c in others)
              ListTile(
                dense: true,
                leading: const Icon(Icons.add),
                title: Text('${c['name']}'),
                subtitle: Text('${c['rider_name'] ?? 'Unassigned'} · ${c['address']}'),
                onTap: () => setState(() => _route.add(c)),
              ),
          ]),
        ),
      ]),
    );
  }
}
