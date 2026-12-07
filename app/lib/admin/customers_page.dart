import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  String _q = '';

  String _subs(Map c) => (c['subscriptions'] as List)
      .cast<Map>()
      .map((s) => '${s['quantity']}× ${s['product']} ${s['unit']} (${s['frequency'] == 'weekdays' ? (s['weekdays'] as List).map((d) => weekdayNames[d as int]).join('/') : s['frequency']})')
      .join(', ');

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      load: () async => (await Api.instance.get('/admin/customers')) as List,
      builder: (context, list, reload) {
        final customers = list.cast<Map>().where((c) => '${c['name']} ${c['phone']}'.toLowerCase().contains(_q.toLowerCase())).toList();
        return ListView(padding: const EdgeInsets.all(12), children: [
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search name or phone', border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 8),
          for (final c in customers)
            Card(
              child: ListTile(
                title: Text('${c['name']} · ${c['phone']}'),
                subtitle: Text('${_subs(c).isEmpty ? 'No active subscription' : _subs(c)}\n${c['rider_name'] ?? 'No rider'} · stop ${c['route_order']} · ${c['address']}'),
                isThreeLine: true,
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(rupees(c['wallet_balance'] as num, decimals: true), style: const TextStyle(fontWeight: FontWeight.bold)),
                  const Text('wallet', style: TextStyle(fontSize: 11)),
                ]),
                onTap: () async {
                  await showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => _WalletSheet(customer: c),
                  );
                  reload();
                },
              ),
            ),
        ]);
      },
    );
  }
}

/// Ledger + manual credit/debit with a required reason.
class _WalletSheet extends StatefulWidget {
  const _WalletSheet({required this.customer});
  final Map customer;
  @override
  State<_WalletSheet> createState() => _WalletSheetState();
}

class _WalletSheetState extends State<_WalletSheet> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  String _type = 'credit';
  // One id per form: a double tap on Save can't apply the adjustment twice.
  String _requestId = const Uuid().v4();
  bool _busy = false;
  final _ledgerKey = GlobalKey<LoaderState<List>>();

  Future<void> _submit() async {
    if (_reason.text.trim().length < 3) {
      toast(context, 'A reason is required', error: true);
      return;
    }
    setState(() => _busy = true);
    final r = await guard(context, () => Api.instance.post('/admin/customers/${widget.customer['id']}/wallet', {
          'type': _type,
          'amount': double.tryParse(_amount.text) ?? 0,
          'reason': _reason.text.trim(),
          'request_id': _requestId,
        }));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) {
      toast(context, r['applied'] == true ? 'Wallet updated' : 'Already applied');
      _amount.clear();
      _reason.clear();
      _requestId = const Uuid().v4();
      _ledgerKey.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${widget.customer['name']} · wallet', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'credit', label: Text('Credit')), ButtonSegment(value: 'debit', label: Text('Debit'))],
          selected: {_type},
          onSelectionChanged: (s) => setState(() => _type = s.first),
        ),
        const SizedBox(height: 8),
        TextField(controller: _amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (₹)', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Reason (required)', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        FilledButton(onPressed: _busy ? null : _submit, child: Text(_type == 'credit' ? 'Credit wallet' : 'Debit wallet')),
        const Section('Ledger'),
        Expanded(
          child: Loader<List>(
            key: _ledgerKey,
            load: () async => (await Api.instance.get('/admin/customers/${widget.customer['id']}/wallet')) as List,
            builder: (context, txs, _) => ListView(children: [
              for (final t in txs.cast<Map>())
                ListTile(
                  dense: true,
                  title: Text('${t['description']}'),
                  subtitle: Text('${prettyDate(istDate(DateTime.parse(t['created_at'] as String)))} · balance ${rupees(t['balance_after'] as num)}'),
                  trailing: Text('${(t['amount'] as num) > 0 ? '+' : '−'}${rupees((t['amount'] as num).abs(), decimals: true)}'),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}
