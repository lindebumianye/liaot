import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'dev_config.dart';
import 'font_settings.dart';

/// 开发者模式编辑面板。
/// 所有改动先落在传入的 cfg（草稿）上，父层用草稿实时渲染侧栏作为预览；
/// 「保存并生效」才写盘并成为正式配置，「取消」直接丢弃草稿。
class DevEditorPage extends StatelessWidget {
  final UiConfig cfg;
  final VoidCallback onChanged;
  final VoidCallback onSave;
  final VoidCallback onCancel;
  final VoidCallback onReset;
  final String? selectedKey;
  final ValueChanged<String> onSelect;

  const DevEditorPage({
    super.key,
    required this.cfg,
    required this.onChanged,
    required this.onSave,
    required this.onCancel,
    required this.onReset,
    required this.selectedKey,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(children: [
      Container(
        height: cfg.headerHeight,
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.tertiaryContainer,
          border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4))),
        ),
        child: Row(children: [
          Icon(Icons.tune, size: cfg.iconSize + 2, color: theme.colorScheme.tertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${cfg.label('nav_dev')} · 编辑中',
                    style: TextStyle(fontSize: cfg.fontSize + 2, fontWeight: FontWeight.w700)),
                Text('左侧栏即为实时预览 · 可拖拽分隔线调占比 · 点击元素选中',
                    style: TextStyle(fontSize: cfg.fontSize - 2, color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ]),
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _Section(icon: Icons.view_sidebar_outlined, title: '界面占比', fontSize: cfg.fontSize, children: [
              _Slider('侧栏占屏幕宽', cfg.sidebarRatio, 0.2, 0.8, (v) {
                cfg.sidebarRatio = v;
                onChanged();
              }, suffix: '${(cfg.sidebarRatio * 100).toStringAsFixed(0)}%'),
              _Slider('侧栏内左栏占比', cfg.navPaneRatio, 0.2, 0.8, (v) {
                cfg.navPaneRatio = v;
                onChanged();
              }, suffix: '${(cfg.navPaneRatio * 100).toStringAsFixed(0)}%'),
              _Slider('收起态宽度', cfg.collapsedWidth, 40, 140, (v) {
                cfg.collapsedWidth = v;
                onChanged();
              }, suffix: '${cfg.collapsedWidth.toStringAsFixed(0)} px'),
            ]),
            _Section(icon: Icons.straighten_outlined, title: '按钮与文字尺寸', fontSize: cfg.fontSize, children: [
              _Slider('按钮行高', cfg.itemHeight, 28, 90, (v) {
                cfg.itemHeight = v;
                onChanged();
              }),
              _Slider('小方块大小', cfg.squareSize, 20, 100, (v) {
                cfg.squareSize = v;
                onChanged();
              }),
              _Slider('标题栏高', cfg.headerHeight, 36, 100, (v) {
                cfg.headerHeight = v;
                onChanged();
              }),
              _Slider('图标大小', cfg.iconSize, 10, 40, (v) {
                cfg.iconSize = v;
                onChanged();
              }),
              _Slider('文字字号', cfg.fontSize, 8, 24, (v) {
                cfg.fontSize = v;
                onChanged();
              }),
              _Slider('圆角', cfg.radius, 0, 30, (v) {
                cfg.radius = v;
                onChanged();
              }),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: () => FontSettingsDialog.show(context),
                icon: const Icon(Icons.text_fields, size: 15),
                label: Text('界面字体与清晰度设置…',
                    style: TextStyle(fontSize: cfg.fontSize)),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('字体 / 全局文字缩放 / 清晰字重属于全局设置，'
                    '打开后立即生效并写盘，不走这里的草稿保存。',
                    style: TextStyle(
                        fontSize: cfg.fontSize - 2,
                        color: theme.colorScheme.onSurfaceVariant)),
              ),
            ]),
            _Section(icon: Icons.open_with_outlined, title: '按钮位置', fontSize: cfg.fontSize, children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: selectedKey,
                decoration: InputDecoration(
                  labelText: '选择要移动的元素（也可直接点侧栏上的元素）',
                  isDense: true,
                  labelStyle: TextStyle(fontSize: cfg.fontSize),
                  border: const OutlineInputBorder(),
                ),
                style: TextStyle(fontSize: cfg.fontSize, color: theme.colorScheme.onSurface),
                items: kDevElements.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) onSelect(v);
                },
              ),
              if (selectedKey != null) ...[
                const SizedBox(height: 6),
                Text('X 偏移 / Y 偏移：${kDevElements[selectedKey] ?? selectedKey}',
                    style: TextStyle(fontSize: cfg.fontSize - 1, color: theme.colorScheme.onSurfaceVariant)),
                _Slider('X', cfg.offsetX(selectedKey!), -120, 120, (v) {
                  cfg.dx[selectedKey!] = v;
                  onChanged();
                }),
                _Slider('Y', cfg.offsetY(selectedKey!), -120, 120, (v) {
                  cfg.dy[selectedKey!] = v;
                  onChanged();
                }),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      cfg.dx.remove(selectedKey);
                      cfg.dy.remove(selectedKey);
                      onChanged();
                    },
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: const Text('归零该元素偏移'),
                  ),
                ),
              ],
            ]),
            _Section(icon: Icons.palette_outlined, title: '主题配色', fontSize: cfg.fontSize, children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in {
                    '紫': 0xFF5842F2,
                    '蓝': 0xFF2962FF,
                    '绿': 0xFF2E7D32,
                    '红': 0xFFC62828,
                    '橙': 0xFFEF6C00,
                    '青': 0xFF00838F,
                    '粉': 0xFFD81B60,
                    '灰': 0xFF546E7A,
                  }.entries)
                    GestureDetector(
                      onTap: () {
                        cfg.themeSeed = entry.value;
                        onChanged();
                      },
                      child: Tooltip(
                        message: entry.key,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(entry.value),
                            shape: BoxShape.circle,
                            border: cfg.themeSeed == entry.value
                                ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2)
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'system', label: Text('跟随系统')),
                  ButtonSegment(value: 'light', label: Text('浅色')),
                  ButtonSegment(value: 'dark', label: Text('深色')),
                ],
                selected: {cfg.themeMode},
                onSelectionChanged: (v) {
                  cfg.themeMode = v.first;
                  onChanged();
                },
                style: ButtonStyle(
                    textStyle: WidgetStateProperty.all(TextStyle(fontSize: cfg.fontSize))),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('允许 AI 直接调整', style: TextStyle(fontSize: cfg.fontSize)),
                subtitle: Text('开启后可在聊天里说「删掉第二个会话」「侧栏调到 60%」',
                    style: TextStyle(fontSize: cfg.fontSize - 1)),
                value: cfg.aiControlEnabled,
                onChanged: (v) {
                  cfg.aiControlEnabled = v;
                  onChanged();
                },
              ),
            ]),
            _Section(icon: Icons.text_fields_outlined, title: '显示文字', fontSize: cfg.fontSize, children: [
              _LabelsEditor(
                cfg: cfg,
                fontSize: cfg.fontSize,
                onChanged: onChanged,
              ),
            ]),
            const SizedBox(height: 8),
          ],
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4))),
        ),
        child: Row(children: [
          OutlinedButton.icon(
            onPressed: onReset,
            icon: const Icon(Icons.restore, size: 16),
            label: const Text('恢复默认'),
          ),
          const Spacer(),
          OutlinedButton(onPressed: onCancel, child: const Text('取消')),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: onSave,
            icon: const Icon(Icons.check, size: 16),
            label: const Text('保存并生效'),
          ),
        ]),
      ),
    ]);
  }
}

