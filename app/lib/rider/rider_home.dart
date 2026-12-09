import 'dart:async';

import 'package:flutter/services.dart';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/api.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'offline_queue.dart';

/// Rider screen: built for one hand, in the dark, on weak network.
/// Large buttons, high contrast, and everything works offline.
class RiderHome extends StatefulWidget {
  const RiderHome({super.key, required this.onLogout});
  final VoidCallback onLogout;
  @override
  State<RiderHome> createState() => _RiderHomeState();
}

class _RiderHomeState extends State<RiderHome> {
  final store = RiderStore.instance;
  bool _reorder = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    store.addListener(_onStore);
    store.init();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    _tick?.cancel();
    super.dispose();
  }

  void _onStore() {
    if (!mounted) return;
    setState(() {});
    if (store.rejections.isNotEmpty) {
      final msg = store.rejections.join('\n');
      store.rejections.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => toast(context, msg, error: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final route = store.route;
    return Scaffold(
      body: route == null
          ? (store.lastError != null
              ? EmptyState(art: EmptyArt.offline, title: 'Route not loaded', message: store.lastError!, action: 'Try again', onAction: store.refresh)
              : const SkeletonList())
          : RefreshIndicator(
              color: Brand.ink,
              onRefresh: store.refresh,
              child: _reorder ? _reorderList() : _list(route),
            ),
    );
  }

  Widget _header(Map? route, Map<String, int> counts, int total) {
    final done = counts['delivered']! + counts['not_delivered']!;
    final name = '${Api.instance.user?['name'] ?? 'Rider'}'.split(' ').first;
    return Container(
      padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 12, 20),
      decoration: const BoxDecoration(color: Brand.ink, borderRadius: BorderRadius.vertical(bottom: Radius.circular(28))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(route == null ? "TODAY'S ROUTE" : 'ROUTE · ${prettyDate(route['date'] as String).toUpperCase()}',
                  style: const TextStyle(color: Color(0x99FFFFFF), fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: .6)),
              Text('Good morning, $name', style: Brand.display(24, color: Colors.white)),
            ]),
          ),
          IconButton(
            tooltip: 'Reorder stops',
            color: Colors.white,
            icon: Icon(_reorder ? Icons.check : Icons.swap_vert),
            onPressed: route == null ? null : () => setState(() => _reorder = !_reorder),
          ),
          IconButton(tooltip: 'Sync now', color: Colors.white, icon: const Icon(Icons.sync), onPressed: store.refresh),
          IconButton(tooltip: 'Sign out', color: Colors.white, icon: const Icon(Icons.logout), onPressed: _logout),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text('$done of $total stops done', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
          Text('${counts['pending']} to go · ${counts['not_delivered']} missed', style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 12.5)),
        ]),
        if (store.cashToday > 0) ...[
          const SizedBox(height: 6),
          Row(children: [
            const Icon(Icons.payments_outlined, color: Color(0xFF7FE0A8), size: 18),
            const SizedBox(width: 6),
            Text('Cash with you: ${rupees(store.cashToday, decimals: true)}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          ]),
        ],
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: total == 0 ? 0 : done / total),
            duration: const Duration(milliseconds: 900),
            curve: Brand.ease,
            builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 9, color: const Color(0xFF7FE0A8), backgroundColor: const Color(0x26FFFFFF)),
          ),
        ),
      ]),
    );
  }

  Future<void> _logout() async {
    if (store.queue.isNotEmpty) {
      final ok = await confirm(context, 'Unsynced deliveries',
          '${store.queue.length} action(s) are not synced yet. They stay on this phone and sync after you sign in again.', ok: 'Sign out');
      if (!ok) return;
    }
    await store.clear();
    widget.onLogout();
  }

  Widget _list(Map route) {
    final stops = store.stops;
    final counts = {
      for (final st in ['pending', 'delivered', 'not_delivered']) st: stops.where((s) => s['status'] == st).length,
    };
    return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 32)), children: [
      _header(route, counts, stops.length),
      const SizedBox(height: 10),
      _SyncBar(store: store),
      _LockoutBar(store: store),
      _LoadSummary(items: (route['loadSummary'] as List).cast<Map>(), counts: counts, total: stops.length),
      for (final (i, s) in stops.indexed) FadeIn(index: i, child: _StopTile(stop: s, onTap: () => _openStop(s))),
    ]);
  }

  Widget _reorderList() {
    final stops = store.stops;
    return ReorderableListView(
      padding: safePad(context, const EdgeInsets.only(bottom: 24)),
      header: Column(children: [
        _header(store.route, {'delivered': 0, 'not_delivered': 0, 'pending': stops.length}, stops.length),
        const Notice('Drag stops into the order you want to ride. Tap the tick at the top when done.', color: Colors.blue, icon: Icons.swap_vert),
      ]),
      onReorderItem: (oldI, newI) {
        final ids = stops.map((s) => s['id'] as int).toList();
        ids.insert(newI, ids.removeAt(oldI));
        store.saveOrder(ids);
      },
      children: [
        for (final s in stops)
          ListTile(key: ValueKey(s['id']), leading: const Icon(Icons.drag_handle), title: Text('${s['customer_name']}'), subtitle: Text('${s['address']}')),
      ],
    );
  }

  Future<void> _openStop(Map<String, dynamic> stop) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SafeArea(top: false, child: _StopSheet(stop: stop, store: store)),
    );
  }
}

