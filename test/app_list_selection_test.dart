import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/utils/app_list_selection.dart';

void main() {
    AppInMemory app(String id, String name, List<String> categories) {
        return AppInMemory(
            App(
                id: id,
                url: 'https://example.com/$id',
                author: 'Author',
                name: name,
                latestVersion: '2',
                installedVersion: '1',
                preferredApkIndex: 0,
                additionalSettings: const {},
                categories: categories,
            ),
            null,
            null,
            null,
            sourceType: 'GitHub',
        );
    }

    test('deduplicates apps shown in several categories', () {
        final apps = [app('a', 'Alpha', ['Tools', 'Games'])];
        final visible = AppListBuilder.filter(
            apps,
            AppsFilter(categoryFilter: {'Tools', 'Games'}),
            SettingsProvider(),
        );
        expect(
            appListActionIds(
                visibleIds: [for (final entry in visible) ...entry.app.categories.map((_) => entry.app.id)],
                selectedIds: {'a'},
                selectionActive: true,
            ),
            {'a'},
        );
    });

    test('bulk actions use only selected apps still visible after filtering', () {
        final apps = [
            app('a', 'Alpha', ['Tools']),
            app('b', 'Beta', ['Games']),
            app('c', 'Gamma', ['Tools']),
            app('d', 'Delta', ['Games']),
            app('e', 'Epsilon', []),
        ];
        final visible = AppListBuilder.filter(
            apps,
            AppsFilter(categoryFilter: {'Tools'}),
            SettingsProvider(),
        );
        expect(
            appListActionIds(
                visibleIds: visible.map((entry) => entry.app.id),
                selectedIds: {'a', 'b'},
                selectionActive: true,
            ),
            {'a'},
        );
        final reconciled = appListActionIds(
            visibleIds: visible.map((entry) => entry.app.id),
            selectedIds: {'a', 'b', 'c'},
            selectionActive: true,
        );
        expect(reconciled, {'a', 'c'});
        expect(
            appListActionIds(
                visibleIds: const [],
                selectedIds: reconciled,
                selectionActive: true,
            ),
            isEmpty,
        );
        expect(
            appListActionIds(
                visibleIds: visible.map((entry) => entry.app.id),
                selectedIds: const {},
                selectionActive: true,
            ),
            isEmpty,
        );
    });

    test('an unselected single pending app remains a bulk target', () {
        final visible = AppListBuilder.filter(
            [app('a', 'Alpha', ['Tools'])],
            AppsFilter(nameFilter: 'alpha', sourceFilter: 'GitHub'),
            SettingsProvider(),
        );
        expect(
            appListActionIds(
                visibleIds: visible.map((entry) => entry.app.id),
                selectedIds: const {},
                selectionActive: false,
            ),
            {'a'},
        );
    });

    testWidgets('cancelling pending search prevents a stale query from returning', (tester) async {
        final debounce = AppSearchDebouncer();
        var query = '';
        debounce.schedule('old', (value) => query = value);
        await tester.pump(const Duration(milliseconds: 299));
        debounce.cancel();
        query = '';
        await tester.pump(const Duration(milliseconds: 301));
        expect(query, isEmpty);
        debounce.schedule('new', (value) => query = value);
        await tester.pump(const Duration(milliseconds: 300));
        expect(query, 'new');
        debounce.cancel();
    });
}
