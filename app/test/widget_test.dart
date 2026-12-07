import 'package:dairy_app/core/format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rupees formats paise', () {
    expect(rupees(6000), '₹60');
    expect(rupees(6050), '₹60.50');
  });

  test('istDate uses IST regardless of device zone', () {
    // 19:00 UTC on 7 Dec is 00:30 IST on 8 Dec.
    expect(istDate(DateTime.utc(2026, 12, 7, 19)), '2026-12-08');
  });
}
