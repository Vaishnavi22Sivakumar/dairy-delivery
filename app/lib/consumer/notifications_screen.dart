import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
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
            ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Nothing yet')))])
            : ListView.separated(
                itemCount: list.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final n = list[i] as Map;
                  return ListTile(
                    leading: Icon(n['is_read'] == true ? Icons.notifications_none : Icons.notifications_active),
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
