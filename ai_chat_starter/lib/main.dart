import 'package:flutter/material.dart';
import 'dev_config.dart';
import 'shell.dart';

/// 全局界面配置。开发者模式与 AI 命令都通过它让改动立即生效。
final ValueNotifier<UiConfig> uiConfig = ValueNotifier<UiConfig>(UiConfig.defaults());

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  uiConfig.value = await UiConfigStore().load();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UiConfig>(
      valueListenable: uiConfig,
      builder: (context, cfg, _) {
        final seed = Color(cfg.themeSeed);
        return MaterialApp(
          title: cfg.label('app_title'),
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: seed),
            useMaterial3: true,
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
                seedColor: seed, brightness: Brightness.dark),
            useMaterial3: true,
          ),
          themeMode: switch (cfg.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          home: AppShell(config: uiConfig),
        );
      },
    );
  }
}
