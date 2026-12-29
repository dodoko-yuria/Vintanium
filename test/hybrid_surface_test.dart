import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';

void main() {
    testWidgets('only opted-in cards lose their background in hybrid mode', (tester) async {
        await tester.pumpWidget(
            const MaterialApp(
                home: Scaffold(
                    body: HybridSurface(
                        enabled: true,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                                CardTile(flattenInHybrid: true, child: Text('Action')),
                                CardTile(child: Text('Field')),
                            ],
                        ),
                    ),
                ),
            ),
        );

        final cards = find.byType(CardTile);
        final actionMaterial = tester.widget<Material>(
            find.descendant(
                of: cards.at(0),
                matching: find.byType(Material),
            ),
        );
        final fieldMaterial = tester.widget<Material>(
            find.descendant(
                of: cards.at(1),
                matching: find.byType(Material),
            ),
        );
        expect(actionMaterial.type, MaterialType.transparency);
        expect(fieldMaterial.type, isNot(MaterialType.transparency));
        expect(tester.getSize(cards.at(0)).width, tester.getSize(cards.at(1)).width);
    });

    testWidgets('hybrid toggle rows respond across their width and respect disabled state', (tester) async {
        var value = false;
        await tester.pumpWidget(
            ChangeNotifierProvider(
                create: (_) => SettingsProvider(),
                child: MaterialApp(
                    home: Scaffold(
                        body: HybridSurface(
                            enabled: true,
                            child: StatefulBuilder(
                                builder: (context, setState) => Column(
                                    children: [
                                        CardTile(
                                            flattenInHybrid: true,
                                            padding: EdgeInsets.zero,
                                            child: ToggleTile(
                                                label: 'Enabled row',
                                                value: value,
                                                onChanged: (next) => setState(() => value = next),
                                            ),
                                        ),
                                        const CardTile(
                                            flattenInHybrid: true,
                                            padding: EdgeInsets.zero,
                                            child: ToggleTile(label: 'Disabled row', value: false, onChanged: null),
                                        ),
                                    ],
                                ),
                            ),
                        ),
                    ),
                ),
            ),
        );

        await tester.tap(find.text('Enabled row'));
        await tester.pump();
        expect(value, isTrue);
        final disabled = tester.widget<ListTile>(
            find.ancestor(of: find.text('Disabled row'), matching: find.byType(ListTile)),
        );
        expect(disabled.onTap, isNull);
    });

    testWidgets('hybrid dropdown uses a full-width transparent field and an opaque menu', (tester) async {
        final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);
        String? selected;
        await tester.pumpWidget(
            ChangeNotifierProvider(
                create: (_) => SettingsProvider(),
                child: MaterialApp(
                    theme: buildObtainiumTheme(scheme, null),
                    home: Scaffold(
                        body: HybridSurface(
                            enabled: true,
                            child: TvDropdownMenu<String>(
                                initialSelection: 'first',
                                label: const Text('Choice'),
                                dropdownMenuEntries: const [
                                    DropdownMenuEntry(value: 'first', label: 'First'),
                                    DropdownMenuEntry(value: 'second', label: 'Second'),
                                ],
                                onSelected: (value) => selected = value,
                            ),
                        ),
                    ),
                ),
            ),
        );

        final dropdown = tester.widget<DropdownMenu<String>>(find.byType(DropdownMenu<String>));
        final decoration = dropdown.inputDecorationTheme!;
        expect(decoration.filled, isFalse);
        expect(decoration.focusedBorder, InputBorder.none);
        expect(dropdown.menuStyle!.backgroundColor!.resolve({}), scheme.surfaceContainer);
        final rect = tester.getRect(find.byType(DropdownMenu<String>));
        expect(rect.width, tester.getSize(find.byType(Scaffold)).width);
        await tester.tapAt(Offset(rect.left + 2, rect.center.dy));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Second'));
        await tester.pumpAndSettle();
        expect(selected, 'second');
    });
}
