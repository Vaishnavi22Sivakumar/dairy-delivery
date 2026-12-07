import 'package:material_ui/material_ui.dart';

import 'customers_page.dart';
import 'demand_page.dart';
import 'offers_page.dart';
import 'products_page.dart';
import 'riders_page.dart';
import 'settings_page.dart';
import 'status_page.dart';

/// Admin panel. Runs in the same app (and as a web build for desktops).
class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.onLogout});
  final VoidCallback onLogout;
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _page = 0;

  static const _pages = <(IconData, String)>[
    (Icons.dashboard, 'Today'),
    (Icons.inventory, "Tomorrow's demand"),
    (Icons.people, 'Customers'),
    (Icons.local_drink, 'Products'),
    (Icons.two_wheeler, 'Riders & routes'),
    (Icons.local_offer, 'Offers'),
    (Icons.settings, 'Settings'),
  ];

  Widget _body() => switch (_page) {
        0 => const StatusPage(),
        1 => const DemandPage(),
        2 => const CustomersPage(),
        3 => const ProductsPage(),
        4 => const RidersPage(),
        5 => const OffersPage(),
        _ => const SettingsPage(),
      };

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final body = KeyedSubtree(key: ValueKey(_page), child: _body());
    final logout = IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: widget.onLogout);
    if (wide) {
      return Scaffold(
        appBar: AppBar(title: Text('Fresh Dairy Admin · ${_pages[_page].$2}'), actions: [logout]),
        body: Row(children: [
          NavigationRail(
            extended: true,
            selectedIndex: _page,
            onDestinationSelected: (i) => setState(() => _page = i),
            destinations: [for (final p in _pages) NavigationRailDestination(icon: Icon(p.$1), label: Text(p.$2))],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(_pages[_page].$2), actions: [logout]),
      drawer: NavigationDrawer(
        selectedIndex: _page,
        onDestinationSelected: (i) {
          setState(() => _page = i);
          Navigator.pop(context);
        },
        children: [
          const Padding(padding: EdgeInsets.all(16), child: Text('Fresh Dairy Admin', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          for (final p in _pages) NavigationDrawerDestination(icon: Icon(p.$1), label: Text(p.$2)),
        ],
      ),
      body: body,
    );
  }
}
