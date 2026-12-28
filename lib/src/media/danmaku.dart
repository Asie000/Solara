import 'package:material_ui/material_ui.dart';

class DanmakuEntry {
  const DanmakuEntry({
    required this.timeMs,
    required this.text,
    required this.color,
    this.mode = 1,
  });

  final int timeMs;
  final String text;
  final Color color;
  final int mode;
}

class DanmakuSettings {
  const DanmakuSettings({
    this.enabled = true,
    this.opacity = 0.9,
    this.fontSize = 19,
    this.blockedKeywords = const [],
  });

  final bool enabled;
  final double opacity;
  final double fontSize;
  final List<String> blockedKeywords;

  DanmakuSettings copyWith({
    bool? enabled,
    double? opacity,
    double? fontSize,
    List<String>? blockedKeywords,
  }) {
    return DanmakuSettings(
      enabled: enabled ?? this.enabled,
      opacity: opacity ?? this.opacity,
      fontSize: fontSize ?? this.fontSize,
      blockedKeywords: blockedKeywords ?? this.blockedKeywords,
    );
  }

  bool blocks(String text) {
    if (blockedKeywords.isEmpty) {
      return false;
    }
    final normalized = text.toLowerCase();
    return blockedKeywords.any(
      (keyword) => normalized.contains(keyword.toLowerCase()),
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'opacity': opacity,
    'fontSize': fontSize,
    'blockedKeywords': blockedKeywords,
  };

  factory DanmakuSettings.fromJson(Map<String, dynamic> json) {
    final rawKeywords = json['blockedKeywords'];
    return DanmakuSettings(
      enabled: json['enabled'] != false,
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 0.9).clamp(0.1, 1.0),
      fontSize: ((json['fontSize'] as num?)?.toDouble() ?? 19).clamp(
        12.0,
        34.0,
      ),
      blockedKeywords: rawKeywords is List
          ? [
              for (final item in rawKeywords)
                if (item.toString().trim().isNotEmpty) item.toString().trim(),
            ]
          : const [],
    );
  }
}

class DanmakuPainter extends CustomPainter {
  DanmakuPainter({
    required this.entries,
    required this.positionMs,
    this.durationMs = 6500,
    this.opacity = 0.9,
    this.fontSize = 19,
  });

  final List<DanmakuEntry> entries;
  final int positionMs;
  final int durationMs;
  final double opacity;
  final double fontSize;

  @override
  void paint(Canvas canvas, Size size) {
    final visible = <({DanmakuEntry entry, int index})>[];
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final elapsed = positionMs - entry.timeMs;
      if (elapsed < 0 || elapsed > durationMs) {
        continue;
      }
      visible.add((entry: entry, index: index));
    }
    if (visible.isEmpty) {
      return;
    }
    final lanes = (size.height / 34).floor().clamp(2, 14);
    for (final item in visible) {
      final entry = item.entry;
      final painter = TextPainter(
        text: TextSpan(
          text: entry.text,
          style: TextStyle(
            color: entry.color.withValues(alpha: opacity.clamp(0.1, 1.0)),
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            shadows: const [
              Shadow(color: Colors.black, blurRadius: 3, offset: Offset(1, 1)),
            ],
          ),
        ),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final progress = (positionMs - entry.timeMs) / durationMs;
      final startX = size.width + 8;
      final endX = -painter.width - 8;
      final x = startX + (endX - startX) * progress;
      final lane = item.index % lanes;
      painter.paint(canvas, Offset(x, 14 + lane * 34.0));
    }
  }

  @override
  bool shouldRepaint(covariant DanmakuPainter oldDelegate) =>
      oldDelegate.positionMs != positionMs ||
      oldDelegate.opacity != opacity ||
      oldDelegate.fontSize != fontSize ||
      !identical(oldDelegate.entries, entries);
}
