import 'package:flutter/material.dart';
import '../chinese_text_menu.dart';
import 'error_text.dart';
import 'outline_sync.dart';

/// 大纲联动确认框：分组勾选、证据可看、冲突默认保留现有、低置信默认不勾。
/// 只有点「写入所选」才真正落盘；返回 true 表示本次已写入（供调用方弹撤销入口）。
class OutlineSyncDialog {
  static const _groups = [
    '新增人物',
    '新增世界观',
    '新增事件',
    '新增术语',
    '新增伏笔',
    '更新现有（默认勾选）',
    '冲突 / 待定（默认保留现有）',
    '低置信建议（默认不勾）',
  ];

  static Future<bool> show(
    BuildContext context, {
    required SyncPlan plan,
    required Future<void> Function(SyncPlan plan) onApply,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // 只有点「不写入」才关，点空白不会误关
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final theme = Theme.of(ctx);
        void refresh() => setLocal(() {});
        return AlertDialog(
          title: Row(children: [
            Icon(Icons.account_tree_outlined, size: 18,
                color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            const Expanded(
                child: Text('大纲更新了，同步到设定板块？',
                    style: TextStyle(fontSize: 15))),
          ]),
          content: SizedBox(
            width: 600,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('来源：${plan.sourceLabel} · 共 ${plan.batches.length} 批文本、'
                  '${plan.items.length} 项建议。'
                  '软件已校验证据、去重并保护你手写过的字段；'
                  '勾选后才会写入，写入可整批撤销。',
                  style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant)),
              if (plan.notes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(plan.notes.take(4).join('；'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.onSurfaceVariant)),
                ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final g in _groups)
                        if (plan.group(g).isNotEmpty) _group(theme, g, plan, refresh),
                    ],
                  ),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () {
                  for (final i in plan.items) {
                    i.selected = false;
                  }
                  refresh();
                },
                child: const Text('全部取消')),
            TextButton(
                onPressed: () {
                  for (final i in plan.items) {
                    i.selected = true;
                  }
                  refresh();
                },
                child: const Text('全部勾选')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('不写入')),
            FilledButton(
                onPressed: () async {
                  if (plan.selectedCount == 0) {
                    Navigator.pop(ctx, false);
                    return;
                  }
                  try {
                    await onApply(plan);
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    // 写入失败不静默吞掉：弹中文短提示，确认框保留可重试
                    if (!ctx.mounted) return;
                    await showDialog<void>(
                      context: ctx,
                      builder: (d) => AlertDialog(
                        title: const Text('同步未写入',
                            style: TextStyle(fontSize: 15)),
                        content: Text(friendlyError(e).short,
                            style: const TextStyle(fontSize: 12)),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(d),
                              child: const Text('知道了')),
                        ],
                      ),
                    );
                  }
                },
                child: Text('写入所选（${plan.selectedCount} 项）')),
          ],
        );
      }),
    );
    return ok == true;
  }

  static Widget _group(ThemeData theme, String group, SyncPlan plan,
      void Function() refresh) {
    final list = plan.group(group);
    final isLow = group.startsWith('低置信');
    final isConflict = group.startsWith('冲突');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
        child: Text('$group（${list.length}）',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: isConflict
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary)),
      ),
      for (final it in list)
        Card(
          margin: const EdgeInsets.symmetric(vertical: 2),
          color: isConflict
              ? theme.colorScheme.errorContainer.withValues(alpha: 0.35)
              : null,
          child: Column(children: [
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: it.selected,
              onChanged: (v) {
                it.selected = v ?? false;
                refresh();
              },
              title: Text(it.title,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: isLow ? FontWeight.w400 : FontWeight.w600)),
              subtitle: Text(
                [
                  if (it.confidence == 'low') '置信度低 · ',
                  if (it.detail.isNotEmpty) it.detail,
                ].join(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5),
              ),
            ),
            if (it.evidence.isNotEmpty)
              ExpansionTile(
                title: const Text('查看证据原句', style: TextStyle(fontSize: 10.5)),
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(6)),
                    child: SelectableText(it.evidence,
                        contextMenuBuilder: ChineseTextMenu.builder(),
                        style: const TextStyle(fontSize: 11, height: 1.5)),
                  ),
                ],
              ),
          ]),
        ),
    ]);
  }
}
