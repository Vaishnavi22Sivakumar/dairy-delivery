import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'admin_table.dart';

class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});
  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  String _subs(Map c) => (c['subscriptions'] as List)
      .cast<Map>()
      .map((s) => '${s['quantity']}× ${s['product']} ${s['unit']} (${s['frequency'] == 'weekdays' ? (s['weekdays'] as List).map((d) => weekdayNames[d as int]).join('/') : s['frequency']})')
      .join(', ');

  @override
  Widget build(BuildContext context) {
    return Loader<List>(
      load: () async => (await Api.instance.get('/admin/customers')) as List,
      builder: (context, list, reload) {
        final customers = list.cast<Map>();
        num bal(Map c) => c['wallet_balance'] as num;
        final low = customers.where((c) => bal(c) < 10000).length;
        final float = customers.fold<num>(0, (a, c) => a + bal(c));
        final active = customers.where((c) => (c['subscriptions'] as List).isNotEmpty).length;
        return AdminTable(
          title: 'Customers',
          subtitle: '${customers.length} customers · $active with an active plan',
          searchHint: 'Search name, phone, address or rider',
          rows: customers,
          header: TileGrid(children: [
            Kpi(label: 'Customers', value: customers.length, icon: Icons.people_outline, note: '$active on a plan'),
            Kpi(label: 'Wallet float', value: float, icon: Icons.account_balance_wallet_outlined, note: 'Held across all wallets'),
            Kpi(label: 'Low balance (< ₹100)', value: low, icon: Icons.warning_amber, note: low == 0 ? 'All good' : 'Needs a reminder', noteColor: low == 0 ? Brand.green : Brand.red),
          ]),
          filters: [
            ('Low balance', (c) => bal(c) < 10000),
            ('No plan', (c) => (c['subscriptions'] as List).isEmpty),
            ('No rider', (c) => c['rider_name'] == null),
            ('Cash on delivery', (c) => c['payment_mode'] == 'cod'),
          ],
          columns: [
            AdminColumn('Customer', (c) => '${c['name']}', flex: 3, cell: (c) => Row(children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Brand.sky, borderRadius: BorderRadius.circular(10)),
                    child: Text('${c['name']}'.isEmpty ? '?' : '${c['name']}'.split(' ').map((w) => w.isEmpty ? '' : w[0]).take(2).join(),
                        style: const TextStyle(color: Brand.blue, fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${c['name']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                ])),
            AdminColumn('Phone', (c) => '+91 ${c['phone']}', flex: 2),
            AdminColumn('Plan', (c) => _subs(c).isEmpty ? 'No active plan' : _subs(c), flex: 4),
            AdminColumn('Rider · stop', (c) => '${c['rider_name'] ?? 'Unassigned'}${c['route_order'] != null ? ' · ${c['route_order']}' : ''}', flex: 2),
            AdminColumn('Address', (c) => '${c['address'] ?? ''}', flex: 3),
            AdminColumn('Pays by', (c) => c['payment_mode'] == 'cod' ? 'Cash on delivery' : 'Wallet', flex: 2,
                cell: (c) => c['payment_mode'] == 'cod'
                    ? const StatusPill('Cash on delivery', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.payments_outlined)
                    : const StatusPill('Wallet', fg: Brand.blue, bg: Brand.sky, icon: Icons.account_balance_wallet_outlined)),
            AdminColumn('Wallet', (c) => rupees(bal(c), decimals: true), numeric: true, sortKey: (c) => bal(c), flex: 2,
                cell: (c) => Text(rupees(bal(c), decimals: true), style: TextStyle(fontWeight: FontWeight.w800, color: bal(c) < 10000 ? Brand.red : Brand.ink))),
          ],
          onRowTap: (c) async {
            await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => SafeArea(top: false, child: _WalletSheet(customer: c)),
            );
            reload();
          },
        );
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
  late String _mode = '${widget.customer['payment_mode'] ?? 'wallet'}';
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

  Future<void> _setMode(String mode) async {
    setState(() => _busy = true);
    final r = await guard(context, () => Api.instance.put('/admin/customers/${widget.customer['id']}/payment-mode', {'payment_mode': mode}));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r != null) _mode = mode;
    });
    if (r != null) toast(context, mode == 'cod' ? 'Switched to cash on delivery from the next order' : 'Switched to prepaid wallet');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${widget.customer['name']} · wallet', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        Row(children: [
          const Expanded(child: Text('Pays by', style: TextStyle(fontWeight: FontWeight.w700))),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'wallet', label: Text('Wallet'), icon: Icon(Icons.account_balance_wallet_outlined)),
              ButtonSegment(value: 'cod', label: Text('Cash'), icon: Icon(Icons.payments_outlined)),
            ],
            selected: {_mode},
            onSelectionChanged: _busy ? null : (s) => _setMode(s.first),
          ),
        ]),
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 8),
          child: Text('Cash customers are not skipped for low balance; the rider collects cash and the wallet shows what is due.',
              style: TextStyle(color: Brand.muted, fontSize: 12)),
        ),
        const Divider(),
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
            builder: (context, txs, _) => ListView(padding: safePad(context), children: [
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
