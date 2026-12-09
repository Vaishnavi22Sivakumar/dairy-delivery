// The payment status screen shows only what the server says, whatever
// Checkout reported. The backend is replaced with a fake HTTP client.
import 'dart:convert';

import 'package:dairy_app/consumer/payment_status_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> status(String state, String detail, {String? reason}) => {
      'orderId': 'order_TEST000001',
      'status': state,
      'detail': detail,
      'amount': 50000,
      'bonus': 0,
      'balance': 114000,
      'paymentId': state == 'success' ? 'pay_TEST000001' : null,
      'method': state == 'success' ? 'upi' : null,
      'reason': reason,
      'gatewayUnreachable': false,
    };

Future<List<String>> pump(WidgetTester t, List<Map<String, dynamic>> responses, {Map<String, String>? checkoutSuccess}) async {
  SharedPreferences.setMockInitialValues({});
  final calls = <String>[];
  var i = 0;
  final client = MockClient((req) async {
    calls.add('${req.method} ${req.url.path}');
    if (req.url.path.endsWith('/ack')) return http.Response('{"ok":true}', 200);
    final body = responses[i < responses.length ? i : responses.length - 1];
    i++;
    return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
  });
  await http.runWithClient(() async {
    await t.pumpWidget(MaterialApp(home: PaymentStatusScreen(orderId: 'order_TEST000001', checkoutSuccess: checkoutSuccess)));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 3));
  }, () => client);
  return calls;
}

void main() {
  testWidgets('Checkout said success but the server says failed: shows failed', (t) async {
    final calls = await pump(t, [status('failed', 'failed', reason: 'Payment was declined by the bank')],
        checkoutSuccess: {'razorpay_order_id': 'order_TEST000001', 'razorpay_payment_id': 'pay_x', 'razorpay_signature': 'sig'});
    expect(calls.first, 'POST /payments/recharge/verify');
    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.text('Payment was declined by the bank'), findsOneWidget);
    expect(find.text('Payment successful'), findsNothing);
  });

  testWidgets('back press with no payment: cancelled', (t) async {
    await pump(t, [status('failed', 'cancelled', reason: 'Payment was cancelled. No money was taken.')]);
    expect(find.text('Payment cancelled'), findsOneWidget);
    expect(find.text('Payment successful'), findsNothing);
  });

  testWidgets('pending keeps polling and never shows success until the server does', (t) async {
    final calls = await pump(t, [status('pending', 'created'), status('pending', 'created'), status('success', 'paid')]);
    expect(calls.where((c) => c.endsWith('/status')).length, greaterThanOrEqualTo(3));
    expect(find.text('Payment successful'), findsOneWidget);
  });

  testWidgets('still pending: shows processing, not success', (t) async {
    await pump(t, [status('pending', 'created')]);
    expect(find.text('Payment processing'), findsOneWidget);
    expect(find.text('Payment successful'), findsNothing);
  });
}
