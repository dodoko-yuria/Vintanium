import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_detail_widgets.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: Material(child: child)),
);

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  testWidgets('only the provided icon handles opening the app', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      _wrap(
        AppHeaderCard(
          icon: InkWell(
            key: const Key('launch-icon'),
            onTap: () => opened++,
            child: const SizedBox(width: 56, height: 56),
          ),
          name: 'Vintanium',
          author: 'Author',
        ),
      ),
    );

    await tester.tap(find.text('Vintanium'));
    expect(opened, 0);
    await tester.tap(find.byKey(const Key('launch-icon')));
    expect(opened, 1);
    expect(find.text('Open'), findsNothing);
  });

  testWidgets('the hybrid header keeps the primary action', (tester) async {
    var updated = 0;
    await tester.pumpWidget(
      _wrap(
        AppHeaderCard(
          icon: const SizedBox(width: 56, height: 56),
          name: 'Vintanium',
          author: 'Author',
          hybrid: true,
          primaryActionLabel: 'Update',
          primaryAction: FilledButton.icon(
            onPressed: () => updated++,
            icon: const Icon(Icons.system_update_alt_rounded),
            label: const Text('Update'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Update'));
    expect(updated, 1);
    expect(find.text('Open'), findsNothing);
  });
}
