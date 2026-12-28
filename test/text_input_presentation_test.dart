import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('generated text rows stay transparent and keep help separate', (
    tester,
  ) async {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.teal);
    Map<String, dynamic> values = {};
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => SettingsProvider(),
        child: MaterialApp(
          theme: buildObtainiumTheme(scheme, null),
          home: Scaffold(
            body: HybridSurface(
              enabled: true,
              child: GeneratedForm(
                tileMode: true,
                items: [
                  [
                    GeneratedFormTextField(
                      'token',
                      label: 'Long token label',
                      password: true,
                      helpUrl: 'https://example.com/help',
                    ),
                    GeneratedFormTextField('proxy', label: 'Proxy'),
                  ],
                ],
                onValueChanges: (v, _, _) => values = v,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final card = tester.widget<CardTile>(find.byType(CardTile));
    expect(card.transparent, isTrue);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(2));
    final tokenInput = find.descendant(
      of: fields.first,
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(tokenInput).obscureText, isTrue);
    expect(find.byIcon(Icons.open_in_new), findsOneWidget);
    final theme = Theme.of(tester.element(fields.first)).inputDecorationTheme;
    expect(theme.filled, isFalse);
    expect(theme.enabledBorder, isA<UnderlineInputBorder>());
    expect(theme.focusedBorder, isA<UnderlineInputBorder>());
    expect(theme.errorBorder, isA<UnderlineInputBorder>());

    await tester.enterText(fields.last, 'example.org');
    await tester.pump();
    expect(values['proxy'], 'example.org');
  });
}
