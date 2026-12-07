import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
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
    return Theme(
      // Dark, high-contrast theme: easy on the eyes at 5 AM.
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      child: Scaffold(
        appBar: AppBar(
          title: Text(route == null ? "Today's route" : 'Route · ${prettyDate(route['date'] as String)}'),
          actions: [
            IconButton(
              tooltip: 'Reorder stops',
              icon: Icon(_reorder ? Icons.check : Icons.swap_vert),
              onPressed: route == null ? null : () => setState(() => _reorder = !_reorder),
            ),
            IconButton(tooltip: 'Sync now', icon: const Icon(Icons.sync), onPressed: store.refresh),
            IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: _logout),
          ],
        ),
        body: route == null
            ? Center(child: store.lastError != null ? Text(store.lastError!) : const CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: store.refresh,
                child: _reorder ? _reorderList() : _list(route),
              ),
      ),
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
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      _SyncBar(store: store),
      _LockoutBar(store: store),
      _LoadSummary(items: (route['loadSummary'] as List).cast<Map>(), counts: counts, total: stops.length),
      for (final s in stops) _StopTile(stop: s, onTap: () => _openStop(s)),
    ]);
  }

  Widget _reorderList() {
    final stops = store.stops;
    return ReorderableListView(
      header: const Padding(padding: EdgeInsets.all(12), child: Text('Drag stops into the order you want to ride.')),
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
      builder: (_) => Theme(data: Theme.of(context), child: _StopSheet(stop: stop, store: store)),
    );
  }
}

class _SyncBar extends StatelessWidget {
  const _SyncBar({required this.store});
  final RiderStore store;
  @override
  Widget build(BuildContext context) {
    final pending = store.queue.length;
    final color = !store.online ? Colors.orange : (pending > 0 ? Colors.amber : Colors.green);
    final text = !store.online
        ? 'Offline · $pending action(s) saved on phone, will sync automatically'
        : store.syncing
            ? 'Syncing $pending action(s)…'
            : pending > 0
                ? '$pending action(s) waiting to sync'
                : 'All synced${store.lastSync != null ? ' · ${TimeOfDay.fromDateTime(store.lastSync!).format(context)}' : ''}';
    return Container(
      color: color.withValues(alpha: 0.25),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        Icon(store.online ? Icons.cloud_done : Icons.cloud_off, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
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
      margin: const EdgeInsets.all(12),
      child: ExpansionTile(
        initiallyExpanded: counts['delivered'] == 0 && counts['not_delivered'] == 0,
        leading: const Icon(Icons.inventory_2),
        title: Text('${counts['delivered']} delivered · ${counts['pending']} to go · ${counts['not_delivered']} missed'),
        subtitle: Text('Load summary: $total stops'),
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
      'delivered' => (Colors.green, Icons.check_circle),
      'not_delivered' => (Colors.red, Icons.cancel),
      _ => (Colors.grey, Icons.radio_button_unchecked),
    };
    final items = (stop['items'] as List).cast<Map>().map((i) => '${i['quantity']}× ${i['name']}').join(', ');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            CircleAvatar(radius: 18, child: Text('${stop['route_order']}')),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${stop['customer_name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                Text('${stop['address']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(items, style: const TextStyle(fontWeight: FontWeight.w600)),
                if ('${stop['delivery_instructions']}'.isNotEmpty) Text('📝 ${stop['delivery_instructions']}', style: TextStyle(color: Colors.amber.shade200)),
                if (status == 'not_delivered') Text(humanize(stop['reason'] as String?), style: const TextStyle(color: Colors.redAccent)),
                if (stop['_unsynced'] == true) const Text('⏳ waiting to sync', style: TextStyle(fontSize: 12)),
              ]),
            ),
            Icon(icon, color: color, size: 32),
          ]),
        ),
      ),
    );
  }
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
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stop;
    final locked = widget.store.isLockedOut;
    final done = s['status'] == 'delivered';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${s['route_order']}. ${s['customer_name']}', style: Theme.of(context).textTheme.headlineSmall),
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
        const SizedBox(height: 12),
        if (locked)
          const Notice('Past 7:00 AM lockout. Stops can no longer be marked Delivered.', color: Colors.red, icon: Icons.lock)
        else if (done)
          const Notice('Delivered ✔', color: Colors.green, icon: Icons.check_circle)
        else ...[
          FilledButton.icon(
            icon: const Icon(Icons.check_circle, size: 30),
            label: const Text('DELIVERED', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            style: FilledButton.styleFrom(backgroundColor: Colors.green.shade600, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(72)),
            onPressed: _busy ? null : () => _mark('delivered'),
          ),
          const SizedBox(height: 12),
          const Text('Not delivered because:', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 6),
          for (final r in const ['customer_unavailable', 'gate_locked', 'address_not_found'])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: Colors.redAccent),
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
