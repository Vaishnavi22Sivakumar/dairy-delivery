import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import 'clock.dart';

/// Offline-first store for the rider's day.
///
/// * The route is cached on the phone, so it opens with no network.
/// * Every tap becomes an action with a UUID and is saved to the queue
///   BEFORE we try to send it. It is applied to the local route at once.
/// * flush() sends the whole queue to POST /rider/sync. The server applies each
///   UUID at most once and returns the same result for replays, so sending
///   the same action twice (lost response, app killed mid-sync) is harmless.
/// * An action leaves the queue only after the server has answered for it.
/// * Each action carries `age_ms` = how long ago the tap happened by the
///   monotonic clock, so the server can judge it against the 7 AM lockout
///   without trusting the phone's clock.
class RiderStore extends ChangeNotifier {
  RiderStore._();
  static final RiderStore instance = RiderStore._();

  static const _routeKey = 'rider_route';
  static const _queueKey = 'rider_queue';
  static const _bootKey = 'rider_boot_marker';

  Map<String, dynamic>? route;
  List<Map<String, dynamic>> queue = [];
  bool syncing = false;
  bool online = true;
  String? lastError;
  DateTime? lastSync;

  /// Server time minus phone time, measured on the last successful fetch.
  Duration serverOffset = Duration.zero;

  /// Messages for actions the server refused (e.g. after lockout).
  final List<String> rejections = [];

  StreamSubscription? _conn;
  Timer? _timer;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final r = prefs.getString(_routeKey);
    if (r != null) route = jsonDecode(r) as Map<String, dynamic>;
    queue = (jsonDecode(prefs.getString(_queueKey) ?? '[]') as List).cast<Map<String, dynamic>>();
    notifyListeners();

    _conn ??= Connectivity().onConnectivityChanged.listen((results) {
      online = !results.contains(ConnectivityResult.none);
      notifyListeners();
      if (online) flush();
    });
    _timer ??= Timer.periodic(const Duration(seconds: 20), (_) => flush());
    await refresh();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    if (route != null) await prefs.setString(_routeKey, jsonEncode(route));
    await prefs.setString(_queueKey, jsonEncode(queue));
  }

  /// Send anything queued, then download the latest route.
  Future<void> refresh() async {
    await flush();
    try {
      final fresh = (await Api.instance.get('/rider/route')) as Map<String, dynamic>;
      serverOffset = DateTime.parse(fresh['serverTime'] as String).difference(DateTime.now());
      // Keep showing local, not-yet-synced taps on top of the server copy.
      route = fresh;
      _applyQueueLocally();
      online = true;
      lastError = null;
      lastSync = DateTime.now();
      await _save();
    } on ApiException catch (e) {
      online = !e.isNetwork ? online : false;
      lastError = e.message;
    }
    notifyListeners();
  }

  /// The best guess of server time, for showing the lockout countdown.
  DateTime get serverNow => DateTime.now().add(serverOffset);

  bool get isLockedOut {
    final at = route?['lockoutAt'] as String?;
    return at != null && !serverNow.isBefore(DateTime.parse(at));
  }

  /// Cash collected on this phone today, including taps not yet synced.
  int get cashToday => stops.fold(0, (m, s) => m + ((s['cash_collected'] as num?)?.toInt() ?? 0));

  List<Map<String, dynamic>> get stops => ((route?['stops'] as List?) ?? []).cast<Map<String, dynamic>>();

  /// Record a tap. Works fully offline.
  Future<void> mark({
    required int deliveryId,
    required String type,
    String? reason,
    double? lat,
    double? lng,
    int bottles = 0,
    int cashPaise = 0,
  }) async {
    final action = <String, dynamic>{
      'client_action_id': const Uuid().v4(),
      'delivery_id': deliveryId,
      'type': type,
      if (reason != null) 'reason': reason,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      'bottles_collected': bottles,
      // Cash on delivery. Part of the same action, so it rides the same UUID:
      // the server records it once however many times the queue is replayed.
      if (cashPaise > 0) 'cash_collected': cashPaise,
      'device_time': DateTime.now().toUtc().toIso8601String(),
      // Monotonic timestamp of the tap; converted to age_ms when sent.
      '_tap_mono': await MonotonicClock.nowMs(),
    };
    queue.add(action);
    _applyQueueLocally();
    await _save(); // persisted before any network call
    notifyListeners();
    unawaited(flush());
  }

  void _applyQueueLocally() {
    for (final a in queue) {
      final s = stops.where((s) => s['id'] == a['delivery_id']).firstOrNull;
      if (s == null) continue;
      s['status'] = a['type'];
      s['reason'] = a['reason'];
      if (a['cash_collected'] is int && (s['cash_collected'] ?? 0) == 0) s['cash_collected'] = a['cash_collected'];
      s['_unsynced'] = true;
    }
  }

  Future<void> flush() async {
    if (syncing || queue.isEmpty) return;
    syncing = true;
    notifyListeners();
    try {
      final now = await MonotonicClock.nowMs();
      final wallNow = DateTime.now();
      final batch = queue.map((a) {
        final tap = a['_tap_mono'] as int;
        // If the phone rebooted, the monotonic clock restarted; fall back to wall clock difference.
        var age = now - tap;
        if (age < 0) age = wallNow.difference(DateTime.parse(a['device_time'] as String)).inMilliseconds;
        final out = Map<String, dynamic>.from(a)..remove('_tap_mono');
        out['age_ms'] = age.clamp(0, 24 * 3600 * 1000);
        return out;
      }).toList();

      final res = (await Api.instance.post('/rider/sync', {'actions': batch})) as Map;
      final results = (res['results'] as List).cast<Map>();
      final answered = <String>{};
      for (final r in results) {
        final id = r['client_action_id'] as String?;
        if (id == null) continue;
        answered.add(id);
        if (r['ok'] != true) {
          final stop = stops.where((s) => s['id'] == r['delivery_id']).firstOrNull;
          rejections.add('${stop?['customer_name'] ?? 'Stop'}: ${r['message']}');
        }
      }
      queue.removeWhere((a) => answered.contains(a['client_action_id']));
      online = true;
      lastSync = DateTime.now();
      lastError = null;
      await _save();
      syncing = false;
      // Pull the server's truth (statuses, sweep after lockout).
      if (queue.isEmpty) await refresh();
    } on ApiException catch (e) {
      online = !e.isNetwork;
      lastError = e.message;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  Future<void> saveOrder(List<int> ids) async {
    final byId = {for (final s in stops) s['id']: s};
    route!['stops'] = [for (final id in ids) byId[id]];
    await _save();
    notifyListeners();
    try {
      await Api.instance.put('/rider/route/order', {'delivery_ids': ids});
    } on ApiException catch (_) {
      // Order is a convenience; it stays on the phone if offline.
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_routeKey);
    await prefs.remove(_bootKey);
    route = null;
    notifyListeners();
  }
}
