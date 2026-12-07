import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Milliseconds since the phone booted (Android SystemClock.elapsedRealtime).
/// Unaffected by the user changing the date or time. Falls back to the wall
/// clock on platforms without the channel (web), which the server treats with
/// the same lockout rule anyway.
class MonotonicClock {
  static const _channel = MethodChannel('dairy/clock');

  static Future<int> nowMs() async {
    if (!kIsWeb) {
      try {
        final v = await _channel.invokeMethod<int>('elapsedRealtime');
        if (v != null) return v;
      } catch (_) {}
    }
    return DateTime.now().millisecondsSinceEpoch;
  }
}
