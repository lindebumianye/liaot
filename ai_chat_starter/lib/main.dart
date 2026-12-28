import 'package:flutter/material.dart';
import 'dev_config.dart';
import 'workbench/workbench_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  uiConfig.value = await UiConfigStore().load();
  runApp(const MyApp());
}

/// 给整套界面套上选中的中文字体族。
/// fontFamilyFallback 全部是 Windows 自带字体，绿色包不需要携带字体文件。
ThemeData _theme(ColorScheme scheme, UiConfig cfg) {
  final preset = fontPresetOf(cfg.fontFamily);
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: preset.family.isEmpty ? null : preset.family,
    fontFamilyFallback: preset.fallbacks.isEmpty ? null : preset.fallbacks,
  );
  if (!cfg.textBold) return base;
  // 中文细体在浅色背景上容易发虚：正文类样式提到 w500，
  // 显式写了 fontWeight 的标题/按钮不受影响。
  TextTheme t = base.textTheme;
  TextStyle? bump(TextStyle? s) => s?.copyWith(fontWeight: FontWeight.w500);
  t = t.copyWith(
    bodySmall: bump(t.bodySmall),
    bodyMedium: bump(t.bodyMedium),
    bodyLarge: bump(t.bodyLarge),
    labelSmall: bump(t.labelSmall),
    labelMedium: bump(t.labelMedium),
    labelLarge: bump(t.labelLarge),
    titleSmall: bump(t.titleSmall),
    titleMedium: bump(t.titleMedium),
  );
  return base.copyWith(textTheme: t);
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
          theme: _theme(ColorScheme.fromSeed(seedColor: seed), cfg),
          darkTheme: _theme(
              ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
              cfg),
          themeMode: switch (cfg.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          // 全局文字缩放：所有直接写 fontSize 的地方也会跟着放大/缩小，
          // 不用逐个文件改字号常量。
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(cfg.fontScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: SelectionArea(child: ModeRoot(config: uiConfig)),
        );
      },
    );
  }
}
