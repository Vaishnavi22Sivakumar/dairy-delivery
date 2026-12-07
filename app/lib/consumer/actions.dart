// Order-changing actions shared by the home and plan screens.
// Each one shows the server's cutoff notice, so the customer always knows
// which day a change applies from.
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

/// Skip one day. If tomorrow is past cutoff, the server refuses and we offer the earliest day instead.
Future<bool> skipDay(BuildContext context, {String? date}) async {
  final api = Api.instance;
  try {
    final r = await api.post('/me/skip', {if (date != null) 'date': date});
    if (context.mounted) toast(context, r['message'] as String);
    return true;
  } on ApiException catch (e) {
    if (!context.mounted) return false;
    if (e.code == 'cutoff_passed') {
      final earliest = e.details?['earliestSkippable'] as String?;
      final again = await confirm(context, 'Too late for tomorrow', e.message,
          ok: earliest == null ? 'OK' : 'Skip ${prettyDate(earliest)}');
      if (again && earliest != null && context.mounted) return skipDay(context, date: earliest);
    } else {
      toast(context, e.message, error: true);
    }
    return false;
  }
}

Future<String?> pickDate(BuildContext context, {String? initial, String? first, String help = 'Pick a date'}) async {
  final now = DateTime.now();
  final firstDate = first != null ? DateTime.parse(first) : now;
  final d = await showDatePicker(
    context: context,
    helpText: help,
    firstDate: firstDate,
    lastDate: now.add(const Duration(days: 180)),
    initialDate: initial != null ? DateTime.parse(initial) : firstDate,
  );
  if (d == null) return null;
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Vacation pause for a date range.
Future<bool> pauseRange(BuildContext context, String tomorrow) async {
  final now = DateTime.now();
  final range = await showDateRangePicker(
    context: context,
    helpText: 'Vacation: pause deliveries',
    firstDate: DateTime.parse(tomorrow),
    lastDate: now.add(const Duration(days: 180)),
  );
  if (range == null || !context.mounted) return false;
  String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final r = await guard(context, () => Api.instance.post('/me/pauses', {'from_date': ymd(range.start), 'to_date': ymd(range.end)}));
  if (r == null || !context.mounted) return false;
  final notice = r['notice'] as String?;
  final p = r['pause'] as Map;
  final msg = 'Paused ${prettyDate(p['from_date'] as String)} to ${prettyDate(p['to_date'] as String)}. Your streak is frozen, not broken.';
  if (notice != null) {
    await confirm(context, 'Vacation saved', '$notice\n\n$msg', ok: 'OK');
  } else {
    toast(context, msg);
  }
  return true;
}

/// One-time extra for tomorrow (or a later day).
Future<bool> addExtra(BuildContext context) async {
  final products = (await guard(context, () => Api.instance.get('/me/products'))) as List?;
  if (products == null || !context.mounted) return false;
  Map? chosen;
  int qty = 1;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text("Add an extra to tomorrow's delivery", style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in products)
                ChoiceChip(
                  label: Text('${p['name']} ${p['unit']} · ${rupees(p['price'] as num)}'),
                  selected: chosen == p,
                  onSelected: (_) => set(() => chosen = p as Map),
                ),
            ]),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton.filledTonal(onPressed: qty > 1 ? () => set(() => qty--) : null, icon: const Icon(Icons.remove)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Text('$qty', style: Theme.of(c).textTheme.headlineSmall)),
              IconButton.filledTonal(onPressed: () => set(() => qty++), icon: const Icon(Icons.add)),
            ]),
            const SizedBox(height: 12),
            FilledButton(onPressed: chosen == null ? null : () => Navigator.pop(c, true), child: const Text('Add')),
          ]),
        ),
      );
    }),
  );
  if (ok != true || chosen == null || !context.mounted) return false;
  try {
    final r = await Api.instance.post('/me/addons', {'product_id': chosen!['id'], 'quantity': qty});
    if (context.mounted) toast(context, r['message'] as String);
    return true;
  } on ApiException catch (e) {
    if (!context.mounted) return false;
    if (e.code == 'cutoff_passed' && e.details?['earliest'] != null) {
      final earliest = e.details!['earliest'] as String;
      final again = await confirm(context, 'Too late for tomorrow', e.message, ok: 'Add for ${prettyDate(earliest)}');
      if (again) {
        final r = await guard(context, () => Api.instance.post('/me/addons', {'product_id': chosen!['id'], 'quantity': qty, 'date': earliest}));
        if (r != null && context.mounted) toast(context, r['message'] as String);
        return r != null;
      }
    } else {
      toast(context, e.message, error: true);
    }
    return false;
  }
}
