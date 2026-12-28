import 'package:material_ui/material_ui.dart';

class HybridSurface extends InheritedWidget {
    const HybridSurface({
        super.key,
        required this.enabled,
        required super.child,
    });

    final bool enabled;

    static bool of(BuildContext context) =>
            context.dependOnInheritedWidgetOfExactType<HybridSurface>()?.enabled ??
            false;

    static bool isActive(BuildContext context) =>
            context.getInheritedWidgetOfExactType<HybridSurface>()?.enabled ?? false;

    static Widget wrapRoute(BuildContext context, Widget child) =>
            HybridSurface(enabled: isActive(context), child: child);

    @override
    bool updateShouldNotify(HybridSurface oldWidget) =>
            enabled != oldWidget.enabled;
}
