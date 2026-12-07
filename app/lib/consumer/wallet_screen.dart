import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';
import 'razorpay_pay.dart';
import 'statement_screen.dart';

class WalletScreen extends StatelessWidget {
  const WalletScreen({super.key});

  static const _icons = {
    'recharge': Icons.add_card,
    'delivery': Icons.local_shipping,
    'offer_bonus': Icons.card_giftcard,
    'reward': Icons.emoji_events,
    'admin_credit': Icons.support_agent,
    'admin_debit': Icons.support_agent,
    'refund': Icons.undo,
  };

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async {
        final r = await Future.wait([Api.instance.get('/me/wallet'), Api.instance.get('/me/offers')]);
        return {...(r[0] as Map), 'offers': r[1]};
      },
      builder: (context, w, reload) {
        final txs = (w['transactions'] as List).cast<Map>();
        final offers = (w['offers'] as List).cast<Map>();
        return ListView(children: [
          Card(
            margin: const EdgeInsets.all(16),
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Wallet balance'),
                Text(rupees(w['balance'] as num, decimals: true), style: Theme.of(context).textTheme.displaySmall),
                if (w['daysCovered'] != null) Text('Covers about ${w['daysCovered']} days of your deliveries'),
                const SizedBox(height: 12),
                Row(children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Recharge'),
                    onPressed: () async {
                      if (await _recharge(context)) reload();
                    },
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StatementScreen())),
                    child: const Text('Monthly statement'),
                  ),
                ]),
              ]),
            ),
          ),
          if (w['warning'] != null) Notice(w['warning'] as String, color: Colors.red, icon: Icons.warning_amber),
          if (offers.isNotEmpty) const Section('Offers for you'),
          for (final o in offers)
            ListTile(
              leading: const Icon(Icons.local_offer, color: Colors.green),
              title: Text(o['name'] as String),
              subtitle: Text(o['description'] as String),
            ),
          const Section('Transactions'),
          for (final t in txs)
            ListTile(
              leading: Icon(_icons[t['type']] ?? Icons.receipt_long),
              title: Text(t['description'] as String),
              subtitle: Text([
                '${prettyDate(istDate(DateTime.parse(t['created_at'] as String)))} ${istTime(t['created_at'] as String)}',
                if ((t['meta'] as Map?)?['discount'] != null && ((t['meta'] as Map)['discount'] as num) > 0)
                  'Offer saved you ${rupees((t['meta'] as Map)['discount'] as num)}',
              ].join(' · ')),
              trailing: Text(
                '${(t['amount'] as num) > 0 ? '+' : '−'}${rupees((t['amount'] as num).abs(), decimals: true)}',
                style: TextStyle(fontWeight: FontWeight.bold, color: (t['amount'] as num) > 0 ? Colors.green.shade700 : null),
              ),
            ),
          const SizedBox(height: 24),
        ]);
      },
    );
  }

  /// Recharge: pick amount -> server preview shows bonus -> Razorpay -> server verifies -> credited.
  Future<bool> _recharge(BuildContext context) async {
    final amountRupees = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _RechargeSheet(),
    );
    if (amountRupees == null || !context.mounted) return false;
    final api = Api.instance;
    if (!RazorpayPayment.supported) {
      toast(context, 'Recharge works in the Android app.', error: true);
      return false;
    }
    final order = await guard(context, () => api.post('/payments/recharge/order', {'amount': amountRupees * 100}));
    if (order == null || !context.mounted) return false;
    try {
      final paid = await RazorpayPayment.pay(
        keyId: order['keyId'] as String,
        orderId: order['orderId'] as String,
        amount: order['amount'] as int,
        phone: '${api.user?['phone'] ?? ''}',
      );
      if (!context.mounted) return false;
      final r = await guard(context, () => api.post('/payments/recharge/verify', paid));
      if (r == null || !context.mounted) return false;
      final bonus = (r['bonus'] ?? 0) as num;
      toast(context, 'Recharged ${rupees(amountRupees * 100)}${bonus > 0 ? ' + ${rupees(bonus)} bonus 🎉' : ''}');
      return true;
    } catch (e) {
      if (context.mounted) toast(context, 'Payment not completed: $e', error: true);
      return false;
    }
  }
}

class _RechargeSheet extends StatefulWidget {
  const _RechargeSheet();
  @override
  State<_RechargeSheet> createState() => _RechargeSheetState();
}

class _RechargeSheetState extends State<_RechargeSheet> {
  int _amount = 1000;
  Map? _preview;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  // The saving is computed by the server and shown before payment.
  Future<void> _loadPreview() async {
    setState(() => _loading = true);
    try {
      final p = await Api.instance.get('/payments/recharge/preview?amount=${_amount * 100}');
      if (mounted) setState(() => _preview = p as Map);
    } on ApiException {
      if (mounted) setState(() => _preview = null);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bonus = (_preview?['bonus'] ?? 0) as num;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Recharge wallet', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            for (final a in const [500, 1000, 2000, 5000])
              ChoiceChip(
                label: Text(rupees(a * 100)),
                selected: _amount == a,
                onSelected: (_) {
                  setState(() => _amount = a);
                  _loadPreview();
                },
              ),
          ]),
          const SizedBox(height: 12),
          if (_loading)
            const LinearProgressIndicator()
          else if (bonus > 0)
            Notice('${_preview!['offer']['name']}: you get ${rupees(_preview!['youGet'] as num)} for ${rupees(_amount * 100)}',
                color: Colors.green, icon: Icons.card_giftcard)
          else
            const Notice('Recharge ₹2,000 or more to get ₹100 bonus credit (once).', color: Colors.blue),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.pop(context, _amount),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: Text('Pay ${rupees(_amount * 100)} with UPI or card'),
          ),
          const SizedBox(height: 4),
          const Text('Razorpay test mode. No real money is charged.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }
}
