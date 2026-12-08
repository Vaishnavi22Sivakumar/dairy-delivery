import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import 'cash_page.dart';
import 'complaints_page.dart';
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
    (Icons.space_dashboard_outlined, 'Today'),
    (Icons.inventory_2_outlined, "Tomorrow's demand"),
    (Icons.people_outline, 'Customers'),
    (Icons.report_problem_outlined, 'Complaints'),
    (Icons.payments_outlined, 'Cash collection'),
    (Icons.local_drink_outlined, 'Products'),
    (Icons.two_wheeler, 'Riders & routes'),
    (Icons.local_offer_outlined, 'Offers'),
    (Icons.settings_outlined, 'Settings'),
  ];

  Widget _body() => switch (_page) {
        0 => const StatusPage(),
        1 => const DemandPage(),
        2 => const CustomersPage(),
        3 => const ComplaintsPage(),
        4 => const CashPage(),
        5 => const ProductsPage(),
        6 => const RidersPage(),
        7 => const OffersPage(),
        _ => const SettingsPage(),
      };

  Future<void> _signOut() async {
    if (await confirm(context, 'Sign out?', 'You can sign in again with your admin number.', ok: 'Sign out')) widget.onLogout();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final body = AnimatedSwitcher(
      duration: const Duration(milliseconds: 380),
      switchInCurve: Brand.ease,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, .02), end: Offset.zero).animate(a), child: c),
      ),
      child: KeyedSubtree(key: ValueKey(_page), child: _body()),
    );
    if (wide) {
      return Scaffold(
        body: Row(children: [
          _Sidebar(pages: _pages, selected: _page, onSelect: (i) => setState(() => _page = i), onLogout: _signOut),
          Expanded(child: ColoredBox(color: Brand.cream, child: body)),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_pages[_page].$2),
        actions: [IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: _signOut)],
      ),
      drawer: Drawer(
        backgroundColor: Brand.ink,
        child: _Sidebar(
          pages: _pages,
          selected: _page,
          onSelect: (i) {
            setState(() => _page = i);
            Navigator.pop(context);
          },
          onLogout: _signOut,
        ),
      ),
      body: body,
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.pages, required this.selected, required this.onSelect, required this.onLogout});
  final List<(IconData, String)> pages;
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onLogout;

  String get _initial {
    final n = '${Api.instance.user?['name'] ?? ''}'.trim();
    return n.isEmpty ? 'A' : n[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 260,
      color: Brand.ink,
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: Brand.cream, borderRadius: BorderRadius.circular(16)),
            child: const Row(children: [
              BrandLogo(height: 34),
              Spacer(),
              Text('ADMIN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11, color: Brand.muted, letterSpacing: 1)),
            ]),
          ),
          const SizedBox(height: 22),
          for (final (i, p) in pages.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: i == selected ? Colors.white.withValues(alpha: .12) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onSelect(i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(children: [
                      Icon(p.$1, size: 20, color: i == selected ? Colors.white : const Color(0xFFA9B0D6)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(p.$2,
                            style: TextStyle(color: i == selected ? Colors.white : const Color(0xFFC5CAE6), fontWeight: FontWeight.w700, fontSize: 14)),
                      ),
                      AnimatedContainer(
                        duration: Brand.fast,
                        width: i == selected ? 6 : 0,
                        height: 6,
                        decoration: const BoxDecoration(color: Brand.orange, shape: BoxShape.circle),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
            child: const Text('Tip: press / to jump to search. Every table can be exported as a PDF with its current filters.',
                style: TextStyle(color: Color(0xFFC5CAE6), fontSize: 12, height: 1.45, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 12),
          Row(children: [
            CircleAvatar(radius: 16, backgroundColor: Brand.pink, child: Text(_initial, style: const TextStyle(color: Brand.ink, fontWeight: FontWeight.w800))),
            const SizedBox(width: 10),
            Expanded(child: Text('${Api.instance.user?['name'] ?? ''}'.trim().isEmpty ? 'Admin' : '${Api.instance.user?['name']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
            IconButton(tooltip: 'Sign out', onPressed: onLogout, icon: const Icon(Icons.logout, color: Color(0xFFC5CAE6))),
          ]),
        ]),
      ),
    );
  }
}
