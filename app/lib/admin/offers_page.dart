import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

/// Create, edit, schedule and switch off offers; see usage and total discount.
class OffersPage extends StatelessWidget {
  const OffersPage({super.key});

  String _describe(Map o) => o['type'] == 'intro_price'
      ? '${o['category'] ?? 'all'} at ${rupees(o['value'] as num)} per unit, first ${o['usage_limit']} deliveries'
      : '${o['is_percent'] == true ? '${o['value']}%' : rupees(o['value'] as num)} bonus on recharge ≥ ${rupees(o['min_amount'] as num)}, ${o['usage_limit']}× per customer';

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      load: () async => (await Api.instance.get('/admin/offers')) as List,
      builder: (context, list, reload) => ListView(padding: safePad(context, const EdgeInsets.all(12)), children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('New offer'),
            onPressed: () async {
              final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const OfferForm()));
              if (ok == true) reload();
            },
          ),
        ),
        const SizedBox(height: 8),
        for (final o in list.cast<Map>())
          Card(
            child: ListTile(
              title: Text('${o['name']}'),
              subtitle: Text('${_describe(o)}\n${o['starts_at']} → ${o['ends_at'] ?? 'no end'} · ${o['eligibility'] == 'new_customers' ? 'new customers' : 'everyone'}\n'
                  'Used by ${o['customers_used']} customers · ${o['redemptions']} uses · ${rupees(num.parse('${o['total_discount']}'))} given'),
              isThreeLine: true,
              onTap: () async {
                final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => OfferForm(offer: o)));
                if (ok == true) reload();
              },
              trailing: Switch(
                value: o['is_active'] == true,
                onChanged: (v) async {
                  final r = await guard(context, () => Api.instance.patch('/admin/offers/${o['id']}', {'is_active': v}));
                  if (r != null) reload();
                },
              ),
            ),
          ),
      ]),
    );
  }
}

class OfferForm extends StatefulWidget {
  const OfferForm({super.key, this.offer});
  final Map? offer;
  @override
  State<OfferForm> createState() => _OfferFormState();
}

class _OfferFormState extends State<OfferForm> {
  late final o = widget.offer ?? {};
  late String _type = (o['type'] as String?) ?? 'recharge_bonus';
  late String _eligibility = (o['eligibility'] as String?) ?? 'all';
  late bool _percent = o['is_percent'] == true;
  late final _name = TextEditingController(text: o['name'] as String?);
  late final _desc = TextEditingController(text: o['description'] as String?);
  // Shown in rupees (or percent); sent as paise.
  late final _value = TextEditingController(text: o['value'] == null ? '' : (_percent ? '${o['value']}' : '${(o['value'] as num) / 100}'));
  late final _min = TextEditingController(text: o['min_amount'] == null ? '' : '${(o['min_amount'] as num) / 100}');
  late final _category = TextEditingController(text: (o['category'] as String?) ?? 'milk');
  late final _limit = TextEditingController(text: '${o['usage_limit'] ?? 1}');
  late String _start = (o['starts_at'] as String?) ?? istDate(DateTime.now());
  late String? _end = o['ends_at'] as String?;

  Future<String?> _date(String? initial) async {
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
      initialDate: initial == null ? DateTime.now() : DateTime.parse(initial),
    );
    return d == null ? null : '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _save() async {
    final v = double.tryParse(_value.text) ?? 0;
    final body = {
      'name': _name.text,
      'description': _desc.text,
      'type': _type,
      'value': _percent && _type == 'recharge_bonus' ? v.round() : (v * 100).round(),
      'is_percent': _type == 'recharge_bonus' && _percent,
      'min_amount': ((double.tryParse(_min.text) ?? 0) * 100).round(),
      'category': _type == 'intro_price' ? _category.text : null,
      'eligibility': _eligibility,
      'usage_limit': int.tryParse(_limit.text) ?? 1,
      'starts_at': _start,
      'ends_at': _end,
    };
    final r = await guard(context, () => widget.offer == null ? Api.instance.post('/admin/offers', body) : Api.instance.patch('/admin/offers/${o['id']}', body));
    if (r != null && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final intro = _type == 'intro_price';
    return Scaffold(
      appBar: AppBar(title: Text(widget.offer == null ? 'New offer' : 'Edit offer'), actions: [TextButton(onPressed: _save, child: const Text('Save'))]),
      body: ListView(padding: safePad(context, const EdgeInsets.all(16)), children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'recharge_bonus', label: Text('Recharge bonus')),
            ButtonSegment(value: 'intro_price', label: Text('Intro price')),
          ],
          selected: {_type},
          onSelectionChanged: widget.offer == null ? (s) => setState(() => _type = s.first) : null,
        ),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
        TextField(controller: _desc, decoration: const InputDecoration(labelText: 'Description shown to customers')),
        if (intro) ...[
          TextField(controller: _value, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price per unit during offer (₹)')),
          TextField(controller: _category, decoration: const InputDecoration(labelText: 'Product category (e.g. milk)')),
        ] else ...[
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Bonus is a percentage'), value: _percent, onChanged: (v) => setState(() => _percent = v)),
          TextField(controller: _value, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: _percent ? 'Bonus (%)' : 'Bonus (₹)')),
          TextField(controller: _min, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Minimum recharge (₹)')),
        ],
        TextField(
          controller: _limit,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: intro ? 'Number of discounted deliveries per customer' : 'Uses per customer'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _eligibility,
          decoration: const InputDecoration(labelText: 'Who can use it'),
          items: const [
            DropdownMenuItem(value: 'all', child: Text('Everyone')),
            DropdownMenuItem(value: 'new_customers', child: Text('New customers only')),
          ],
          onChanged: (v) => setState(() => _eligibility = v!),
        ),
        ListTile(contentPadding: EdgeInsets.zero, title: const Text('Starts'), subtitle: Text(_start), trailing: const Icon(Icons.edit_calendar), onTap: () async {
          final d = await _date(_start);
          if (d != null) setState(() => _start = d);
        }),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Ends'),
          subtitle: Text(_end ?? 'No end date'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (_end != null) IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _end = null)),
            const Icon(Icons.edit_calendar),
          ]),
          onTap: () async {
            final d = await _date(_end ?? _start);
            if (d != null) setState(() => _end = d);
          },
        ),
      ]),
    );
  }
}
