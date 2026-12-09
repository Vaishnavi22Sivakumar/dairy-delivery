import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// What Razorpay Checkout said when it closed. This is only a hint for the
/// UI: the server decides whether money was received by asking Razorpay.
class CheckoutOutcome {
  CheckoutOutcome.success(this.successPayload)
      : cancelled = false,
        message = null;
  CheckoutOutcome.closed({required this.cancelled, this.message}) : successPayload = null;

  /// order id, payment id and signature, sent to the server to verify.
  final Map<String, String>? successPayload;

  /// The user backed out of Checkout (back press or closing the sheet).
  final bool cancelled;
  final String? message;
}

/// Opens Razorpay Checkout (test mode). Android/iOS only. Never throws: every
/// way Checkout can close comes back as a [CheckoutOutcome].
class RazorpayPayment {
  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static Future<CheckoutOutcome> pay({
    required String keyId,
    required String orderId,
    required int amount,
    required String phone,
  }) {
    final completer = Completer<CheckoutOutcome>();
    final rp = Razorpay();
    void finish(CheckoutOutcome o) {
      if (!completer.isCompleted) completer.complete(o);
      rp.clear();
    }

    rp.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
      finish(CheckoutOutcome.success({
        'razorpay_order_id': r.orderId ?? orderId,
        'razorpay_payment_id': r.paymentId ?? '',
        'razorpay_signature': r.signature ?? '',
      }));
    });
    rp.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      finish(CheckoutOutcome.closed(cancelled: r.code == Razorpay.PAYMENT_CANCELLED, message: r.message));
    });
    rp.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse r) {
      finish(CheckoutOutcome.closed(cancelled: false, message: 'Opened ${r.walletName ?? 'an external wallet'}'));
    });
    try {
      rp.open({
        'key': keyId, // public key id only; the secret never leaves the server
        'order_id': orderId,
        'amount': amount,
        'currency': 'INR',
        'name': 'Worli Dairy',
        'description': 'Wallet recharge',
        'prefill': {'contact': phone},
        'method': {'upi': true, 'card': true, 'netbanking': true, 'wallet': false},
        'timeout': 600, // seconds; the server expires an unpaid order after this
        'retry': {'enabled': true, 'max_count': 3},
      });
    } catch (e) {
      finish(CheckoutOutcome.closed(cancelled: false, message: 'Could not open checkout: $e'));
    }
    return completer.future;
  }
}
