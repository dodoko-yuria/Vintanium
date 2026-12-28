import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';

void main() {
  Widget wrap(Widget child) {
    return ChangeNotifierProvider<SettingsProvider>(
      create: (_) => SettingsProvider(),
      child: MaterialApp(
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  testWidgets('app icon exposes a single labelled tap action', (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;

    await tester.pumpWidget(
      wrap(
        AppIconAction(
          semanticLabel: 'Open Foo',
          onTap: () => taps++,
          child: const SizedBox(width: 56, height: 56),
        ),
      ),
    );

    final data = tester
        .getSemantics(find.byType(AppIconAction))
        .getSemanticsData();
    expect(data.label, 'Open Foo');
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(find.bySemanticsLabel('Open Foo'), findsOneWidget);

    await tester.tap(find.byType(InkWell));
    expect(taps, 1);

    handle.dispose();
  });

  testWidgets('toggle tile labels its switch and toggles it', (tester) async {
    final handle = tester.ensureSemantics();
    var value = false;

    await tester.pumpWidget(
      wrap(
        StatefulBuilder(
          builder: (context, setState) => ToggleTile(
            label: 'Flag',
            value: value,
            onChanged: (next) => setState(() => value = next),
          ),
        ),
      ),
    );

    final data = tester.getSemantics(find.byType(Switch)).getSemanticsData();
    expect(data.label, 'Flag');

    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(value, isTrue);

    handle.dispose();
  });
  testWidgets('classic navigation preserves state', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final navigationKey = GlobalKey<ClassicNavigationState>();
    final listKey = GlobalKey<_NavigationListState>();
    var added = 0;
    var leftList = 0;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.3),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => ClassicNavigation(
            key: navigationKey,
            appsBuilder: (_) => _NavigationList(key: listKey),
            addBuilder: (key, onAdded) => _NavigationDraft(
              key: key,
              onAdded: onAdded,
            ),
            importExportPage: const Scaffold(body: Text('Transfer page')),
            settingsPage: const Scaffold(body: Text('Settings page')),
            labels: const [
              'Applications',
              'Add application',
              'Import/export',
              'Settings',
            ],
            compactLabels: const ['Apps', 'Add', 'Import', 'Settings'],
            onLeaveApps: () => leftList++,
            onAppAdded: (id) {
              added++;
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: Text('Details $id')),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    try {
      expect(find.bySemanticsLabel(RegExp('Add application')), findsOneWidget);
      final listState = listKey.currentState!;
      await tester.enterText(find.byKey(const ValueKey('search')), 'query');
      await tester.drag(
        find.byKey(const ValueKey('items')),
        const Offset(0, -350),
      );
      await tester.pumpAndSettle();
      final offset = listState.controller.offset;
      expect(offset, greaterThan(0));

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(leftList, 1);
      await tester.enterText(find.byKey(const ValueKey('draft')), 'draft URL');
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text('draft URL'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.import_export));
      await tester.pumpAndSettle();
      expect(find.text('Transfer page'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expect(find.text('Settings page'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(navigationKey.currentState!.selectedIndex, 0);
      expect(listKey.currentState, same(listState));
      expect(listState.controller.offset, closeTo(offset, 1));
      expect(find.text('query'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text('draft URL'), findsOneWidget);
      await tester.tap(find.text('Save draft'));
      await tester.pumpAndSettle();
      expect(added, 1);
      expect(find.text('Details test-id'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(navigationKey.currentState!.selectedIndex, 0);
      expect(listKey.currentState, same(listState));
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text('draft URL'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}

class _NavigationList extends StatefulWidget {
  const _NavigationList({super.key});

  @override
  State<_NavigationList> createState() => _NavigationListState();
}

class _NavigationListState extends State<_NavigationList> {
  final ScrollController controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const TextField(key: ValueKey('search')),
        Expanded(
          child: ListView.builder(
            key: const ValueKey('items'),
            controller: controller,
            itemCount: 50,
            itemBuilder: (_, index) => ListTile(title: Text('Item $index')),
          ),
        ),
      ],
    ),
  );
}

class _NavigationDraft extends StatefulWidget {
  const _NavigationDraft({super.key, required this.onAdded});

  final ValueChanged<String> onAdded;

  @override
  State<_NavigationDraft> createState() => _NavigationDraftState();
}

class _NavigationDraftState extends State<_NavigationDraft> {
  final TextEditingController controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        TextField(key: const ValueKey('draft'), controller: controller),
        TextButton(
          onPressed: () => widget.onAdded('test-id'),
          child: const Text('Save draft'),
        ),
      ],
    ),
  );
}
