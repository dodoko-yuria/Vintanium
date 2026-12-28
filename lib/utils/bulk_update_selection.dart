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
    bool get installDefault => updates.isEmpty && installs.isNotEmpty;
    bool get trackedDefault => updates.isEmpty && installs.isEmpty && tracked.isNotEmpty;

    static bool hasSelection(Map<String, dynamic> values) =>
            values['updates'] == true ||
            values['installs'] == true ||
            values['trackonlies'] == true;

    Set<String> selected(Map<String, dynamic> values) => {
        if (values['updates'] == true) ...updates,
        if (values['installs'] == true) ...installs,
        if (values['trackonlies'] == true) ...tracked,
    };
}
