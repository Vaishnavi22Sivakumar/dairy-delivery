import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'calendar_screen.dart';
import 'order_detail_screen.dart';

/// Order history: every delivery, skip and miss, with search, filters and a calendar view.
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

const _filters = ['All', 'Delivered', 'Skipped', 'Missed', 'Upcoming'];

class _OrdersScreenState extends State<OrdersScreen> {
  bool _calendar = false;
  String _filter = 'All';
  String _q = '';
  int _months = 2;

  static String _ym(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

  Future<List<Map>> _load() async {
    final now = DateTime.parse(istDate(DateTime.now()));
    final months = [for (var i = 0; i < _months; i++) _ym(DateTime(now.year, now.month - i))];
    final res = await Future.wait(months.map((m) => Api.instance.get('/me/calendar?month=$m')));
    final days = <Map>[for (final r in res) ...((r as Map)['days'] as List).cast<Map>()];
    return days.where((d) => d['status'] != 'none').toList()..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
  }

  bool _match(Map d) {
    final s = d['status'] as String;
    final ok = switch (_filter) {
      'Delivered' => s == 'delivered',
      'Skipped' => s == 'skipped',
      'Missed' => s == 'not_delivered',
      'Upcoming' => s == 'scheduled' || s == 'pending',
      _ => true,
    };
    if (!ok) return false;
    if (_q.isEmpty) return true;
    final hay = '${prettyDate(d['date'] as String)} ${(d['items'] as List).map((i) => i['name']).join(' ')} ${d['status']}'.toLowerCase();
    return hay.contains(_q.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 16, 0),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Orders', style: Brand.display(28)),
              const Text('Deliveries, skips and extras', style: TextStyle(color: Brand.muted, fontSize: 13)),
            ]),
          ),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.view_list_rounded, size: 18)),
              ButtonSegment(value: true, icon: Icon(Icons.calendar_month, size: 18)),
            ],
            selected: {_calendar},
            onSelectionChanged: (s) => setState(() => _calendar = s.first),
          ),
        ]),
      ),
      Expanded(
        child: AnimatedSwitcher(
          duration: Brand.medium,
          child: _calendar ? const CalendarScreen(key: ValueKey('cal')) : _list(),
        ),
      ),
    ]);
  }

  Widget _list() {
    return Column(key: const ValueKey('list'), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search item or date, e.g. "5 Dec"'),
        ),
      ),
      SizedBox(
        height: 52,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [
          for (final f in _filters)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(f),
                selected: _filter == f,
                showCheckmark: false,
                selectedColor: Brand.ink,
                labelStyle: TextStyle(color: _filter == f ? Colors.white : Brand.ink, fontWeight: FontWeight.w700),
                onSelected: (_) => setState(() => _filter = f),
              ),
            ),
        ]),
      ),
      Expanded(
        child: Loader<List<Map>>(
          key: ValueKey(_months),
          load: _load,
          builder: (context, all, reload) {
            final list = all.where(_match).toList();
            if (list.isEmpty) {
              return ListView(padding: safePad(context), children: [
                EmptyState(
                  art: _q.isNotEmpty ? EmptyArt.search : (_filter == 'Missed' ? EmptyArt.cow : EmptyArt.calendar),
                  title: _q.isNotEmpty
                      ? 'No orders match "$_q"'
                      : switch (_filter) {
                          'Missed' => 'No missed deliveries',
                          'Skipped' => 'No skipped days',
                          'Upcoming' => 'Nothing scheduled yet',
                          _ => 'No orders yet',
                        },
                  message: _q.isNotEmpty
                      ? 'Try a product name like "milk", or a date like "8 Dec".'
                      : switch (_filter) {
                          'Missed' => 'Your rider has been on time. If one is ever missed, you are never charged for it.',
                          'Upcoming' => 'Start a plan from the Plan tab and your next deliveries show up here.',
                          _ => 'Your deliveries will appear here from the first morning.',
                        },
                ),
              ]);
            }
            bool upcoming(Map d) => d['status'] == 'scheduled' || d['status'] == 'pending';
            // Next few deliveries first (soonest on top), then history newest first.
            final next = list.where(upcoming).toList()..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
            final shownNext = _filter == 'Upcoming' ? next : next.take(3).toList();
            final past = list.where((d) => !upcoming(d)).toList();
            final byMonth = <String, List<Map>>{};
            for (final d in past) {
              byMonth.putIfAbsent((d['date'] as String).substring(0, 7), () => []).add(d);
            }
            var n = 0;
            return ListView(padding: safePad(context, const EdgeInsets.only(bottom: 16)), children: [
              if (shownNext.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
                  child: Text('Coming up', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                ),
                for (final d in shownNext) FadeIn(index: n++, child: _OrderRow(day: d)),
              ],
              for (final e in byMonth.entries) ...[
                _MonthHeader(month: e.key, days: e.value),
                for (final d in e.value) FadeIn(index: n++, child: _OrderRow(day: d)),
              ],
              Padding(
                padding: const EdgeInsets.all(16),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.history),
                  label: const Text('Load an earlier month'),
                  onPressed: () => setState(() => _months++),
                ),
              ),
            ]);
          },
        ),
      ),
    ]);
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.month, required this.days});
  final String month;
  final List<Map> days;
  @override
  Widget build(BuildContext context) {
    final delivered = days.where((d) => d['status'] == 'delivered');
    final spent = delivered.fold<num>(0, (a, d) => a + ((d['amount'] ?? 0) as num));
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Row(children: [
        Expanded(child: Text(DateFormat('MMMM yyyy').format(DateTime.parse('$month-01')), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
        Text('${delivered.length} delivered · ${rupees(spent)}', style: const TextStyle(color: Brand.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.day});
  final Map day;
  @override
  Widget build(BuildContext context) {
    final date = DateTime.parse(day['date'] as String);
    final items = (day['items'] as List).cast<Map>();
    final status = day['status'] as String;
    final title = items.isEmpty ? 'No items' : items.map((i) => '${i['quantity']} × ${i['name']}').join(' + ');
    final sub = switch (status) {
      'delivered' => 'Delivered${day['deliveredAt'] != null ? ' at ${istTime(day['deliveredAt'] as String)}' : ''}',
      'skipped' => day['reason'] == 'vacation' ? 'Vacation · not charged' : 'Skipped · not charged',
      'not_delivered' => 'Missed · not charged',
      'pending' => 'Out for delivery',
      _ => 'Scheduled',
    };
    return PaperCard(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.all(12),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailScreen(day: day))),
      child: Row(children: [
        Hero(
          tag: 'date-${day['date']}',
          child: Container(
            width: 50,
            height: 54,
            decoration: BoxDecoration(color: Brand.cream2, borderRadius: BorderRadius.circular(14)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${date.day}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: Brand.ink)),
              Text(DateFormat('EEE').format(date).toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Brand.muted)),
            ]),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 2),
            Text(sub, style: const TextStyle(color: Brand.muted, fontSize: 12)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(status == 'delivered' && day['amount'] != null ? rupees(day['amount'] as num) : '–', style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          StatusPill.forStatus(status),
        ]),
      ]),
    );
  }
}
