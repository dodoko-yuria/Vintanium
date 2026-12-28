import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/pages/app.dart';

void main() {
  test('keeps all actions when the row has enough room', () {
    final layout = classicDetailActionsForWidth(
      width: 324,
      primaryWidth: 100,
      leadingCount: 2,
      hasMenu: true,
      hasRemove: true,
    );
    expect(layout.leadingCount, 2);
    expect(layout.showRemove, isTrue);
  });

  test('moves leading actions into the menu before moving removal', () {
    final layout = classicDetailActionsForWidth(
      width: 250,
      primaryWidth: 100,
      leadingCount: 2,
      hasMenu: false,
      hasRemove: true,
    );
    expect(layout.leadingCount, 0);
    expect(layout.showRemove, isTrue);
  });

  test('moves removal into the menu when the primary action needs room', () {
    final layout = classicDetailActionsForWidth(
      width: 210,
      primaryWidth: 100,
      leadingCount: 2,
      hasMenu: true,
      hasRemove: true,
    );
    expect(layout.leadingCount, 0);
    expect(layout.showRemove, isFalse);
  });

  test('keeps the primary action available for large text', () {
    final layout = classicDetailActionsForWidth(
      width: 250,
      primaryWidth: 250,
      leadingCount: 3,
      hasMenu: false,
      hasRemove: true,
    );
    expect(layout.leadingCount, 0);
    expect(layout.showRemove, isFalse);
  });

  test('does not reserve space for absent actions', () {
    final layout = classicDetailActionsForWidth(
      width: 120,
      primaryWidth: 100,
      leadingCount: 0,
      hasMenu: false,
      hasRemove: false,
    );
    expect(layout.leadingCount, 0);
    expect(layout.showRemove, isFalse);
  });
}
