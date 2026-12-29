class BulkUpdateSelection {
    factory BulkUpdateSelection({
        required Iterable<String> updates,
        required Iterable<String> installs,
        required Iterable<String> tracked,
    }) {
        final uniqueUpdates = updates.toSet();
        final uniqueInstalls = installs.toSet()..removeAll(uniqueUpdates);
        final uniqueTracked = tracked.toSet()
            ..removeAll(uniqueUpdates)
            ..removeAll(uniqueInstalls);
        return BulkUpdateSelection._(
            Set.unmodifiable(uniqueUpdates),
            Set.unmodifiable(uniqueInstalls),
            Set.unmodifiable(uniqueTracked),
        );
    }

    const BulkUpdateSelection._(this.updates, this.installs, this.tracked);

    final Set<String> updates;
    final Set<String> installs;
    final Set<String> tracked;

    int get total => updates.length + installs.length + tracked.length;

    bool get updateDefault => updates.isNotEmpty;
    bool get installDefault => false;
    bool get trackedDefault => false;

    static bool hasSelection(Map<String, dynamic> values) =>
            values['updates'] == true ||
            values['installs'] == true ||
            values['trackonlies'] == true;

    Set<String> selected(Map<String, dynamic> values, {BulkUpdateSelection? current}) => {
        if (values['updates'] == true)
            ...updates.where((current ?? this).updates.contains),
        if (values['installs'] == true)
            ...installs.where((current ?? this).installs.contains),
        if (values['trackonlies'] == true)
            ...tracked.where((current ?? this).tracked.contains),
    };
}
