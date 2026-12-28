import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'chinese_text_menu.dart';
import 'dev_config.dart';
import 'workbench/workbench_shell.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  uiConfig.value = await UiConfigStore().load();
  runApp(const MyApp());
}

/// 给整套界面套上选中的中文字体族，并统一控件质感（圆角 / 边框 / 密度 / 浮层）。
/// fontFamilyFallback 全部是 Windows 自带字体，绿色包不需要携带字体文件。
ThemeData _theme(ColorScheme scheme, UiConfig cfg) {
  final preset = fontPresetOf(cfg.fontFamily);
  final radius = BorderRadius.circular(cfg.radius.clamp(6.0, 14.0).toDouble());
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: preset.family.isEmpty ? null : preset.family,
    fontFamilyFallback: preset.fallbacks.isEmpty ? null : preset.fallbacks,
  );
  final hair = BorderSide(
      color: scheme.outlineVariant.withValues(alpha: 0.45), width: 1);
  ButtonStyle pill({bool filled = false}) => FilledButton.styleFrom(
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        elevation: filled ? 1 : 0,
      );
  ThemeData out = base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    dividerTheme: DividerThemeData(
        space: 1, thickness: 1, color: scheme.outlineVariant.withValues(alpha: 0.4)),
    // 卡片统一成「白底 + 细描边 + 无投影」的纸面质感，浅色深色都不脏。
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: hair),
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: TextStyle(
          fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
      contentTextStyle:
          TextStyle(fontSize: 12, height: 1.55, color: scheme.onSurfaceVariant),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(borderRadius: radius, borderSide: hair),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: hair),
      focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      disabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.25))),
      errorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.error.withValues(alpha: 0.7))),
      focusedErrorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.error, width: 1.6)),
    ),
    filledButtonTheme: FilledButtonThemeData(style: pill(filled: true)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: pill().copyWith(
        side: WidgetStatePropertyAll(hair),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLowest),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(34, 34),
        padding: const EdgeInsets.all(6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    // 只调整圆角与描边，保留默认标签配色（否则未选中的筛选标签会看不清）
    chipTheme: base.chipTheme.copyWith(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 4,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle:
          TextStyle(color: scheme.onInverseSurface, fontSize: 12, height: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actionTextColor: scheme.inversePrimary,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
          color: scheme.inverseSurface, borderRadius: BorderRadius.circular(8)),
      textStyle: TextStyle(
          color: scheme.onInverseSurface,
          fontSize: 11.5,
          height: 1.35,
          fontWeight: FontWeight.w500),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(7),
      radius: const Radius.circular(4),
      thumbColor: WidgetStatePropertyAll(
          scheme.onSurfaceVariant.withValues(alpha: 0.35)),
    ),
    listTileTheme: const ListTileThemeData(
      visualDensity: VisualDensity.compact,
      contentPadding: EdgeInsets.symmetric(horizontal: 12),
    ),
  );
  if (!cfg.textBold) return out;
  // 中文细体在浅色背景上容易发虚：正文类样式提到 w500，
  // 显式写了 fontWeight 的标题/按钮不受影响。
  TextTheme t = out.textTheme;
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
  return out.copyWith(textTheme: t);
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
          // 中文环境：即使某些控件自带默认菜单（SelectionArea / 文本选择
          // 工具条 / 日期与对话框默认按钮），也不会再露出 Select all 这类英文。
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          // 全局文字缩放：所有直接写 fontSize 的地方也会跟着放大/缩小，
          // 不用逐个文件改字号常量。
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(cfg.fontScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          // 根选择区域：空白处右键也走中文菜单（全选 / 复制等）
          home: SelectionArea(
            contextMenuBuilder: ChineseTextMenu.regionBuild,
            child: ModeRoot(config: uiConfig),
          ),
        );
      },
    );
  }
}
