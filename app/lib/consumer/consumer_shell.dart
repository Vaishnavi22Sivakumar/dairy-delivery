import 'package:material_ui/material_ui.dart';

import 'account_screen.dart';
import 'calendar_screen.dart';
import 'home_screen.dart';
import 'plan_screen.dart';
import 'wallet_screen.dart';

class ConsumerShell extends StatefulWidget {
  const ConsumerShell({super.key, required this.onLogout});
  final VoidCallback onLogout;
  @override
  State<ConsumerShell> createState() => _ConsumerShellState();
}

class _ConsumerShellState extends State<ConsumerShell> {
  int _tab = 0;

  void goTo(int tab) => setState(() => _tab = tab);

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onGoTo: goTo),
      const PlanScreen(),
      const CalendarScreen(),
      const WalletScreen(),
      AccountScreen(onLogout: widget.onLogout),
    ];
    return Scaffold(
      // Rebuild the tab each time it is selected so it shows fresh data.
      body: SafeArea(child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: goTo,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.event_repeat_outlined), selectedIcon: Icon(Icons.event_repeat), label: 'My plan'),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Calendar'),
          NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Wallet'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Account'),
        ],
      ),
    );
  }
}
