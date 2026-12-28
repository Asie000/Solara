import 'discovery_models.dart';

enum RemoteSourceKind {
  webdav('webdav'),
  alist('alist');

  const RemoteSourceKind(this.wireValue);

  final String wireValue;

  static RemoteSourceKind fromWire(Object? value) =>
      value == 'alist' ? RemoteSourceKind.alist : RemoteSourceKind.webdav;
}

abstract class RemoteSourceConfig {
  const RemoteSourceConfig({
    required this.sourceKey,
    required this.name,
    required this.baseUrl,
    this.rootPath = '/',
  });

  final String sourceKey;
  final String name;
  final String baseUrl;
  final String rootPath;

  RemoteSourceKind get kind;

  String get endpoint => baseUrl;

  Map<String, dynamic> toJson();

  static RemoteSourceConfig fromJson(Map<String, dynamic> json) {
    final kind = RemoteSourceKind.fromWire(json['kind']);
    return switch (kind) {
      RemoteSourceKind.webdav => WebDavSourceConfig.fromJson(json),
      RemoteSourceKind.alist => AlistSourceConfig.fromJson(json),
    };
  }
}

class WebDavSourceConfig extends RemoteSourceConfig {
  const WebDavSourceConfig({
    required super.sourceKey,
    required super.name,
    required super.baseUrl,
    super.rootPath = '/',
    this.username = '',
    this.password = '',
    this.bearerToken = '',
  });

  final String username;
  final String password;
  final String bearerToken;

  @override
  RemoteSourceKind get kind => RemoteSourceKind.webdav;

