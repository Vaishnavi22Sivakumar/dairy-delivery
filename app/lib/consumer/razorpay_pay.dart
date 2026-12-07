import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// Opens Razorpay Checkout (test mode) and completes with the payment
/// details the server needs to verify the signature. Android/iOS only.
class RazorpayPayment {
  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static Future<Map<String, String>> pay({
    required String keyId,
    required String orderId,
    required int amount,
    required String phone,
  }) {
    final completer = Completer<Map<String, String>>();
    final rp = Razorpay();
    rp.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
      completer.complete({
        'razorpay_order_id': r.orderId ?? orderId,
        'razorpay_payment_id': r.paymentId ?? '',
        'razorpay_signature': r.signature ?? '',
      });
      rp.clear();
    });
    rp.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      completer.completeError(r.message ?? 'Payment cancelled');
      rp.clear();
    });
    rp.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse r) {});
    rp.open({
      'key': keyId, // public key id only; the secret never leaves the server
      'order_id': orderId,
      'amount': amount,
      'currency': 'INR',
      'name': 'Fresh Dairy',
      'description': 'Wallet recharge',
      'prefill': {'contact': phone},
      'method': {'upi': true, 'card': true, 'netbanking': false, 'wallet': false},
    });
    return completer.future;
  }
}
