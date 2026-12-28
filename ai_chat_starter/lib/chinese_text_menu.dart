import 'package:flutter/material.dart';

/// 全中文文本选择菜单。
///
/// Flutter 在 Windows 上给 TextField / SelectableText 的默认右键菜单是
/// Cut / Copy / Paste / Select all，还可能附加 Look up / Search web / Share 等
/// 引擎条目。这里按 ContextMenuButtonType 映射成中文，并过滤掉所有非标准
/// 条目；[extra] 用于挂「AI 改写选中段落」这类自定义动作。
class ChineseTextMenu {
  // 只映射所有版本都存在的核心四项；Look up / Search web / Share 等
  // 引擎附加条目一律过滤，避免出现英文菜单项。
  static const Map<ContextMenuButtonType, String> _labels = {
    ContextMenuButtonType.cut: '剪切',
    ContextMenuButtonType.copy: '复制',
    ContextMenuButtonType.paste: '粘贴',
    ContextMenuButtonType.selectAll: '全选',
  };

  /// 生成可直接赋给 contextMenuBuilder 的闭包。
  static Widget Function(BuildContext, EditableTextState) builder({
    List<ContextMenuButtonItem>? extra,
  }) =>
      (BuildContext context, EditableTextState state) =>
          build(context, state, extra: extra);

  static Widget build(
    BuildContext context,
    EditableTextState state, {
    List<ContextMenuButtonItem>? extra,
  }) {
    final items = <ContextMenuButtonItem>[];
    for (final item in state.contextMenuButtonItems) {
      final label = _labels[item.type];
      if (label == null) {
        // 引擎附加的 custom 条目（无中文映射）一律不显示
        continue;
      }
      items.add(ContextMenuButtonItem(
        type: item.type,
        label: label,
        onPressed: item.onPressed,
      ));
    }
    if (extra != null) {
      for (final e in extra) {
        items.add(ContextMenuButtonItem(
          type: ContextMenuButtonType.custom,
          label: e.label ?? '自定义操作',
          onPressed: e.onPressed,
        ));
      }
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }

  /// 自定义中文动作条目（供章节正文右键菜单使用）。
  static ContextMenuButtonItem action(String label, VoidCallback onPressed) =>
      ContextMenuButtonItem(
        type: ContextMenuButtonType.custom,
        label: label,
        onPressed: onPressed,
      );

  /// 根部 SelectionArea 的右键菜单（点空白处 / 选中文字后右键）。
  /// Flutter 默认走 MaterialLocalizations，未注册中文代理时会显示
  /// 「Select all / Copy」等英文；这里统一映射成中文，并过滤非核心条目。
  static Widget regionBuild(BuildContext context, SelectableRegionState state) {
    const labels = {
      ContextMenuButtonType.cut: '剪切',
      ContextMenuButtonType.copy: '复制',
      ContextMenuButtonType.paste: '粘贴',
      ContextMenuButtonType.selectAll: '全选',
    };
    final items = <ContextMenuButtonItem>[];
    for (final item in state.contextMenuButtonItems) {
      final label = labels[item.type];
      if (label == null) continue;
      items.add(ContextMenuButtonItem(
        type: item.type,
        label: label,
        onPressed: item.onPressed,
      ));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }
}
