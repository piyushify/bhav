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

  test('amount accepts commas and rejects bad input', () {
    expect(amount('1,200'), 1200);
    expect(amount('-5'), null);
    expect(amount('abc'), null);
  });

  test('category loops are broken and orphans left out', () {
    expect(liveParents({'a': 'b', 'b': 'a', 'c': 'gone'}), {'a': null, 'b': 'a'});
  });

  test('two recounts of one shelf do not add up', () {
    var n = applyMove(8, 'count', 10);
    n = applyMove(n, 'count', 10);
    expect(applyMove(n, null, -2), 8);
  });

  test('uid makes different ids', () {
    expect(uid() == uid(), false);
  });
}
