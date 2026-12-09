import 'package:material_ui/material_ui.dart';

import '../core/ui.dart';

import '../core/theme.dart';

const _faq = [
  ('When can I change tomorrow\'s order?', 'Until 8 PM the night before (IST). After that, tomorrow is packed and locked, and changes apply from the day after.'),
  ('Am I charged if I skip?', 'No. Skipped days, vacation days and missed deliveries are never charged. You pay only for what reaches your door.'),
  ('How does the wallet work?', 'Recharge once and each delivery is paid from your wallet when it is delivered. We remind you 2 days before the balance runs low.'),
  ('What happens to my streak on vacation?', 'It is frozen, not broken. It picks up again from where you left off when deliveries resume.'),
  ('My delivery did not arrive', 'Open Orders, tap the day, and check its status. Missed deliveries are not charged. You can call support from that screen too.'),
  ('How do I change where the rider leaves it?', 'Account → Edit profile → Note for your rider. Your rider sees the new note from the next delivery.'),
];

/// Bottom sheet with common questions and a way to reach support.
Future<void> showHelp(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .75,
        maxChildSize: .95,
        builder: (_, sc) => ListView(controller: sc, padding: safePad(context, const EdgeInsets.fromLTRB(20, 0, 20, 32)), children: [
          Text('Help & FAQ', style: Brand.display(26)),
          const SizedBox(height: 4),
          const Text('Quick answers to what most customers ask.', style: TextStyle(color: Brand.muted)),
          const SizedBox(height: 12),
          for (final q in _faq)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(color: Brand.paper, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.line)),
              child: Theme(
                data: Theme.of(c).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  shape: const RoundedRectangleBorder(),
                  title: Text(q.$1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedAlignment: Alignment.centerLeft,
                  children: [Text(q.$2, style: const TextStyle(color: Brand.ink2, height: 1.45))],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Brand.ink, borderRadius: BorderRadius.circular(20)),
            child: const Row(children: [
              Icon(Icons.support_agent, color: Colors.white),
              SizedBox(width: 12),
              Expanded(
                child: Text('Still stuck? Call us 7 AM to 9 PM at +91 80 4000 0000. We usually answer within a minute.',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, height: 1.4)),
              ),
            ]),
          ),
        ]),
      ),
    );