  WebDavSourceConfig copyWith({
    String? name,
    String? baseUrl,
    String? rootPath,
    String? username,
    String? password,
    String? bearerToken,
  }) {
    return WebDavSourceConfig(
      sourceKey: sourceKey,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      rootPath: rootPath ?? this.rootPath,
      username: username ?? this.username,
      password: password ?? this.password,
      bearerToken: bearerToken ?? this.bearerToken,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'kind': kind.wireValue,
    'sourceKey': sourceKey,
    'name': name,
    'baseUrl': baseUrl,
    'rootPath': rootPath,
    'username': username,
    'password': password,
    'bearerToken': bearerToken,
  };

  factory WebDavSourceConfig.fromJson(Map<String, dynamic> json) {
    return WebDavSourceConfig(
      sourceKey: json['sourceKey'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['baseUrl'] as String? ?? '',
      rootPath: normalizeRemotePath(json['rootPath'] as String? ?? '/'),
      username: json['username'] as String? ?? '',
      password: json['password'] as String? ?? '',
      bearerToken: json['bearerToken'] as String? ?? '',
    );
  }
}

class AlistSourceConfig extends RemoteSourceConfig {
  const AlistSourceConfig({
    required super.sourceKey,
    required super.name,
    required super.baseUrl,
    super.rootPath = '/',
    this.token = '',
    this.pathPassword = '',
  });

  final String token;
  final String pathPassword;

  @override
  RemoteSourceKind get kind => RemoteSourceKind.alist;

  AlistSourceConfig copyWith({
    String? name,
    String? baseUrl,
    String? rootPath,
    String? token,
    String? pathPassword,
  }) {
    return AlistSourceConfig(
      sourceKey: sourceKey,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      rootPath: rootPath ?? this.rootPath,
      token: token ?? this.token,
      pathPassword: pathPassword ?? this.pathPassword,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
    'kind': kind.wireValue,
    'sourceKey': sourceKey,
    'name': name,
    'baseUrl': baseUrl,
    'rootPath': rootPath,
    'token': token,
    'pathPassword': pathPassword,
  };

  factory AlistSourceConfig.fromJson(Map<String, dynamic> json) {
    return AlistSourceConfig(
      sourceKey: json['sourceKey'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['baseUrl'] as String? ?? '',
      rootPath: normalizeRemotePath(json['rootPath'] as String? ?? '/'),
      token: json['token'] as String? ?? '',
      pathPassword: json['pathPassword'] as String? ?? '',
    );
  }
}

class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size = 0,
    this.modifiedAt,
    this.contentType = '',
    this.thumbnailUrl = '',
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int size;
  final DateTime? modifiedAt;
  final String contentType;
  final String thumbnailUrl;
}

class RemoteFilePage {
  const RemoteFilePage({
    required this.entries,
    this.hasMore = false,
    this.nextPage,
    this.total = 0,
  });

  final List<RemoteFileEntry> entries;
  final bool hasMore;
  final int? nextPage;
  final int total;
}

class RemoteStreamInfo {
  const RemoteStreamInfo({
    required this.uri,
    required this.fileName,
    this.headers = const {},
    this.isHls = false,
    this.mimeType = '',
    this.size = 0,
  });

  final Uri uri;
  final Map<String, String> headers;
  final String fileName;
  final bool isHls;
  final String mimeType;
  final int size;

  Map<String, dynamic> toJson() => {
    'uri': uri.toString(),
    'headers': headers,
    'fileName': fileName,
    'isHls': isHls,
    'mimeType': mimeType,
    'size': size,
  };

  factory RemoteStreamInfo.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    return RemoteStreamInfo(
      uri: Uri.parse(json['uri'] as String),
      headers: rawHeaders is Map
          ? {
              for (final entry in rawHeaders.entries)
                entry.key.toString(): entry.value.toString(),
            }
          : const {},
      fileName: json['fileName'] as String? ?? '',
      isHls: json['isHls'] == true,
      mimeType: json['mimeType'] as String? ?? '',
      size: json['size'] as int? ?? 0,
    );
  }
}

abstract class RemoteFileSource implements VideoDiscoverySource {
  RemoteSourceConfig get config;

  Future<RemoteFilePage> listDirectory({String path = '/', int page = 1});

  Future<RemoteStreamInfo> resolveStream(RemoteFileEntry entry);
}

String normalizeRemotePath(String raw) {
  var value = raw.trim().replaceAll('\\', '/');
  if (value.isEmpty || value == '.') {
    return '/';
  }
  final segments = <String>[];
  for (final segment in value.split('/')) {
    if (segment.isEmpty || segment == '.') {
      continue;
    }
    if (segment == '..') {
      if (segments.isNotEmpty) {
        segments.removeLast();
      }
      continue;
    }
    segments.add(segment);
  }
  return segments.isEmpty ? '/' : '/${segments.join('/')}';
}

String joinRemotePath(String root, String path) {
  final normalizedRoot = normalizeRemotePath(root);
  final normalizedPath = normalizeRemotePath(path);
  if (normalizedRoot == '/') {
    return normalizedPath;
  }
  if (normalizedPath == '/') {
    return normalizedRoot;
  }
  return normalizeRemotePath('$normalizedRoot$normalizedPath');
}

String remoteParentPath(String path) {
  final normalized = normalizeRemotePath(path);
  if (normalized == '/') {
    return '/';
  }
  final index = normalized.lastIndexOf('/');
  return index <= 0 ? '/' : normalized.substring(0, index);
}

String remoteBaseName(String path) {
  final normalized = normalizeRemotePath(path);
  if (normalized == '/') {
    return '/';
  }
  return normalized.split('/').last;
}

bool isRemoteVideoFile(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.mp4') ||
      lower.endsWith('.mkv') ||
      lower.endsWith('.webm') ||
      lower.endsWith('.mov') ||
      lower.endsWith('.m4v') ||
      lower.endsWith('.avi') ||
      lower.endsWith('.ts') ||
      lower.endsWith('.m3u8') ||
      lower.endsWith('.flv') ||
      lower.endsWith('.wmv');
}

String formatRemoteSize(int bytes) {
  if (bytes <= 0) {
    return '';
  }
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  final digits = value >= 100 || index == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[index]}';
}

VideoCard remoteEntryToCard({
  required String sourceKey,
  required RemoteSourceKind kind,
  required RemoteFileEntry entry,
}) {
  final metadata = [
    if (entry.modifiedAt != null)
      _formatRemoteDate(entry.modifiedAt!.toLocal()),
    if (!entry.isDirectory && entry.size > 0) formatRemoteSize(entry.size),
  ].join(' · ');
  return VideoCard(
    sourceKey: sourceKey,
    videoId: 'remote:${entry.path}',
    title: entry.name,
    coverUrl: entry.thumbnailUrl,
    aspectRatio: CardAspectRatio.wide,
    author: metadata.isEmpty ? (entry.isDirectory ? '文件夹' : null) : metadata,
    statusBadge: entry.isDirectory ? '文件夹' : null,
    isDirectory: entry.isDirectory,
    payload: {
      'remotePath': entry.path,
      'remoteKind': kind.wireValue,
      'remoteSize': entry.size,
      if (entry.modifiedAt != null)
        'remoteModifiedAt': entry.modifiedAt!.millisecondsSinceEpoch,
      if (entry.contentType.isNotEmpty) 'remoteContentType': entry.contentType,
      if (entry.isDirectory) 'directoryPath': entry.path,
    },
  );
}

RemoteFileEntry remoteEntryFromCard(VideoCard card, String sourceKey) {
  final path = normalizeRemotePath(
    card.payload['remotePath'] as String? ?? card.videoId,
  );
  final modified = card.payload['remoteModifiedAt'];
  return RemoteFileEntry(
    name: card.title,
    path: path,
    isDirectory: card.isDirectory,
    size: card.payload['remoteSize'] as int? ?? 0,
    modifiedAt: modified is int
        ? DateTime.fromMillisecondsSinceEpoch(modified)
        : null,
    contentType: card.payload['remoteContentType'] as String? ?? '',
    thumbnailUrl: card.coverUrl,
  );
}

String _formatRemoteDate(DateTime dateTime) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${dateTime.year}-${two(dateTime.month)}-${two(dateTime.day)}';
}