class _SyncBar extends StatelessWidget {
  const _SyncBar({required this.store});
  final RiderStore store;
  @override
  Widget build(BuildContext context) {
    final pending = store.queue.length;
    final (bg, fg) = !store.online ? (Brand.amberBg, Brand.amber) : (pending > 0 ? (Brand.sky, Brand.blue) : (Brand.greenBg, Brand.green));
    final text = !store.online
        ? 'Offline · $pending action(s) saved on phone, will sync automatically'
        : store.syncing
            ? 'Syncing $pending action(s)…'
            : pending > 0
                ? '$pending action(s) waiting to sync'
                : 'All synced${store.lastSync != null ? ' · ${TimeOfDay.fromDateTime(store.lastSync!).format(context)}' : ''}';
    return AnimatedContainer(
      duration: Brand.medium,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(store.online ? Icons.cloud_done : Icons.cloud_off, color: fg, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13))),
      ]),
    );
  }
}

class _LockoutBar extends StatelessWidget {
  const _LockoutBar({required this.store});
  final RiderStore store;
  @override
  Widget build(BuildContext context) {
    final at = DateTime.parse(store.route!['lockoutAt'] as String);
    final left = at.difference(store.serverNow);
    if (left.isNegative || left == Duration.zero) {
      return const Notice('Deliveries closed at 7:00 AM. Open stops were marked "missed delivery window". Customers are not charged.',
          color: Colors.red, icon: Icons.lock);
    }
    if (left.inHours >= 3) return const SizedBox.shrink();
    final h = left.inHours, m = left.inMinutes % 60;
    return Notice('Lockout at ${istTime(store.route!['lockoutAt'] as String)} · ${h > 0 ? '${h}h ' : ''}${m}m left',
        color: left.inMinutes < 30 ? Colors.red : Colors.blue, icon: Icons.timer);
  }
}

