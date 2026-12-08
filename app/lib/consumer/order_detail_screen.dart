import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'actions.dart';
import 'complaints_screen.dart';
import 'help_sheet.dart';

/// One day's order: status timeline, items, what was charged and help.
class OrderDetailScreen extends StatelessWidget {
  const OrderDetailScreen({super.key, required this.day});
  final Map day;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.parse(day['date'] as String);
    final status = day['status'] as String;
    final items = (day['items'] as List).cast<Map>();
    final amount = day['amount'] as num?;
    final discount = (day['discount'] ?? 0) as num;
    final reason = day['reason'] as String?;
    final prev = DateFormat('EEE d MMM').format(date.subtract(const Duration(days: 1)));

    final steps = <(String, String, bool)>[
      if (status == 'scheduled') ...[
        ('Scheduled', 'From your plan', true),
        ('Order locks', '$prev evening · edit until the cutoff', false),
        ('Out for delivery', 'Usually 5:30 to 7:00 AM', false),
        ('At your door', 'By 7:00 AM', false),
      ] else if (status == 'skipped') ...[
        ('Scheduled', 'From your plan', true),
        (reason == 'vacation' ? 'Paused for vacation' : (reason == 'low_balance' ? 'Skipped: low wallet balance' : 'Skipped by you'), 'No delivery and no charge', true),
      ] else ...[
        ('Order locked', '$prev evening · packing started', true),
        ('Out for delivery', 'Your rider started the route', true),
        if (status == 'delivered')
          ('Delivered', day['deliveredAt'] != null ? 'At ${istTime(day['deliveredAt'] as String)}' : 'Left as per your note', true)
        else if (status == 'not_delivered')
          ('Missed', '${reason != null ? '${humanize(reason)[0].toUpperCase()}${humanize(reason).substring(1)}. ' : ''}You were not charged.', true)
        else
          ('At your door', 'Arriving before 7:00 AM', false),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Order details')),
      body: ListView(padding: safePad(context, const EdgeInsets.only(bottom: 32)), children: [
        FadeIn(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              Hero(
                tag: 'date-${day['date']}',
                child: Container(
                  width: 64,
                  height: 68,
                  decoration: BoxDecoration(color: Brand.ink, borderRadius: BorderRadius.circular(18)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text('${date.day}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24, color: Colors.white)),
                    Text(DateFormat('MMM').format(date).toUpperCase(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFA9B0D6))),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(DateFormat('EEEE, d MMMM').format(date), style: Brand.display(20)),
                  const SizedBox(height: 6),
                  StatusPill.forStatus(status),
                ]),
              ),
            ]),
          ),
        ),
        FadeIn(
          index: 1,
          child: PaperCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Status', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              const SizedBox(height: 12),
              _Timeline(steps: steps, failed: status == 'not_delivered'),
            ]),
          ),
        ),
        FadeIn(
          index: 2,
          child: PaperCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Items', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              const SizedBox(height: 8),
              if (items.isEmpty) const Text('No items on this day.', style: TextStyle(color: Brand.muted)),
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(color: Brand.sky, borderRadius: BorderRadius.circular(10)),
                      child: const Icon(Icons.local_drink, size: 18, color: Brand.blue),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text('${it['name']} · ${it['unit']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                    Text('× ${it['quantity']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                ),
              if (status == 'delivered' && amount != null) ...[
                const Divider(height: 22),
                if (discount > 0) _row('Offer savings', '−${rupees(discount)}', color: Brand.green),
                _row('Paid from wallet', rupees(amount, decimals: true), bold: true),
              ] else if (status == 'scheduled') ...[
                const Divider(height: 22),
                const Text('Charged from your wallet only after delivery.', style: TextStyle(color: Brand.muted, fontSize: 12.5)),
              ] else if (status != 'pending') ...[
                const Divider(height: 22),
                _row('Charged', '₹0', bold: true),
              ],
            ]),
          ),
        ),
        if (day['photo'] != null)
          FadeIn(
            index: 3,
            child: PaperCard(
              padding: EdgeInsets.zero,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: Image.network('${day['photo']}', height: 180, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
              ),
            ),
          ),
        FadeIn(
          index: 4,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              if (status == 'scheduled') ...[
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.event_busy),
                    label: const Text('Skip this day'),
                    onPressed: () async {
                      if (await skipDay(context, date: day['date'] as String) && context.mounted) Navigator.pop(context);
                    },
                  ),
                ),
                const SizedBox(width: 10),
              ],
              if (status == 'delivered' || status == 'not_delivered')
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.report_problem_outlined),
                    label: const Text('Report a problem'),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => ReportProblemScreen(date: day['date'] as String)),
                    ),
                  ),
                )
              else
                Expanded(
                  child: OutlinedButton.icon(icon: const Icon(Icons.help_outline), label: const Text('Get help'), onPressed: () => showHelp(context)),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _row(String a, String b, {Color? color, bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(a, style: TextStyle(color: color ?? Brand.ink2, fontWeight: bold ? FontWeight.w800 : FontWeight.w500))),
          Text(b, style: TextStyle(color: color ?? Brand.ink, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontSize: bold ? 16 : 14)),
        ]),
      );
}

/// Vertical timeline whose line fills in as the screen opens.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.steps, required this.failed});
  final List<(String, String, bool)> steps;
  final bool failed;
  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 1200),
      curve: Brand.ease,
      builder: (_, v, _) => Column(children: [
        for (var i = 0; i < steps.length; i++)
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 24,
                child: Column(children: [
                  Builder(builder: (_) {
                    final on = steps[i].$3 && v >= i / steps.length;
                    final bad = failed && i == steps.length - 1;
                    return AnimatedContainer(
                      duration: Brand.fast,
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on ? (bad ? Brand.red : Brand.green) : Brand.paper,
                        border: Border.all(color: on ? (bad ? Brand.red : Brand.green) : Brand.line, width: 2),
                      ),
                      child: on ? Icon(bad ? Icons.close : Icons.check, size: 10, color: Colors.white) : null,
                    );
                  }),
                  if (i < steps.length - 1)
                    Expanded(
                      child: Container(
                        width: 2,
                        margin: const EdgeInsets.symmetric(vertical: 2),
                        color: steps[i + 1].$3 && v >= (i + 1) / steps.length ? Brand.green : Brand.line,
                      ),
                    ),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(steps[i].$1, style: TextStyle(fontWeight: FontWeight.w800, color: steps[i].$3 ? Brand.ink : Brand.muted)),
                    Text(steps[i].$2, style: const TextStyle(color: Brand.muted, fontSize: 12.5)),
                  ]),
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
