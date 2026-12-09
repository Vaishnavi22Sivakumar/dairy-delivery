import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

/// The order the app last sent to Razorpay, kept on the device until the user
/// has seen its final result. Lets the status screen open on launch at once,
/// even before (or without) a network round trip.
class PendingPayment {
  static const _key = 'pending_payment_order';

  static Future<void> save(String orderId) async => (await SharedPreferences.getInstance()).setString(_key, orderId);
  static Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);
  static Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);

  static bool _open = false;

  /// On launch: if a payment's result hasn't been shown yet (app was killed
  /// mid-payment, or a late webhook changed it), open the status screen first.
  static Future<void> resumeIfAny(BuildContext context) async {
    if (_open) return;
    var orderId = await read();
    if (orderId == null) {
      try {
        final r = await Api.instance.get('/payments/recharge/pending') as Map;
        orderId = (r['payment'] as Map?)?['orderId'] as String?;
      } on ApiException {
        return; // offline: nothing known locally, try again next launch
      }
    }
    if (orderId == null || !context.mounted || _open) return;
    await open(context, orderId: orderId, resumed: true);
  }

  /// Push the status screen. Returns true if the payment succeeded.
  static Future<bool> open(BuildContext context, {required String orderId, Map<String, String>? checkoutSuccess, bool resumed = false}) async {
    _open = true;
    try {
      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PaymentStatusScreen(orderId: orderId, checkoutSuccess: checkoutSuccess, resumed: resumed),
      ));
      return ok ?? false;
    } finally {
      _open = false;
    }
  }
}

enum _Phase { checking, pending, success, failed }

/// Shows the real status of one recharge, as decided by the server after it
/// asks Razorpay. Polls while pending; never trusts what Checkout said.
class PaymentStatusScreen extends StatefulWidget {
  const PaymentStatusScreen({super.key, required this.orderId, this.checkoutSuccess, this.resumed = false});
  final String orderId;

  /// Present when Checkout reported success: sent to the server to verify.
  final Map<String, String>? checkoutSuccess;

  /// Opened on app launch for a payment left unfinished.
  final bool resumed;

  @override
  State<PaymentStatusScreen> createState() => _PaymentStatusScreenState();
}

class _PaymentStatusScreenState extends State<PaymentStatusScreen> {
  _Phase _phase = _Phase.checking;
  Map? _status;
  bool _offline = false;
  int _polls = 0;
  Timer? _timer;
  bool _verified = false;
  bool _closing = false;

