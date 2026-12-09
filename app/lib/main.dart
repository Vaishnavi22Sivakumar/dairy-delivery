import 'package:material_ui/material_ui.dart';

import 'admin/admin_shell.dart';
import 'consumer/consumer_shell.dart';
import 'core/api.dart';
import 'core/login.dart';
import 'core/onboarding.dart';
import 'core/theme.dart';
import 'rider/rider_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.instance.load();
  final onboarded = await Api.instance.flag('onboarded');
  runApp(DairyApp(onboarded: onboarded));
}

enum _Stage { splash, onboarding, app }

/// One app for all three roles; the signed-in user's role picks the screens.
class DairyApp extends StatefulWidget {
  const DairyApp({super.key, required this.onboarded});
  final bool onboarded;
  @override
  State<DairyApp> createState() => _DairyAppState();
}

class _DairyAppState extends State<DairyApp> {
  _Stage _stage = _Stage.splash;

  void _refresh() => setState(() {});

  Future<void> _logout() async {
    await Api.instance.logout();
    _refresh();
  }

  void _afterSplash() {
    // Signed-in users and returning visitors skip onboarding.
    final skip = widget.onboarded || Api.instance.token != null;
    setState(() => _stage = skip ? _Stage.app : _Stage.onboarding);
  }

  Future<void> _afterOnboarding() async {
    await Api.instance.setFlag('onboarded');
    setState(() => _stage = _Stage.app);
  }

  @override
  Widget build(BuildContext context) {
    final api = Api.instance;
    final Widget home = switch (_stage) {
      _Stage.splash => SplashScreen(key: const ValueKey('splash'), onDone: _afterSplash),
      _Stage.onboarding => OnboardingScreen(key: const ValueKey('onboarding'), onDone: _afterOnboarding),
      _Stage.app when api.token == null => LoginScreen(key: const ValueKey('login'), onSignedIn: _refresh),
      _Stage.app => switch (api.role) {
          'rider' => RiderHome(key: const ValueKey('rider'), onLogout: _logout),
          'admin' => AdminShell(key: const ValueKey('admin'), onLogout: _logout),
          _ => ConsumerShell(key: const ValueKey('consumer'), onLogout: _logout),
        },
    };
    return MaterialApp(
      title: 'Worli Dairy',
      debugShowCheckedModeBanner: false,
      theme: Brand.theme(),
      themeMode: ThemeMode.light,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 650),
        switchInCurve: Brand.ease,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween(begin: 1.04, end: 1.0).animate(a), child: child),
        ),
        child: home,
      ),
    );
  }
}
