import 'package:flutter_test/flutter_test.dart';
import 'package:solara/src/media/media_naming.dart';

void main() {
  test('parses common series markers and keeps year metadata', () {
    final parsed = parseVideoFileName('北境纪事.S02E03.1080p.WEB-DL.mkv');
    expect(parsed.kind, 'series');
    expect(parsed.groupTitle, '北境纪事');
    expect(parsed.seasonNumber, 2);
    expect(parsed.episodeNumber, 3);
    expect(parsed.episodeTitle, startsWith('第 03 集'));

    final standalone = parseVideoFileName('Big_Buck_Bunny.2008.1080p.mp4');
    expect(standalone.kind, 'standalone');
    expect(standalone.groupTitle, 'Big Buck Bunny');
    expect(standalone.year, 2008);

    final bunny = parseVideoFileName('Big_Buck_Bunny.mp4');
    expect(bunny.groupTitle, 'Big Buck Bunny');
  });

  test('recognizes Chinese episode markers', () {
    final parsed = parseVideoFileName('山海行 第12集 番外.mp4');
    expect(parsed.kind, 'series');
    expect(parsed.groupTitle, '山海行');
    expect(parsed.episodeNumber, 12);
    expect(parsed.episodeTitle, '第 12 集 · 番外');
  });
}