  // Poll quickly at first, then back off. After ~2 minutes of pending the
  // screen says so plainly and lets the user leave; it keeps checking.
  static const _delays = [2, 2, 3, 3, 5, 5, 8, 8, 10];
  static const _slowAfterPolls = 18;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    _timer?.cancel();
    try {
      Map r;
      if (widget.checkoutSuccess != null && !_verified) {
        try {
          r = await Api.instance.post('/payments/recharge/verify', widget.checkoutSuccess) as Map;
        } on ApiException catch (e) {
          // A bad signature says nothing about the real payment: just ask for the status.
          if (e.isNetwork) rethrow;
          r = await Api.instance.get('/payments/recharge/${widget.orderId}/status') as Map;
        }
        _verified = true;
      } else {
        r = await Api.instance.get('/payments/recharge/${widget.orderId}/status') as Map;
      }
      if (!mounted) return;
      final s = r['status'] as String?;
      setState(() {
        _status = r;
        _offline = r['gatewayUnreachable'] == true;
        _phase = s == 'success' ? _Phase.success : s == 'failed' ? _Phase.failed : _Phase.pending;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'not_found') {
        // Not this user's order (e.g. signed in as someone else): forget it.
        await PendingPayment.clear();
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      setState(() {
        _offline = true;
        if (_phase == _Phase.checking) _phase = _Phase.pending;
      });
    }
    if (_phase == _Phase.pending && mounted) {
      final d = _delays[_polls < _delays.length ? _polls : _delays.length - 1];
      _polls++;
      _timer = Timer(Duration(seconds: d), _check);
    }
  }

  /// Final result seen: tell the server so it isn't shown again on launch.
  Future<void> _done() async {
    if (_closing) return;
    _closing = true;
    try {
      await Api.instance.post('/payments/recharge/${widget.orderId}/ack');
    } on ApiException {
      // Offline: the screen just shows once more on the next launch.
    }
    await PendingPayment.clear();
    if (mounted) Navigator.of(context).pop(_phase == _Phase.success);
  }

  /// Leave while still pending. The server keeps settling it (webhook), and
  /// the screen comes back on the next launch until there is a result.
  void _leave() {
    _timer?.cancel();
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final finished = _phase == _Phase.success || _phase == _Phase.failed;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        finished ? _done() : _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Payment status'),
          automaticallyImplyLeading: false,
          actions: [IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: finished ? _done : _leave)],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: safePad(context, const EdgeInsets.fromLTRB(24, 32, 24, 24)),
            children: [
              if (widget.resumed && !finished)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: Notice('You left the app during a payment. Checking what happened with it.', color: Colors.blue, icon: Icons.history, margin: EdgeInsets.zero),
                ),
              _hero(context),
              const SizedBox(height: 24),
              ..._details(context),
              const SizedBox(height: 24),
              ..._actions(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hero(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final amount = (_status?['amount'] as num?) ?? 0;
    final (icon, color, title, sub) = switch (_phase) {
      _Phase.checking => (null, Colors.indigo, 'Checking your payment', 'Confirming with Razorpay. This takes a few seconds.'),
      _Phase.pending => (
          null,
          Colors.orange,
          _polls >= _slowAfterPolls ? 'Still waiting for your bank' : 'Payment processing',
          _offline
              ? 'We can\'t reach the server right now. We\'ll keep trying. Don\'t pay again.'
              : _polls >= _slowAfterPolls
                  ? 'Your bank hasn\'t confirmed yet. You can close this screen. If the money is taken, your wallet is credited automatically.'
                  : 'Please don\'t pay again. If you approved it in your UPI app, it will show here shortly.'
        ),
      _Phase.success => (Icons.check_circle, Colors.green, 'Payment successful', '${rupees(amount)} added to your wallet'),
      _Phase.failed => (
          _status?['detail'] == 'cancelled' ? Icons.cancel : Icons.error,
          _status?['detail'] == 'cancelled' ? Colors.grey : Colors.red,
          switch (_status?['detail']) {
            'cancelled' => 'Payment cancelled',
            'expired' => 'Payment not completed',
            _ => 'Payment failed',
          },
          (_status?['reason'] as String?) ?? 'No money was taken from your account.'
        ),
    };
    return Column(children: [
      SizedBox(
        height: 96,
        width: 96,
        child: icon == null
            ? Padding(padding: const EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 6, color: color))
            : Icon(icon, size: 96, color: color),
      ),
      const SizedBox(height: 16),
      Text(title, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
      const SizedBox(height: 8),
      Text(sub, style: t.bodyLarge?.copyWith(color: Colors.grey.shade700), textAlign: TextAlign.center),
    ]);
  }

  List<Widget> _details(BuildContext context) {
    final s = _status;
    if (s == null) return const [];
    final bonus = (s['bonus'] as num?) ?? 0;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(color: Colors.grey.shade700))),
            Flexible(child: Text(v, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w500))),
          ]),
        );
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(children: [
            row('Amount', rupees(s['amount'] as num, decimals: true)),
            if (bonus > 0) row('Offer bonus', '+ ${rupees(bonus, decimals: true)}'),
            if (s['balance'] != null && _phase == _Phase.success) row('Wallet balance', rupees(s['balance'] as num, decimals: true)),
            row('Order', s['orderId'] as String),
            if (s['paymentId'] != null) row('Payment', s['paymentId'] as String),
            if (s['method'] != null) row('Method', (s['method'] as String).toUpperCase()),
          ]),
        ),
      ),
      if (_phase == _Phase.failed && s['detail'] != 'cancelled')
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Notice('If money was deducted, it is either credited to your wallet automatically once Razorpay confirms it, or refunded by your bank.',
              color: Colors.blue, icon: Icons.info_outline, margin: EdgeInsets.zero),
        ),
    ];
  }

  List<Widget> _actions(BuildContext context) {
    switch (_phase) {
      case _Phase.success:
      case _Phase.failed:
        return [
          FilledButton(
            onPressed: _done,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: Text(_phase == _Phase.success ? 'Done' : 'Back to wallet'),
          ),
        ];
      case _Phase.checking:
        return const [];
      case _Phase.pending:
        return [
          OutlinedButton.icon(
            onPressed: _check,
            icon: const Icon(Icons.refresh),
            label: const Text('Check again'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
          if (_polls >= _slowAfterPolls || _offline) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: _leave, child: const Text('Close and check later')),
          ],
        ];
    }
  }
}
