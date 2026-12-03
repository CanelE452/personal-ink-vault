import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/ink/stack_rule.dart';

/// 맨 앞으로 · 맨 뒤로 (lasso ⋯ top row): the order rule on plain values.
/// Anything but a highlighter goes to the end (front) or the start (back)
/// of all that is not a highlighter, whatever its pen; a highlighter to the
/// end or start of its own colour and opacity, so it stays under the ink.
/// What is picked keeps its own order.
void main() {
  const ink = (highlighter: false, colour: 0xFF000000, alpha: 255);
  const red = (highlighter: false, colour: 0xFFFF0000, alpha: 255);
  const yellow = (highlighter: true, colour: 0xFFFFFF00, alpha: 100);
  const pale = (highlighter: true, colour: 0xFFFFFF00, alpha: 60);
  const green = (highlighter: true, colour: 0xFF00FF00, alpha: 100);

  test('front puts the picked ink last, in their own order', () {
    final items = [ink, red, ink, red, ink];
    expect(frontOrder(items, {0, 2}), [1, 3, 4, 0, 2]);
    expect(frontOrder(items, {4}), [0, 1, 2, 3, 4]);
  });

  test('back puts the picked ink first, in their own order', () {
    final items = [ink, red, ink, red, ink];
    expect(backOrder(items, {2, 4}), [2, 4, 0, 1, 3]);
    expect(backOrder(items, {0}), [0, 1, 2, 3, 4]);
  });

  test('a highlighter moves within its colour and opacity only', () {
    // highlighters first, as the page keeps them (EditorPage.layerCompare)
    final items = [green, yellow, yellow, pale, ink, ink];
    expect(frontOrder(items, {1}), [0, 2, 1, 3, 4, 5]);
    expect(backOrder(items, {2}), [0, 2, 1, 3, 4, 5]);
    // ink sent back goes after the highlighters, not under them
    expect(backOrder(items, {5}), [0, 1, 2, 3, 5, 4]);
    // a highlighter and ink picked together each keep to their own run
    expect(frontOrder(items, {1, 4}), [0, 2, 1, 3, 5, 4]);
    expect(backOrder(items, {2, 5}), [0, 2, 1, 3, 5, 4]);
  });

  test('nothing picked or everything picked keeps the order', () {
    final items = [yellow, ink, red];
    expect(frontOrder(items, {}), [0, 1, 2]);
    expect(backOrder(items, {}), [0, 1, 2]);
    expect(frontOrder(items, {0, 1, 2}), [0, 1, 2]);
    expect(backOrder(items, {0, 1, 2}), [0, 1, 2]);
    expect(frontOrder(const [], {}), isEmpty);
  });
}
