import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';

/// Month view: each day delivered, skipped, not delivered, or scheduled.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});
  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

const _colors = <String, Color>{
  'delivered': Brand.green,
  'not_delivered': Brand.red,
  'skipped': Brand.amber,
  'pending': Brand.blue,
  'scheduled': Color(0xFF7FA6EE),
};
const _labels = {
  'delivered': 'Delivered',
  'not_delivered': 'Not delivered',
  'skipped': 'Skipped',
  'pending': 'Out for delivery',
  'scheduled': 'Scheduled',
};

class _CalendarScreenState extends State<CalendarScreen> {
  late String _month = istDate(DateTime.now()).substring(0, 7);

  String _shift(int by) {
    final y = int.parse(_month.substring(0, 4));
    final m = int.parse(_month.substring(5, 7)) + by;
    final d = DateTime(y, m);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Map>(
      key: ValueKey(_month),
      load: () async => (await Api.instance.get('/me/calendar?month=$_month')) as Map,
      builder: (context, data, _) {
        final days = (data['days'] as List).cast<Map>();
        final first = DateTime.parse(days.first['date'] as String);
        final lead = first.weekday % 7; // Sunday first
        return ListView(padding: safePad(context, const EdgeInsets.all(12)), children: [
          Row(children: [
            IconButton(onPressed: () => setState(() => _month = _shift(-1)), icon: const Icon(Icons.chevron_left)),
            Expanded(
              child: Text(
                '${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][first.month - 1]} ${first.year}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(onPressed: () => setState(() => _month = _shift(1)), icon: const Icon(Icons.chevron_right)),
          ]),
          Row(children: [for (final w in weekdayNames) Expanded(child: Center(child: Text(w, style: const TextStyle(fontWeight: FontWeight.bold))))]),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (var i = 0; i < lead; i++) const SizedBox(),
              for (final (i, d) in days.indexed) FadeIn(index: i ~/ 3, dy: 8, child: _DayCell(day: d)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 12, runSpacing: 6, children: [
            for (final e in _labels.entries)
              Row(mainAxisSize: MainAxisSize.min, children: [
                CircleAvatar(radius: 6, backgroundColor: _colors[e.key]),
                const SizedBox(width: 4),
                Text(e.value),
              ]),
          ]),
        ]);
      },
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day});
  final Map day;
  @override
  Widget build(BuildContext context) {
    final status = day['status'] as String;
    final color = _colors[status];
    return InkWell(
      onTap: status == 'none' ? null : () => _details(context),
      child: Container(
        margin: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: color?.withValues(alpha: 0.18),
          border: color == null ? null : Border.all(color: color, width: 1.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(child: Text('${int.parse((day['date'] as String).substring(8))}', style: TextStyle(fontWeight: FontWeight.w700, color: color ?? Brand.muted))),
      ),
    );
  }

  void _details(BuildContext context) {
    final items = (day['items'] as List).cast<Map>();
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(prettyDate(day['date'] as String), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('${_labels[day['status']] ?? day['status']}${day['reason'] != null ? ': ${humanize(day['reason'] as String)}' : ''}'),
            if (day['deliveredAt'] != null && day['status'] == 'delivered') Text('At ${istTime(day['deliveredAt'] as String)}'),
            const SizedBox(height: 8),
            for (final it in items) Text('• ${it['quantity']} × ${it['name']} (${it['unit']})'),
            if (day['amount'] != null && day['status'] == 'delivered') ...[
              const SizedBox(height: 8),
              Text('Charged ${rupees(day['amount'] as num, decimals: true)}'
                  '${(day['discount'] ?? 0) as num > 0 ? ' (saved ${rupees(day['discount'] as num)})' : ''}'),
            ],
            if (day['status'] == 'not_delivered') const Text('You were not charged.'),
          ]),
        ),
      ),
    );
  }
}
