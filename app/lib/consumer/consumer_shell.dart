import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'account_screen.dart';
import 'home_screen.dart';
import 'orders_screen.dart';
import 'payment_status_screen.dart';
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
  int _epoch = 0; // bumped to rebuild the current tab with fresh data

  void goTo(int tab) => setState(() => _tab = tab);

  @override
  void initState() {
    super.initState();
    // A payment left unfinished (app killed during Checkout) is shown first.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await PendingPayment.resumeIfAny(context);
      if (mounted) setState(() => _epoch++);
    });
  }

  static const _items = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.event_repeat_outlined, Icons.event_repeat, 'Plan'),
    (Icons.receipt_long_outlined, Icons.receipt_long, 'Orders'),
    (Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Wallet'),
    (Icons.person_outline, Icons.person, 'Account'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onGoTo: goTo),
      const PlanScreen(),
      const OrdersScreen(),
      const WalletScreen(),
      AccountScreen(onLogout: widget.onLogout, onGoTo: goTo),
    ];
    return Scaffold(
      extendBody: true,
      body: SafeArea(
        bottom: false,
        // Fade-through between tabs; each tab rebuilds so it shows fresh data.
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchInCurve: Brand.ease,
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0, .025), end: Offset.zero).animate(a), child: c),
          ),
          child: KeyedSubtree(key: ValueKey('$_tab-$_epoch'), child: pages[_tab]),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          height: 68,
          decoration: BoxDecoration(
            color: Brand.ink,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [BoxShadow(color: Color(0x40283593), blurRadius: 24, offset: Offset(0, 10))],
          ),
          child: Row(children: [
            for (var i = 0; i < _items.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == _tab,
                  label: _items[i].$3,
                  child: InkResponse(
                    onTap: () => goTo(i),
                    radius: 36,
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      AnimatedContainer(
                        duration: Brand.fast,
                        curve: Brand.ease,
                        padding: EdgeInsets.symmetric(horizontal: i == _tab ? 16 : 8, vertical: 4),
                        decoration: BoxDecoration(color: i == _tab ? Colors.white.withValues(alpha: .14) : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                        child: Icon(i == _tab ? _items[i].$2 : _items[i].$1, color: i == _tab ? Colors.white : const Color(0xFF9AA1C4), size: 22),
                      ),
                      const SizedBox(height: 3),
                      Text(_items[i].$3,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: i == _tab ? Colors.white : const Color(0xFF9AA1C4))),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
