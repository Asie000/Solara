import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/discovery/discovery_models.dart';
import 'package:solara/src/discovery/filter_state_machine.dart';

void main() {
  const groups = [
    FilterGroup(
      key: 'channel',
      label: '频道',
      defaultValue: 'movie',
      options: [
        FilterOption(value: 'movie', label: '电影'),
        FilterOption(value: 'anime', label: '动漫'),
      ],
    ),
    FilterGroup(
      key: 'genre',
      label: '题材',
      defaultValue: 'scifi',
      dependsOn: 'channel',
      optionsByParent: {
        'movie': [
          FilterOption(value: 'scifi', label: '科幻'),
          FilterOption(value: 'action', label: '动作'),
        ],
        'anime': [
          FilterOption(value: 'school', label: '校园'),
          FilterOption(value: 'fantasy', label: '奇幻'),
        ],
      },
    ),
    FilterGroup(
      key: 'era',
      label: '年代',
      defaultValue: '2026',
      dependsOn: 'genre',
      optionsByParent: {
        'scifi': [
          FilterOption(value: '2026', label: '2026'),
          FilterOption(value: '2025', label: '2025'),
        ],
        'action': [FilterOption(value: '2024', label: '2024')],
        'school': [FilterOption(value: '2026', label: '2026')],
        'fantasy': [FilterOption(value: '2025', label: '2025')],
      },
    ),
  ];

  test('cascades dependents when a parent filter changes', () {
    final initial = initialFilterState(groups);
    expect(initial, {'channel': 'movie', 'genre': 'scifi', 'era': '2026'});

    final changed = applyFilterChange(groups, initial, 'channel', 'anime');
    expect(changed['channel'], 'anime');
    expect(changed['genre'], 'school');
    expect(changed['era'], '2026');

    final changedGenre = applyFilterChange(groups, changed, 'genre', 'fantasy');
    expect(changedGenre['era'], '2025');
  });
}
