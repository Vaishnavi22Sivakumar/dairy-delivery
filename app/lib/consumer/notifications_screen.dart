import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../core/ui.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: Loader<List>(
        load: () async {
          final list = (await Api.instance.get('/me/notifications')) as List;
          await Api.instance.post('/me/notifications/read');
          return list;
        },
        builder: (context, list, _) => list.isEmpty
            ? ListView(children: const [EmptyState(art: EmptyArt.bell, title: 'All caught up', message: 'Delivery updates, low-balance reminders and offers will show up here.')])
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final n = list[i] as Map;
                  return ListTile(
                    leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: n['is_read'] == true ? Brand.cream2 : Brand.sky, borderRadius: BorderRadius.circular(12)), child: Icon(n['is_read'] == true ? Icons.notifications_none : Icons.notifications_active, color: n['is_read'] == true ? Brand.ink2 : Brand.blue, size: 20)),
                    title: Text(n['title'] as String),
                    subtitle: Text('${n['body']}\n${istTime(n['created_at'] as String)} · ${prettyDate(istDate(DateTime.parse(n['created_at'] as String)))}'),
                    isThreeLine: true,
                  );
                },
              ),
      ),
    );
  }
}
