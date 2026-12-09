import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/ui.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  Future<void> _pickTime(BuildContext context, String key, String current, VoidCallback reload) async {
    final parts = current.split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: parts[0], minute: parts[1]), helpText: 'Time in IST');
    if (t == null || !context.mounted) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final r = await guard(context, () => Api.instance.put('/admin/settings', {key: v}));
    if (r != null) reload();
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      load: () async => (await Api.instance.get('/admin/settings')) as Map,
      builder: (context, s, reload) => ListView(padding: safePad(context, const EdgeInsets.all(12)), children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.lock_clock),
            title: const Text('Order cutoff (IST)'),
            subtitle: const Text("Orders for the next day lock at this time the night before."),
            trailing: Text('${s['orderCutoff']}', style: Theme.of(context).textTheme.headlineSmall),
            onTap: () => _pickTime(context, 'orderCutoff', s['orderCutoff'] as String, reload),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.timer_off),
            title: const Text('Rider lockout (IST)'),
            subtitle: const Text('No stop can be marked Delivered after this time. Open stops become "missed delivery window".'),
            trailing: Text('${s['riderLockout']}', style: Theme.of(context).textTheme.headlineSmall),
            onTap: () => _pickTime(context, 'riderLockout', s['riderLockout'] as String, reload),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.warning_amber),
            title: const Text('Low balance warning'),
            subtitle: const Text('Warn customers when their wallet covers fewer than this many days.'),
            trailing: DropdownButton<int>(
              value: s['lowBalanceDays'] as int,
              items: [for (final d in [1, 2, 3, 5, 7]) DropdownMenuItem(value: d, child: Text('$d days'))],
              onChanged: (v) async {
                final r = await guard(context, () => Api.instance.put('/admin/settings', {'lowBalanceDays': v}));
                if (r != null) reload();
              },
            ),
          ),
        ),
        const Notice('All times are India Standard Time, whatever time zone this device is in.'),
      ]),
    );
  }
}
