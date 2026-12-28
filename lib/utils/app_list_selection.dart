import 'dart:async';

Set<String> appListActionIds({
  required Iterable<String> visibleIds,
  required Set<String> selectedIds,
  required bool selectionActive,
}) {
  final visible = visibleIds.toSet();
  return selectionActive ? visible.intersection(selectedIds) : visible;
}

class AppSearchDebouncer {
  Timer? _timer;

  void schedule(String value, void Function(String) apply) {
    cancel();
    _timer = Timer(const Duration(milliseconds: 300), () {
      _timer = null;
      apply(value);
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
