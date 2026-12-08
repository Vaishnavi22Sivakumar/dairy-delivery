import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/ui.dart';

class StatementScreen extends StatelessWidget {
  const StatementScreen({super.key});

  static const _labels = {
    'recharge': 'Recharges',
    'delivery': 'Deliveries',
    'offer_bonus': 'Offer bonuses',
    'reward': 'Streak rewards',
    'admin_credit': 'Credits from support',
    'admin_debit': 'Debits by support',
    'refund': 'Complaint refunds',
    'cash': 'Cash paid to rider',
  };

  @override
  Widget build(BuildContext context) {
    final month = istDate(DateTime.now()).substring(0, 7);
    return Scaffold(
      appBar: AppBar(title: Text('Statement · $month')),
      body: Loader<Map>(
        load: () async => (await Api.instance.get('/me/statement?month=$month')) as Map,
        builder: (context, s, _) {
          final totals = (s['totals'] as Map).cast<String, dynamic>();
          return ListView(padding: safePad(context, const EdgeInsets.all(16)), children: [
            if (s['opening'] != null) ListTile(title: const Text('Opening balance'), trailing: Text(rupees(s['opening'] as num, decimals: true))),
            for (final e in totals.entries)
              ListTile(title: Text(_labels[e.key] ?? e.key), trailing: Text(rupees(e.value as num, decimals: true))),
            ListTile(title: const Text('Deliveries this month'), trailing: Text('${s['deliveries']}')),
            ListTile(
              title: const Text('Saved with offers', style: TextStyle(color: Colors.green)),
              trailing: Text(rupees(num.parse('${s['offerSavings']}'), decimals: true), style: const TextStyle(color: Colors.green)),
            ),
            const Divider(),
            if (s['closing'] != null)
              ListTile(
                title: const Text('Closing balance', style: TextStyle(fontWeight: FontWeight.bold)),
                trailing: Text(rupees(s['closing'] as num, decimals: true), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
          ]);
        },
      ),
    );
  }
}
