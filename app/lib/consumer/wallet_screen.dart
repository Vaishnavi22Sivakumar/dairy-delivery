import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'payment_status_screen.dart';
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
    'cash': Icons.payments_outlined,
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
        return ListView(padding: safePad(context), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Text('Wallet', style: Brand.display(28)),
          ),
          FadeIn(
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(20),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Brand.blue, Brand.ink]),
                borderRadius: BorderRadius.circular(26),
                boxShadow: const [BoxShadow(color: Color(0x40283593), blurRadius: 30, offset: Offset(0, 14))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('BALANCE', style: TextStyle(color: Color(0xB3FFFFFF), fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: .8)),
                const SizedBox(height: 4),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: (w['balance'] as num).toDouble()),
                  duration: const Duration(milliseconds: 1100),
                  curve: Brand.ease,
                  builder: (_, v, _) => Text(rupees(v.round(), decimals: true), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 38)),
                ),
                Text(w['daysCovered'] != null ? 'Covers about ${w['daysCovered']} days of your deliveries' : 'Deliveries are paid from here, only when delivered',
                    style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13)),
                const SizedBox(height: 16),
                Row(children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Brand.ink),
                    icon: const Icon(Icons.add),
                    label: const Text('Recharge'),
                    onPressed: () async {
                      if (await _recharge(context)) reload();
                    },
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0x66FFFFFF), width: 1.5)),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StatementScreen())),
                    child: const Text('Statement'),
                  ),
                ]),
              ]),
            ),
          ),
          if (w['warning'] != null) Notice(w['warning'] as String, color: Colors.red, icon: Icons.warning_amber),
          if (offers.isNotEmpty) const Section('Offers for you'),
          for (final o in offers)
            PaperCard(
              color: Brand.greenBg,
              child: Row(children: [
                const Icon(Icons.local_offer, color: Brand.green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(o['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
                    Text(o['description'] as String, style: const TextStyle(color: Brand.ink2, fontSize: 12.5)),
                  ]),
                ),
              ]),
            ),
          const Section('Transactions'),
          if (txs.isEmpty)
            const EmptyState(
              compact: true,
              art: EmptyArt.wallet,
              title: 'No transactions yet',
              message: 'Recharge once and every delivery is paid automatically. We remind you 2 days before you run low.',
            ),
          for (final t in txs)
            ListTile(
              leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: (t['amount'] as num) > 0 ? Brand.greenBg : Brand.cream2, borderRadius: BorderRadius.circular(12)), child: Icon(_icons[t['type']] ?? Icons.receipt_long, size: 20, color: (t['amount'] as num) > 0 ? Brand.green : Brand.ink2)),
              title: Text(t['description'] as String),
              subtitle: Text([
                '${prettyDate(istDate(DateTime.parse(t['created_at'] as String)))} ${istTime(t['created_at'] as String)}',
                if ((t['meta'] as Map?)?['discount'] != null && ((t['meta'] as Map)['discount'] as num) > 0)
                  'Offer saved you ${rupees((t['meta'] as Map)['discount'] as num)}',
              ].join(' · ')),
              trailing: Text(
                '${(t['amount'] as num) > 0 ? '+' : '−'}${rupees((t['amount'] as num).abs(), decimals: true)}',
                style: TextStyle(fontWeight: FontWeight.bold, color: (t['amount'] as num) > 0 ? Brand.green : null),
              ),
            ),
          const SizedBox(height: 24),
        ]);
      },
    );
  }

  /// Recharge: pick amount -> server preview shows bonus -> server creates the
  /// order -> Razorpay Checkout -> payment status screen, which asks the server
  /// for the real result (the server asks Razorpay). Whatever Checkout says,
  /// success, failure, back press, the app only shows what the server decides.
  Future<bool> _recharge(BuildContext context) async {
    if (_recharging) return false; // double tap: one order at a time
    _recharging = true;
    try {
      return await _rechargeFlow(context);
    } finally {
      _recharging = false;
    }
  }

  Future<bool> _rechargeFlow(BuildContext context) async {
    final amountRupees = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const SafeArea(top: false, child: _RechargeSheet()),
    );
    if (amountRupees == null || !context.mounted) return false;
    final api = Api.instance;
    if (!RazorpayPayment.supported) {
      toast(context, 'Recharge works in the Android app.', error: true);
      return false;
    }
    final order = await guard(context, () => api.post('/payments/recharge/order', {'amount': amountRupees * 100}));
    if (order == null || !context.mounted) return false;
    final orderId = order['orderId'] as String;
    // Remember it first: if the app is killed during Checkout, the next launch
    // opens the status screen for this order.
    await PendingPayment.save(orderId);
    final outcome = await RazorpayPayment.pay(
      keyId: order['keyId'] as String,
      orderId: orderId,
      amount: order['amount'] as int,
      phone: '${api.user?['phone'] ?? ''}',
    );
    if (!context.mounted) return false;
    return PendingPayment.open(context, orderId: orderId, checkoutSuccess: outcome.successPayload);
  }
}

bool _recharging = false;

class _RechargeSheet extends StatefulWidget {
  const _RechargeSheet();
  @override
  State<_RechargeSheet> createState() => _RechargeSheetState();
}

class _RechargeSheetState extends State<_RechargeSheet> {
  int _amount = 1000;
  Map? _preview;
  bool _picked = false;
  Map? _upsell; // what a ₹2,000 recharge would earn, from the server
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadPreview();
    _loadUpsell();
  }

  // Only advertise a bonus the server says this customer can still get
  // (the offer may be switched off or already used).
  Future<void> _loadUpsell() async {
    try {
      final p = await Api.instance.get('/payments/recharge/preview?amount=200000');
      if (mounted) setState(() => _upsell = p as Map);
    } on ApiException {
      // no hint
    }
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
          else if (((_upsell?['bonus'] ?? 0) as num) > 0 && _amount < 2000)
            Notice('${_upsell!['offer']['name']}: recharge ${rupees(200000)} or more to get ${rupees(_upsell!['bonus'] as num)} extra.', color: Colors.blue),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _picked
                ? null
                : () {
                    _picked = true; // a double tap can't start two payments
                    Navigator.pop(context, _amount);
                  },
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