class _LoadSummary extends StatelessWidget {
  const _LoadSummary({required this.items, required this.counts, required this.total});
  final List<Map> items;
  final Map<String, int> counts;
  final int total;
  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: ExpansionTile(
        shape: const RoundedRectangleBorder(),
        initiallyExpanded: counts['delivered'] == 0 && counts['not_delivered'] == 0,
        leading: const Icon(Icons.inventory_2, color: Brand.blue),
        title: const Text('Load for today', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('$total stops · tap to see what to carry'),
        children: [
          for (final it in items)
            ListTile(
              dense: true,
              title: Text('${it['name']} (${it['unit']})', style: const TextStyle(fontSize: 16)),
              trailing: Text('× ${it['quantity']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
    );
  }
}

class _StopTile extends StatelessWidget {
  const _StopTile({required this.stop, required this.onTap});
  final Map<String, dynamic> stop;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final status = stop['status'] as String;
    final (color, icon) = switch (status) {
      'delivered' => (Brand.green, Icons.check_circle),
      'not_delivered' => (Brand.red, Icons.cancel),
      _ => (Brand.line, Icons.radio_button_unchecked),
    };
    final open = status == 'pending';
    final items = (stop['items'] as List).cast<Map>().map((i) => '${i['quantity']}× ${i['name']}').join(', ');
    return Opacity(
      opacity: open ? 1 : .62,
      child: PaperCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Row(children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: open ? Brand.ink : color, borderRadius: BorderRadius.circular(11)),
              child: open
                  ? Text('${stop['route_order']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))
                  : Icon(icon, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${stop['customer_name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                Text('${stop['address']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.ink2, fontSize: 13)),
                const SizedBox(height: 2),
                Text(items, style: const TextStyle(fontWeight: FontWeight.w800, color: Brand.blue)),
                if ('${stop['delivery_instructions']}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: StatusPill('${stop['delivery_instructions']}', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.sticky_note_2_outlined),
                  ),
                if (_cashPill(stop) case final pill?) Padding(padding: const EdgeInsets.only(top: 6), child: pill),
                if (status == 'not_delivered') Text(humanize(stop['reason'] as String?), style: const TextStyle(color: Brand.red, fontWeight: FontWeight.w700)),
                if (stop['_unsynced'] == true) const Text('⏳ waiting to sync', style: TextStyle(fontSize: 12)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: Brand.muted),
          ]),
      ),
    );
  }
}

/// "Collect ₹70" on a cash-on-delivery stop, or "Cash ₹70" once taken.
Widget? _cashPill(Map<String, dynamic> stop) {
  final collected = (stop['cash_collected'] as num?)?.toInt() ?? 0;
  final due = (stop['cash_due'] as num?)?.toInt() ?? 0;
  if (collected > 0) {
    return StatusPill('Cash ${rupees(collected, decimals: true)} collected', fg: Brand.green, bg: Brand.greenBg, icon: Icons.payments_outlined);
  }
  if (stop['payment_mode'] == 'cod' && due > 0 && stop['status'] != 'not_delivered') {
    return StatusPill('Cash on delivery · collect ${rupees(due, decimals: true)}', fg: Brand.amber, bg: Brand.amberBg, icon: Icons.payments_outlined);
  }
  return null;
}

class _StopSheet extends StatefulWidget {
  const _StopSheet({required this.stop, required this.store});
  final Map<String, dynamic> stop;
  final RiderStore store;
  @override
  State<_StopSheet> createState() => _StopSheetState();
}

class _StopSheetState extends State<_StopSheet> {
  int _bottles = 0;
  bool _busy = false;
  late final bool _cod = widget.stop['payment_mode'] == 'cod';
  late final TextEditingController _cash = TextEditingController(
    text: _cod && ((widget.stop['cash_due'] as num?) ?? 0) > 0 ? ((widget.stop['cash_due'] as num) / 100).toStringAsFixed(0) : '',
  );

  @override
  void dispose() {
    _cash.dispose();
    super.dispose();
  }

  /// Rupees typed by the rider, as paise. null = not a valid amount.
  int? get _cashPaise {
    final t = _cash.text.trim();
    if (t.isEmpty) return 0;
    final r = double.tryParse(t);
    if (r == null || r < 0 || r > 10000) return null;
    return (r * 100).round();
  }

  Future<Position?> _location() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 8)),
      );
    } catch (_) {
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return null;
      }
    }
  }

  Future<void> _mark(String type, {String? reason}) async {
    final cash = type == 'delivered' ? _cashPaise : 0;
    if (cash == null) {
      toast(context, 'Enter the cash amount in rupees (up to ₹10,000), or leave it empty.', error: true);
      return;
    }
    setState(() => _busy = true);
    // Proof of delivery: GPS location + the tap time (server-estimated).
    final pos = await _location();
    if (type == 'delivered' && pos == null) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, 'Turn on location: it is the proof of delivery.', error: true);
      }
      return;
    }
    await widget.store.mark(
      deliveryId: widget.stop['id'] as int,
      type: type,
      reason: reason,
      lat: pos?.latitude,
      lng: pos?.longitude,
      bottles: _bottles,
      cashPaise: cash,
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stop;
    final locked = widget.store.isLockedOut;
    final done = s['status'] == 'delivered';
    final cashTaken = ((s['cash_collected'] as num?) ?? 0) > 0;
    // Cash box on cash-on-delivery stops until the cash is recorded (also after Delivered, if it was forgotten).
    final showCash = !locked && _cod && !cashTaken;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${s['route_order']}. ${s['customer_name']}', style: Brand.display(26)),
        Text('${s['address']}', style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 8),
        for (final it in (s['items'] as List).cast<Map>())
          Text('${it['quantity']} × ${it['name']} (${it['unit']})', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        if ('${s['delivery_instructions']}'.isNotEmpty) ...[
          const SizedBox(height: 8),
          Notice('${s['delivery_instructions']}', icon: Icons.sticky_note_2),
        ],
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.navigation),
              label: const Text('Navigate'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => launchUrl(Uri.parse(s['mapsUrl'] as String), mode: LaunchMode.externalApplication),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.call),
              label: const Text('Call'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => launchUrl(Uri.parse('tel:${s['phone']}')),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          const Expanded(child: Text('Empty bottles collected', style: TextStyle(fontSize: 16))),
          IconButton.filledTonal(onPressed: _bottles > 0 ? () => setState(() => _bottles--) : null, icon: const Icon(Icons.remove)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('$_bottles', style: const TextStyle(fontSize: 22))),
          IconButton.filledTonal(onPressed: () => setState(() => _bottles++), icon: const Icon(Icons.add)),
        ]),
        if (showCash) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _cash,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            decoration: InputDecoration(
              labelText: 'Cash collected (₹)',
              helperText: _cod ? 'Cash on delivery customer. Leave empty if they did not pay today.' : null,
              helperMaxLines: 2,
              prefixIcon: const Icon(Icons.payments_outlined),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
        if (cashTaken) ...[
          const SizedBox(height: 8),
          Notice('Cash collected: ${rupees((s['cash_collected'] as num).toInt(), decimals: true)}', color: Colors.green, icon: Icons.payments_outlined),
        ],
        const SizedBox(height: 12),
        if (locked)
          const Notice('Past 7:00 AM lockout. Stops can no longer be marked Delivered.', color: Colors.red, icon: Icons.lock)
        else if (done) ...[
          const Notice('Delivered ✔', color: Colors.green, icon: Icons.check_circle),
          if (showCash)
            FilledButton.icon(
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Save cash collected', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              // A second Delivered action that only adds the cash; the server never charges twice.
              onPressed: _busy ? null : () => _mark('delivered'),
            ),
        ] else ...[
          FilledButton.icon(
            icon: const Icon(Icons.check_circle, size: 30),
            label: const Text('DELIVERED', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            style: FilledButton.styleFrom(backgroundColor: Brand.green, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(72), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
            onPressed: _busy ? null : () => _mark('delivered'),
          ),
          const SizedBox(height: 12),
          const Text('Not delivered because:', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 6),
          for (final r in const ['customer_unavailable', 'gate_locked', 'address_not_found'])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: Brand.red),
                onPressed: _busy ? null : () => _mark('not_delivered', reason: r),
                child: Text(humanize(r).replaceFirst(humanize(r)[0], humanize(r)[0].toUpperCase()), style: const TextStyle(fontSize: 17)),
              ),
            ),
        ],
        if (_busy) const LinearProgressIndicator(),
      ]),
    );
  }
}
