import 'package:flutter/material.dart';
import 'entities.dart';
import 'error_text.dart';
import 'outline_sync.dart';
import 'outline_sync_dialog.dart';
import 'workbench_store.dart';

/// 大纲联动的公共 UI 入口：手动「同步新设定」（T3）、全量「与大纲同步」（T4）、
/// 章节正文生成后联动（T5）都走这里，避免每个页面各写一套。
class OutlineSyncUi {
  /// 完整流程：抽取 → 确认框 → 一次批量写入 → SnackBar 整批撤销。
  /// 联动失败只提示，绝不改大纲、也不写任何设定。
  static Future<void> proposeAndConfirm(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required String beforeText,
    required String afterText,
    String label = '大纲',
    bool scanAll = false,
    bool manual = false, // 手动按钮不受「自动提示」开关影响
    String? outlineId,
    String sessionId = '',
    VoidCallback? onChanged,
  }) async {
    if (!manual) {
      bool autoOn;
      try {
        autoOn = await OutlineSyncEngine.enabled();
      } catch (_) {
        return;
      }
      if (!autoOn) return;
    }
    final token = OutlineSyncEngine.begin();
    final myEpoch = OutlineSyncEngine.epoch;
    // 全量扫描最多 12 批，串行抽取可能几十秒；用一条常驻 SnackBar 实时显示
    // 「第 N / M 批 · 在干嘛」，不靠反复 hide/show 造成闪烁。
    final progress = ValueNotifier<String>('大纲联动：正在准备…');
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? bar;
    bar = messenger?.showSnackBar(SnackBar(
      content: ValueListenableBuilder<String>(
        valueListenable: progress,
        builder: (_, v, __) =>
            Text(v, style: const TextStyle(fontSize: 11.5)),
      ),
      duration: const Duration(minutes: 30),
    ));
    try {
      final plan = await OutlineSyncEngine.propose(
        store: store,
        work: work,
        beforeText: beforeText,
        afterText: afterText,
        token: token,
        sessionId: sessionId.isEmpty ? null : sessionId,
        sourceLabel: label,
        outlineId: outlineId,
        scanAll: scanAll,
        onStage: (t) => progress.value = '大纲联动：$t',
      );
      if (!context.mounted || !OutlineSyncEngine.isCurrent(myEpoch, token)) return;
      if (!plan.hasItems) {
        // 先关掉常驻进度条，再弹结束提示，避免 finally 里 close() 把新提示一起关掉
        bar?.close();
        bar = null;
        _snack(context,
            '本次没有发现需要同步的新设定${plan.notes.isEmpty ? '' : '（${plan.notes.first}）'}');
        return;
      }
      await applyPlan(context,
          store: store,
          work: work,
          plan: plan,
          sessionId: sessionId,
          onChanged: onChanged);
    } catch (e) {
      if (!context.mounted || !OutlineSyncEngine.isCurrent(myEpoch, token)) return;
      bar?.close();
      bar = null;
      _snack(context, '本次联动未完成，$label已保存（${friendlyError(e).short}）');
    } finally {
      bar?.close();
      progress.dispose();
    }
  }

  /// 全量补漏（T4）：把整篇大纲（含 outlineNodes[].body）切批串行抽取。
  static Future<void> scanAllAndConfirm(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    VoidCallback? onChanged,
  }) =>
      proposeAndConfirm(
        context,
        store: store,
        work: work,
        beforeText: '',
        afterText: outlineSourceText(work),
        label: '大纲全文',
        scanAll: true,
        manual: true,
        onChanged: onChanged,
      );

  /// 确认框 + 一次批量写入（带 batchId）+ 撤销入口。
  static Future<void> applyPlan(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required SyncPlan plan,
    String sessionId = '',
    VoidCallback? onChanged,
  }) async {
    await OutlineSyncDialog.show(
      context,
      plan: plan,
      onApply: (p) async {
        final batch = p.toBatch(work);
        final changes =
            await store.applySyncBatch(work, batch,
                aiSessionId: sessionId.isEmpty ? null : sessionId);
        onChanged?.call();

        if (!context.mounted) return;
        final m = ScaffoldMessenger.maybeOf(context);
        m?.hideCurrentSnackBar();
        m?.showSnackBar(SnackBar(
          content: Text('已同步 ${changes.length} 处设定（${p.selectedCount} 项）'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: '撤销本次',
            onPressed: () async {
              final n = await store.revertBatch(work, batch.batchId);
              onChanged?.call();
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text('已撤销本次联动（$n 条变更）')));
              }
            },
          ),
        ));
      },
    );
  }

  static void _snack(BuildContext context, String text) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }
}
