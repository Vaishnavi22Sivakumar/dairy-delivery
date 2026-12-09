import 'package:intl/intl.dart';

/// Money is paise on the wire. ₹60.00 = 6000.
String rupees(num paise, {bool decimals = false}) {
  final f = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: decimals || paise % 100 != 0 ? 2 : 0,
  );
  return f.format(paise / 100);
}

/// Business dates come from the server as IST 'YYYY-MM-DD' strings.
/// We never derive them from the phone's time zone.
String prettyDate(String ymd) {
  final d = DateTime.parse(ymd);
  return DateFormat('EEE, d MMM').format(d);
}

String istTime(String? iso) {
  if (iso == null) return '';
  final t = DateTime.parse(iso).toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateFormat('h:mm a').format(t);
}

/// Today's IST date from an instant (used only for display defaults).
String istDate(DateTime instant) {
  final t = instant.toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateFormat('yyyy-MM-dd').format(t);
}

String humanize(String? code) => (code ?? '').replaceAll('_', ' ');

const weekdayNames = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/// '20:00' -> '8 PM', '19:30' -> '7:30 PM'.
String clock12(String hhmm) {
  final p = hhmm.split(':');
  final h = int.tryParse(p[0]) ?? 0;
  final m = p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12${m == 0 ? '' : ':${m.toString().padLeft(2, '0')}'} ${h < 12 ? 'AM' : 'PM'}';
}
