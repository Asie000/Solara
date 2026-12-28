import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'src/app.dart';
import 'src/bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final environment = await AppEnvironment.bootstrap();

  if (isDesktopPlatform) {
    final window = WindowManager.instance.getCurrent();
    if (window != null) {
      final isDark =
          environment.controller.themeMode == ThemeMode.dark ||
          (environment.controller.themeMode == ThemeMode.system &&
              WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                  Brightness.dark);
      window.title = 'Solara';
      window.setSize(const Size(1360, 860).toNative(), false);
      window.minimumSize = const Size(760, 580).toNative();
      window.backgroundColor = Color(
        isDark ? 0xFF101418 : 0xFFF7F9FC,
      ).toNative();
      window.center();
      window.show();
      window.focus();
    }
  }

  runApp(SolaraApp(environment: environment));
}
