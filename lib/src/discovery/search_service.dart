import 'discovery_models.dart';

class SearchSourceResult {
  const SearchSourceResult({
    required this.source,
    required this.items,
    this.error,
  });

  final SearchableVideoSource source;
  final List<VideoCard> items;
  final Object? error;
}

class SearchService {
  SearchService(List<VideoDiscoverySource> providers)
    : searchable = [
        for (final provider in providers)
          if (provider is SearchableVideoSource) provider,
      ];

  final List<SearchableVideoSource> searchable;

  Future<List<SearchSourceResult>> search(
    String keyword, {
    int page = 1,
  }) async {
    final query = keyword.trim();
    if (query.isEmpty) {
      return const [];
    }
    return Future.wait([
      for (final source in searchable)
        () async {
          try {
            final items = await source.search(query, page: page).timeout(const Duration(seconds: 25));
            return SearchSourceResult(source: source, items: items);
          } catch (error) {
            return SearchSourceResult(
              source: source,
              items: const [],
              error: error,
            );
          }
        }(),
    ]);
  }
}
