class ExploreSubTab {
  const ExploreSubTab({required this.id, required this.label});

  final String id;
  final String label;

  Map<String, dynamic> toJson() => {'id': id, 'label': label};

  factory ExploreSubTab.fromJson(Map<String, dynamic> json) {
    return ExploreSubTab(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
    );
  }
}

class ExploreConfig {
  const ExploreConfig({
    required this.id,
    required this.title,
    this.type = ExploreKind.feed,
    this.aspectRatio = CardAspectRatio.wide,
    this.subTabs = const [],
  });

  final String id;
  final String title;
  final ExploreKind type;
  final CardAspectRatio aspectRatio;
  final List<ExploreSubTab> subTabs;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'type': type.wireValue,
      if (aspectRatio != CardAspectRatio.wide)
        'aspectRatio': aspectRatio.wireValue,
      if (subTabs.isNotEmpty)
        'subTabs': subTabs.map((tab) => tab.toJson()).toList(),
    };
  }

  factory ExploreConfig.fromJson(Map<String, dynamic> json) {
    return ExploreConfig(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      type: ExploreKind.fromWire(json['type']),
      aspectRatio: CardAspectRatio.fromWire(json['aspectRatio']),
      subTabs: [
        for (final item in json['subTabs'] as List? ?? const [])
          ExploreSubTab.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
    );
  }
}

enum ExploreKind {
  feed('feed'),
  schedule('schedule');

  const ExploreKind(this.wireValue);

  final String wireValue;

  static ExploreKind fromWire(Object? value) =>
      value == 'schedule' ? ExploreKind.schedule : ExploreKind.feed;
}

enum CardAspectRatio {
  wide('16:9', 16 / 9),
  poster('2:3', 2 / 3);

  const CardAspectRatio(this.wireValue, this.ratio);

  final String wireValue;
  final double ratio;

  static CardAspectRatio fromWire(Object? value) =>
      value == '2:3' ? CardAspectRatio.poster : CardAspectRatio.wide;
}

class FilterOption {
  const FilterOption({required this.value, required this.label});

  final String value;
  final String label;

  Map<String, dynamic> toJson() => {'value': value, 'label': label};

  factory FilterOption.fromJson(Map<String, dynamic> json) {
    return FilterOption(
      value: json['value']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
    );
  }
}

class FilterGroup {
  const FilterGroup({
    required this.key,
    required this.label,
    required this.defaultValue,
    this.dependsOn,
    this.options = const [],
    this.optionsByParent = const {},
  });

  final String key;
  final String label;
  final String defaultValue;
  final String? dependsOn;
  final List<FilterOption> options;
  final Map<String, List<FilterOption>> optionsByParent;

  List<FilterOption> optionsFor(Map<String, String> currentFilters) {
    final parent = dependsOn;
    if (parent == null) {
      return options;
    }
    return optionsByParent[currentFilters[parent]] ??
        optionsByParent.values.firstOrNull ??
        const [];
  }

  Map<String, dynamic> toJson() {
    return {
      'key': key,
      'label': label,
      'defaultValue': defaultValue,
      if (dependsOn != null) 'dependsOn': dependsOn,
      if (options.isNotEmpty)
        'options': options.map((option) => option.toJson()).toList(),
      if (optionsByParent.isNotEmpty)
        'optionsByParent': {
          for (final entry in optionsByParent.entries)
            entry.key: entry.value.map((option) => option.toJson()).toList(),
        },
    };
  }

  factory FilterGroup.fromJson(Map<String, dynamic> json) {
    final rawByParent = json['optionsByParent'];
    return FilterGroup(
      key: json['key'] as String? ?? '',
      label: json['label'] as String? ?? '',
      defaultValue: json['defaultValue']?.toString() ?? '',
      dependsOn: json['dependsOn'] as String?,
      options: [
        for (final item in json['options'] as List? ?? const [])
          FilterOption.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
      optionsByParent: rawByParent is Map
          ? {
              for (final entry in rawByParent.entries)
                entry.key.toString(): [
                  for (final item in entry.value as List)
                    FilterOption.fromJson(
                      Map<String, dynamic>.from(item as Map),
                    ),
                ],
            }
          : const {},
    );
  }
}

class CategoryConfig {
  const CategoryConfig({
    required this.id,
    required this.title,
    this.mode = CategoryMode.filter,
    this.aspectRatio = CardAspectRatio.wide,
    this.isDynamic = false,
    this.groups = const [],
  });

  final String id;
  final String title;
  final CategoryMode mode;
  final CardAspectRatio aspectRatio;
  final bool isDynamic;
  final List<FilterGroup> groups;

  CategoryConfig copyWith({List<FilterGroup>? groups}) {
    return CategoryConfig(
      id: id,
      title: title,
      mode: mode,
      aspectRatio: aspectRatio,
      isDynamic: isDynamic,
      groups: groups ?? this.groups,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'mode': mode.wireValue,
      'aspectRatio': aspectRatio.wireValue,
      'isDynamic': isDynamic,
      'groups': groups.map((group) => group.toJson()).toList(),
    };
  }

