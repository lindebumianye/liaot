import 'dart:async';
import 'package:flutter/material.dart';
import 'dev_config.dart';

/// 字体与清晰度设置：全局立即生效并写盘，两个模式共用。
/// 只切换 Windows 已安装的字体，不往绿色包里塞字体文件。
class FontSettingsDialog {
  static const _sample =
      '王尘猛然惊醒，入目是一片布满裂纹的青石地面。中文清晰测试：壹贰叁肆，' 
      '「引号」、——破折号、……省略号。English 1234567890 il1 O0 易混字符。';

  static Future<void> show(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final theme = Theme.of(ctx);
        final cfg = uiConfig.value;
        final preset = fontPresetOf(cfg.fontFamily);

        // 串行写盘：前一个写完才写后一个，避免拖动滑块的并发写出现旧值后写覆盖新值。
        Future<void> pendingSave = Future.value();
        Future<void> persist(UiConfig c) =>
            pendingSave = pendingSave.then((_) => UiConfigStore().save(c));

        /// 改配置并实时预览；persist:false 时只更新内存（uiConfig），不写盘。
        void apply(void Function(UiConfig c) f, {bool persistNow = true}) {
          final c = uiConfig.value.copy();
          f(c);
          uiConfig.value = c; // 立即重建整个界面（含两种模式）
          if (persistNow) unawaited(persist(c));
          if (ctx.mounted) setLocal(() {});
        }

        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.text_fields, size: 18),
            const SizedBox(width: 8),
            const Text('字体与显示清晰度', style: TextStyle(fontSize: 15)),
          ]),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('改动立即生效，两种模式与所有页面一起应用，重启后保留。',
                        style: TextStyle(fontSize: 11.5)),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      // 字体切换后强制重建，避免下拉框复用 state 显示旧值
                      key: ValueKey('font_${cfg.fontFamily}'),
                      initialValue: cfg.fontFamily,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: '界面字体',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: kFontPresets
                          .map((e) => DropdownMenuItem<String>(
                              value: e.key,
                              child: Text(e.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12))))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) apply((c) => c.fontFamily = v);
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(preset.note,
                        style: TextStyle(
                            fontSize: 10.5,
                            color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 14),
                    Row(children: [
                      const Text('文字缩放', style: TextStyle(fontSize: 12)),
                      const Spacer(),
                      Text('${(cfg.fontScale * 100).toStringAsFixed(0)}%',
                          style: const TextStyle(fontSize: 12)),
                    ]),
                    Slider(
                      value: cfg.fontScale.clamp(0.85, 1.5),
                      min: 0.85,
                      max: 1.5,
                      divisions: 26,
                      label: '${(cfg.fontScale * 100).toStringAsFixed(0)}%',
                      // 拖动中只更新内存做实时预览，不触发异步写盘；
                      // 松手才写一次最终值，既消除卡顿也消除竞态。
                      onChanged: (v) =>
                          apply((c) => c.fontScale = v, persistNow: false),
                      onChangeEnd: (v) {
                        final c = uiConfig.value.copy();
                        c.fontScale = v;
                        uiConfig.value = c;
                        unawaited(persist(c));
                        if (ctx.mounted) setLocal(() {});
                      },
                    ),
                    const Text('作用于界面上所有文字，包括固定字号的小标签与输入框。',
                        style: TextStyle(fontSize: 10.5)),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('清晰字重（正文略微加粗）',
                          style: TextStyle(fontSize: 12)),
                      subtitle: const Text('中文细体在浅色背景上最容易发虚',
                          style: TextStyle(fontSize: 10.5)),
                      value: cfg.textBold,
                      onChanged: (v) => apply((c) => c.textBold = v),
                    ),
                    const Divider(),
                    const Text('效果预览', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(_sample,
                          style: TextStyle(
                              fontSize: 12.5,
                              height: 1.6,
                              color: theme.colorScheme.onSurface)),
                    ),
                    const SizedBox(height: 6),
                    Text('小字号示例（原本最容易看不清的 10.5px 标签）：章节目录 · '
                        '已写 1250 / 3500 字 · 未达标 · 思考 300 字 · 12.3 tok/s',
                        style: TextStyle(
                            fontSize: 10.5,
                            color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    Text('如果选了系统里没有的字体，会自动按顺序尝试：'
                        '${preset.fallbacks.isEmpty ? '（无回退，使用 Flutter 默认）' : preset.fallbacks.join(' → ')}',
                        style: TextStyle(
                            fontSize: 10,
                            color: theme.colorScheme.onSurfaceVariant)),
                  ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => apply((c) {
                      c.fontFamily = 'system';
                      c.fontScale = 1.0;
                      c.textBold = false;
                    }),
                child: const Text('回到系统默认')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('完成')),
          ],
        );
      }),
    );
  }
}
