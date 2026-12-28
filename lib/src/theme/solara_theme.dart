import 'dart:io';

import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:material_ui/material_ui.dart';

class SolaraTheme {
  static const defaultColorKey = 'blue';

  static const colorOptions = <({String key, String label, Color color})>[
    (key: 'blue', label: '蓝色', color: Colors.blue),
    (key: 'cyan', label: '青色', color: Colors.cyan),
    (key: 'green', label: '绿色', color: Colors.green),
    (key: 'yellow', label: '黄色', color: Colors.yellow),
    (key: 'orange', label: '橙色', color: Colors.orange),
    (key: 'red', label: '红色', color: Colors.red),
    (key: 'pink', label: '粉色', color: Colors.pink),
    (key: 'purple', label: '紫色', color: Colors.purple),
  ];

  static Color seedColorFor(String? key) {
    return switch (key) {
      'red' => Colors.red,
      'pink' => Colors.pink,
      'purple' => Colors.purple,
      'green' => Colors.green,
      'orange' => Colors.orange,
      'yellow' => Colors.yellow,
      'cyan' => Colors.cyan,
      _ => Colors.blue,
    };
  }

  static String colorLabelFor(String? key) {
    for (final option in colorOptions) {
      if (option.key == key) {
        return option.label;
      }
    }
    return '蓝色';
  }

  static ThemeData light({Color seedColor = Colors.blue}) =>
      _build(Brightness.light, seedColor);

  static ThemeData dark({Color seedColor = Colors.blue}) =>
      _build(Brightness.dark, seedColor);

  static ThemeData _build(Brightness brightness, Color seedColor) {
    final desktop = Platform.isWindows || Platform.isLinux;
    final scheme = SeedColorScheme.fromSeeds(
      primaryKey: seedColor,
      brightness: brightness,
      tones: FlexTones.vividBackground(brightness),
    );
    final pill = StadiumBorder(
      side: BorderSide(color: scheme.outlineVariant, width: 0.6),
    );
    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 0.6,
        space: 1,
      ),
      fontFamily: desktop ? 'Noto Sans CJK' : null,
      fontFamilyFallback: desktop
          ? const [
              'Segoe UI',
              'Noto Sans SC',
              'Noto Sans TC',
              'Noto Sans',
              'Microsoft YaHei',
              'PingFang SC',
              'Arial',
              'sans-serif',
            ]
          : null,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(76, 36),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(76, 36),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
          shape: pill,
          side: BorderSide(color: scheme.outlineVariant, width: 0.6),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(64, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outlineVariant, width: 0.6),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        elevation: 3,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}