class _Section extends StatelessWidget {
  final IconData icon;
  final String title;
  final double fontSize;
  final List<Widget> children;

  const _Section({
    required this.icon,
    required this.title,
    required this.fontSize,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 17, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(title,
                style: TextStyle(
                    fontSize: fontSize + 1,
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary)),
          ]),
          const SizedBox(height: 6),
          ...children,
        ]),
      ),
    );
  }
}

class _Slider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final String? suffix;

  const _Slider(this.label, this.value, this.min, this.max, this.onChanged, {this.suffix});

  @override
  Widget build(BuildContext context) {
    final text = suffix ?? value.toStringAsFixed(0);
    // 占比类滑块跨度小于 1（0.2~0.8），直接 toInt() 会得到 0 档，Slider 会抛 NaN/Infinity 异常
    final span = max - min;
    final divisions = span >= 1 ? span.round() : (span * 100).round();
    final safeValue = value.isFinite ? value.clamp(min, max) : min;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        SizedBox(width: 100, child: Text(label, style: const TextStyle(fontSize: 11))),
        Expanded(
          child: Slider(
            value: safeValue,
            min: min,
            max: max,
            divisions: divisions,
            label: text,
            onChanged: onChanged,
          ),
        ),
        SizedBox(width: 52, child: Text(text, textAlign: TextAlign.right, style: const TextStyle(fontSize: 11))),
      ]),
    );
  }
}

class _LabelsEditor extends StatefulWidget {
  final UiConfig cfg;
  final double fontSize;
  final VoidCallback onChanged;

  const _LabelsEditor({required this.cfg, required this.fontSize, required this.onChanged});

  @override
  State<_LabelsEditor> createState() => _LabelsEditorState();
}

class _LabelsEditorState extends State<_LabelsEditor> {
  late final Map<String, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = {
      for (final k in kDefaultLabels.keys)
        k: TextEditingController(text: widget.cfg.label(k))
    };
  }

  @override
  void didUpdateWidget(covariant _LabelsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 恢复默认 / 取消后由父层换 key 重建，这里同步一次以防同一实例复用
    for (final k in kDefaultLabels.keys) {
      final v = widget.cfg.label(k);
      if (_controllers[k]?.text != v) _controllers[k]?.text = v;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final k in kDefaultLabels.keys)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _controllers[k],
              style: TextStyle(fontSize: widget.fontSize),
              decoration: InputDecoration(
                labelText: k,
                isDense: true,
                labelStyle: const TextStyle(fontSize: 10),
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) {
                widget.cfg.labels[k] = v;
                widget.onChanged();
              },
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }
}
