import 'package:flutter_test/flutter_test.dart';
import 'package:bhav/store.dart';

void main() {
  test('money shows whole amounts without decimals', () {
    expect(money(250), '250');
    expect(money(10.0), '10');
    expect(money(99.5), '99.50');
  });

  test('parsePrices keeps only valid numbers', () {
    expect(parsePrices(['100', '', 'abc', '120.5', '']), {'cp': 100.0, 'ur': 120.5});
  });

  test('uid makes different ids', () {
    expect(uid() == uid(), false);
  });
}
