import 'discovery_models.dart';

/// Applies one filter change and resets every dependent group in cascade.
Map<String, String> applyFilterChange(
  List<FilterGroup> groups,
  Map<String, String> currentFilters,
  String changedKey,
  String newValue,
) {
  final next = Map<String, String>.from(currentFilters);
  next[changedKey] = newValue;

  final queue = <String>[changedKey];
  final visited = <String>{};
  while (queue.isNotEmpty) {
    final parentKey = queue.removeAt(0);
    if (!visited.add(parentKey)) {
      continue;
    }
    for (final group in groups) {
      if (group.dependsOn != parentKey) {
        continue;
      }
      final options = group.optionsFor(next);
      next[group.key] = options.isEmpty ? '' : options.first.value;
      queue.add(group.key);
    }
  }
  return next;
}

Map<String, String> initialFilterState(List<FilterGroup> groups) {
  final filters = <String, String>{};
  for (final group in groups) {
    if (group.dependsOn == null) {
      filters[group.key] = group.defaultValue.isNotEmpty
          ? group.defaultValue
          : (group.options.isEmpty ? '' : group.options.first.value);
    }
  }
  for (final group in groups.where((group) => group.dependsOn != null)) {
    final options = group.optionsFor(filters);
    final preferred = group.defaultValue;
    filters[group.key] = options.any((option) => option.value == preferred)
        ? preferred
        : (options.isEmpty ? '' : options.first.value);
  }
  return filters;
}
