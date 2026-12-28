import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'discovery_cache.dart';
import 'discovery_models.dart';

class DiscoveryService {
  DiscoveryService({required this.providers, required this.cache})
    : assert(providers.isNotEmpty);

  final List<VideoDiscoverySource> providers;
  final DiscoveryCacheStore cache;

  VideoDiscoverySource get defaultProvider => providers.first;

  VideoDiscoverySource? providerByKey(String key) {
    for (final provider in providers) {
      if (provider.sourceKey == key) {
        return provider;
      }
    }
    return null;
  }

  Future<List<FilterGroup>> getCategories(
    VideoDiscoverySource provider,
    String categoryId, {
    bool forceRefresh = false,
  }) async {
    final schemaKey = '${provider.sourceKey}@schema-v2';
    if (!forceRefresh) {
      final cached = cache.readCategoryGroups(schemaKey, categoryId);
      if (cached != null) {
        return cached;
      }
    }
    final groups = await provider.getCategories(categoryId);
    cache.writeCategoryGroups(schemaKey, categoryId, groups);
    return groups;
  }

  Future<PagedResult<VideoCard>> getExplore({
    required VideoDiscoverySource provider,
    required ExploreConfig config,
    String? subTabId,
    int page = 1,
    String? cursor,
    bool refresh = false,
  }) async {
    final cacheKey =
        '${provider.sourceKey}:explore:${config.id}:${subTabId ?? 'all'}:first';
    final cacheable = page == 1 && cursor == null;
    if (cacheable && !refresh) {
      final cached = cache.readFeed(cacheKey);
      if (cached != null) {
        return PagedResult.fromJson(cached, VideoCard.fromJson);
      }
    }
    final result = await provider.getExplore(
      exploreId: config.id,
      subTabId: subTabId,
      page: page,
      cursor: cursor,
    );
    if (cacheable) {
      cache.writeFeed(cacheKey, result.toJson((item) => item.toJson()));
    }
    return result;
  }

  Future<Map<int, List<VideoCard>>> getSchedule({
    required VideoDiscoverySource provider,
    required ExploreConfig config,
    bool refresh = false,
  }) async {
    final cacheKey = '${provider.sourceKey}:schedule:${config.id}';
    if (!refresh) {
      final cached = cache.readFeed(cacheKey);
      if (cached != null) {
        try {
          return {
            for (final entry in cached.entries)
              int.parse(entry.key): [
                for (final item in entry.value as List)
                  VideoCard.fromJson(Map<String, dynamic>.from(item as Map)),
              ],
          };
        } catch (_) {
          // Ignore invalid stale cache and fetch again.
        }
      }
    }
    final result = await provider.getSchedule(exploreId: config.id);
    cache.writeFeed(cacheKey, {
      for (final entry in result.entries)
        entry.key.toString(): entry.value.map((item) => item.toJson()).toList(),
    });
    return result;
  }

  Future<PagedResult<VideoCard>> getCategory({
    required VideoDiscoverySource provider,
    required CategoryConfig config,
    Map<String, String> filters = const {},
    String? path,
    int page = 1,
    String? cursor,
    bool refresh = false,
  }) async {
    final stableFilters = {
      for (final key in filters.keys.toList()..sort()) key: filters[key]!,
    };
    final filterHash = sha1
        .convert(utf8.encode(jsonEncode(stableFilters)))
        .toString();
    final pathHash = path == null
        ? 'root'
        : sha1.convert(utf8.encode(path)).toString().substring(0, 12);
    final cacheKey =
        '${provider.sourceKey}:category:${config.id}:$filterHash:$pathHash:first';
    final cacheable = page == 1 && cursor == null;
    if (cacheable && !refresh) {
      final cached = cache.readFeed(cacheKey);
      if (cached != null) {
        return PagedResult.fromJson(cached, VideoCard.fromJson);
      }
    }
    final result = await provider.getCategory(
      categoryId: config.id,
      filters: stableFilters,
      path: path,
      page: page,
      cursor: cursor,
    );
    if (cacheable) {
      cache.writeFeed(cacheKey, result.toJson((item) => item.toJson()));
    }
    return result;
  }
}