  factory CategoryConfig.fromJson(Map<String, dynamic> json) {
    return CategoryConfig(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      mode: CategoryMode.fromWire(json['mode']),
      aspectRatio: CardAspectRatio.fromWire(json['aspectRatio']),
      isDynamic: json['isDynamic'] == true,
      groups: [
        for (final item in json['groups'] as List? ?? const [])
          FilterGroup.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
    );
  }
}

enum CategoryMode {
  filter('filter'),
  directory('directory');

  const CategoryMode(this.wireValue);

  final String wireValue;

  static CategoryMode fromWire(Object? value) =>
      value == 'directory' ? CategoryMode.directory : CategoryMode.filter;
}

class VideoCard {
  const VideoCard({
    required this.sourceKey,
    required this.videoId,
    required this.title,
    required this.coverUrl,
    this.aspectRatio = CardAspectRatio.wide,
    this.author,
    this.durationText,
    this.statusBadge,
    this.rank,
    this.statText,
    this.updatedAtText,
    this.isDirectory = false,
    this.payload = const {},
  });

  final String sourceKey;
  final String videoId;
  final String title;
  final String coverUrl;
  final CardAspectRatio aspectRatio;
  final String? author;
  final String? durationText;
  final String? statusBadge;
  final int? rank;
  final String? statText;
  final String? updatedAtText;
  final bool isDirectory;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() {
    return {
      'sourceKey': sourceKey,
      'videoId': videoId,
      'title': title,
      'coverUrl': coverUrl,
      'aspectRatio': aspectRatio.wireValue,
      if (author != null) 'author': author,
      if (durationText != null) 'durationText': durationText,
      if (statusBadge != null) 'statusBadge': statusBadge,
      if (rank != null) 'rank': rank,
      if (statText != null) 'statText': statText,
      if (updatedAtText != null) 'updatedAtText': updatedAtText,
      if (isDirectory) 'isDirectory': true,
      if (payload.isNotEmpty) 'payload': payload,
    };
  }

  factory VideoCard.fromJson(Map<String, dynamic> json) {
    return VideoCard(
      sourceKey: json['sourceKey'] as String? ?? '',
      videoId: json['videoId']?.toString() ?? '',
      title: json['title'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      aspectRatio: CardAspectRatio.fromWire(json['aspectRatio']),
      author: json['author'] as String?,
      durationText: json['durationText'] as String?,
      statusBadge: json['statusBadge'] as String?,
      rank: int.tryParse(json['rank']?.toString() ?? ''),
      statText: json['statText'] as String?,
      updatedAtText: json['updatedAtText'] as String?,
      isDirectory: json['isDirectory'] == true,
      payload: json['payload'] is Map
          ? Map<String, dynamic>.from(json['payload'] as Map)
          : const {},
    );
  }
}

class PagedResult<T> {
  const PagedResult({
    required this.items,
    required this.hasMore,
    this.nextPage,
    this.nextCursor,
  });

  final List<T> items;
  final bool hasMore;
  final int? nextPage;
  final String? nextCursor;

  Map<String, dynamic> toJson(
    Map<String, dynamic> Function(T item) encodeItem,
  ) {
    return {
      'items': items.map(encodeItem).toList(),
      'hasMore': hasMore,
      if (nextPage != null) 'nextPage': nextPage,
      if (nextCursor != null) 'nextCursor': nextCursor,
    };
  }

  factory PagedResult.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic> json) decodeItem,
  ) {
    return PagedResult(
      items: [
        for (final item in json['items'] as List? ?? const [])
          decodeItem(Map<String, dynamic>.from(item as Map)),
      ],
      hasMore: json['hasMore'] == true,
      nextPage: int.tryParse(json['nextPage']?.toString() ?? ''),
      nextCursor: json['nextCursor'] as String?,
    );
  }
}

class PinnedCategory {
  const PinnedCategory({
    required this.id,
    required this.sourceKey,
    required this.label,
    required this.entryType,
    required this.params,
    required this.sortOrder,
    required this.updatedAt,
  });

  final String id;
  final String sourceKey;
  final String label;
  final String entryType;
  final Map<String, dynamic> params;
  final int sortOrder;
  final DateTime updatedAt;
}

abstract interface class VideoDiscoverySource {
  String get sourceKey;
  String get name;
  List<ExploreConfig> get exploreConfigs;
  List<CategoryConfig> get categoryConfigs;

  Future<List<FilterGroup>> getCategories(String categoryId);

  Future<PagedResult<VideoCard>> getExplore({
    required String exploreId,
    String? subTabId,
    int page = 1,
    String? cursor,
  });

  Future<Map<int, List<VideoCard>>> getSchedule({required String exploreId});

  Future<PagedResult<VideoCard>> getCategory({
    required String categoryId,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
  });
}

abstract interface class SearchableVideoSource implements VideoDiscoverySource {
  Future<List<VideoCard>> search(String keyword, {int page = 1});
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
