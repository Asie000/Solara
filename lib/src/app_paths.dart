import 'package:path/path.dart' as p;

class AppPaths {
  const AppPaths._(this.rootDirectory);

  final String rootDirectory;

  factory AppPaths.fromRoot(String rootDirectory) =>
      AppPaths._(p.normalize(rootDirectory));

  String get thumbnailDirectory => p.join(rootDirectory, 'thumbnails');
  String get demoMediaDirectory => p.join(rootDirectory, 'demo_media');
  String get downloadsDirectory => p.join(rootDirectory, 'downloads');
}
