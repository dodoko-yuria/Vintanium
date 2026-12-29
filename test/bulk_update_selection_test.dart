import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/utils/bulk_update_selection.dart';

void main() {
    test('defaults to updates when all groups are available', () {
        final selection = BulkUpdateSelection(
            updates: List.generate(15, (i) => 'update$i'),
            installs: List.generate(16, (i) => 'install$i'),
            tracked: ['tracked'],
        );

        expect(selection.total, 32);
        expect(selection.updateDefault, isTrue);
        expect(selection.installDefault, isFalse);
        expect(selection.trackedDefault, isFalse);
    });

    test('confirmation defaults select only installed updates on every opening', () {
        final selection = BulkUpdateSelection(
            updates: List.generate(15, (i) => 'update$i'),
            installs: List.generate(16, (i) => 'install$i'),
            tracked: ['tracked'],
        );
        final defaults = {
            'updates': selection.updateDefault,
            'installs': selection.installDefault,
            'trackonlies': selection.trackedDefault,
        };

        expect(selection.total, 32);
        expect(selection.selected(defaults), selection.updates);
        expect(selection.selected({'installs': true}), hasLength(16));
        expect(selection.selected({'trackonlies': true}), {'tracked'});
        expect(selection.selected({}), isEmpty);
        expect(selection.installDefault, isFalse);
        expect(selection.trackedDefault, isFalse);
    });

    test('installs and tracked apps are never selected by default', () {
        final installs = BulkUpdateSelection(
            updates: const [],
            installs: ['install'],
            tracked: ['tracked'],
        );
        expect(installs.updateDefault, isFalse);
        expect(installs.installDefault, isFalse);
        expect(installs.trackedDefault, isFalse);

        final tracked = BulkUpdateSelection(
            updates: const [],
            installs: const [],
            tracked: ['tracked'],
        );
        expect(tracked.trackedDefault, isFalse);
        expect(tracked.updateDefault, isFalse);
        expect(tracked.installDefault, isFalse);
    });

    test('only includes selected groups and removes duplicates', () {
        final selection = BulkUpdateSelection(
            updates: ['a', 'a'],
            installs: ['a', 'b'],
            tracked: ['b', 'c', 'c'],
        );

        expect(selection.total, 3);
        expect(selection.selected({'installs': true, 'trackonlies': true}), {'b', 'c'});
        expect(selection.selected({'updates': true}), {'a'});
        expect(selection.selected({}), isEmpty);
        expect(selection.selected({'trackonlies': true}), {'c'});
        expect(BulkUpdateSelection.hasSelection({}), isFalse);
        expect(BulkUpdateSelection.hasSelection({'trackonlies': true}), isTrue);
    });

    test('confirmation excludes moved, missing and newly visible apps', () {
        final original = BulkUpdateSelection(
            updates: ['update', 'removed', 'uninstalled'],
            installs: ['install', 'nowTracked'],
            tracked: ['tracked', 'nowInstalled'],
        );
        final current = BulkUpdateSelection(
            updates: ['update', 'new', 'nowInstalled'],
            installs: ['install', 'uninstalled'],
            tracked: ['tracked', 'nowTracked'],
        );
        expect(original.selected({'updates': true}, current: current), {'update'});
        expect(
            original.selected({
                'updates': true,
                'installs': true,
                'trackonlies': true,
            }, current: current),
            {'update', 'install', 'tracked'},
        );
    });

    test('empty groups have no default selection', () {
        final selection = BulkUpdateSelection(
            updates: const [],
            installs: const [],
            tracked: const [],
        );
        expect(selection.total, 0);
        expect(selection.updateDefault || selection.installDefault || selection.trackedDefault, isFalse);
    });
}
