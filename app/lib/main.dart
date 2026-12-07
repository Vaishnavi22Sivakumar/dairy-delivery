import 'package:material_ui/material_ui.dart';

import 'admin/admin_shell.dart';
import 'consumer/consumer_shell.dart';
import 'core/api.dart';
import 'core/login.dart';
import 'rider/rider_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.instance.load();
  runApp(const DairyApp());
}

/// One app for all three roles; the signed-in user's role picks the screens.
class DairyApp extends StatefulWidget {
  const DairyApp({super.key});
  @override
  State<DairyApp> createState() => _DairyAppState();
}

class _DairyAppState extends State<DairyApp> {
  void _refresh() => setState(() {});

  Future<void> _logout() async {
    await Api.instance.logout();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final api = Api.instance;
    Widget home;
    if (api.token == null) {
      home = LoginScreen(onSignedIn: _refresh);
    } else {
      home = switch (api.role) {
        'rider' => RiderHome(onLogout: _logout),
        'admin' => AdminShell(onLogout: _logout),
        _ => ConsumerShell(onLogout: _logout),
      };
    }
    return MaterialApp(
      title: 'Fresh Dairy',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1565C0)),
        useMaterial3: true,
      ),
      // Riders work before sunrise, so the app follows the system dark mode.
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1565C0), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: home,
    );
  }
}
