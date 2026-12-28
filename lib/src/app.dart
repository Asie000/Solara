import 'package:material_ui/material_ui.dart';

import 'bootstrap.dart';
import 'theme/solara_theme.dart';
import 'ui/app_shell.dart';

class SolaraApp extends StatelessWidget {
  const SolaraApp({super.key, required this.environment});

  final AppEnvironment environment;

  @override
  Widget build(BuildContext context) {
    final controller = environment.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final seed = controller.themeSeedColor;
        return MaterialApp(
          title: 'Solara',
          debugShowCheckedModeBanner: false,
          theme: SolaraTheme.light(seedColor: seed),
          darkTheme: SolaraTheme.dark(seedColor: seed),
          themeMode: controller.themeMode,
          themeAnimationDuration: const Duration(milliseconds: 220),
          themeAnimationCurve: Curves.easeOut,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: AppShell(
            controller: controller,
            discoveryController: environment.discoveryController,
            proxy: environment.proxy,
            plugins: environment.plugins,
            downloads: environment.downloads,
            sync: environment.sync,
            ytDlp: environment.ytDlp,
          ),
        );
      },
    );
  }
}
