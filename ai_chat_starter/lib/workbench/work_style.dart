import 'package:flutter/material.dart';
import '../chinese_text_menu.dart';
import 'entities.dart';
import 'longform_models.dart';
import 'workbench_store.dart';

/// 整本作品文风：全书唯一一份，写进 WorkConstraints.style。
///
/// 它同时进入：AI 小窗口每次打开时自动带出的输入框、章节写作包的硬约束、
/// 长文本分块生成的 prompt、核验的上下文。设定一次，不用每页重复填。
class WorkStyleDialog {
  static Future<void> show(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required VoidCallback onChanged,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final c = TextEditingController(
            text: WorkConstraints.from(work.constraints).style);
        return AlertDialog(
          title: Row(children: [
            const Icon(Icons.brush_outlined, size: 18),
            const SizedBox(width: 8),
            const Text('整本作品文风 / 全局偏好', style: TextStyle(fontSize: 15)),
          ]),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('这是全书唯一一份文风设定，设定一次就固定下来：'
                    'AI 小窗口每次打开自动带出，写章节、细化大纲、改设定、核验时都会带上，'
                    '不用每个页面重复填。修改会记进变更历史，可回退。',
                    style: TextStyle(fontSize: 11.5, height: 1.6)),
                const SizedBox(height: 12),
                TextField(
                  contextMenuBuilder: ChineseTextMenu.builder(),
                  controller: c,
                  autofocus: true,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: '文风 / 人称视角 / 忌讳 / 节奏要求',
                    hintText: '例如：冷峻克制、少形容词、偏古典白话；'
                        '第三人称主角视角；战斗场面短句快切；不要现代梗…',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 8),
                const Text('相关设定里还有「章节结构习惯」「忌讳 / 禁止内容」'
                    '「单章字数区间」，在「章节工作台 → 资料与索引 → 约束」里调整。',
                    style: TextStyle(fontSize: 10.5)),
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () {
                  c.dispose();
                  Navigator.pop(ctx);
                },
                child: const Text('取消')),
            FilledButton(
                onPressed: () async {
                  final v = c.text.trim();
                  c.dispose();
                  await store.setWorkStyle(work, v);
                  onChanged();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('保存为整本默认')),
          ],
        );
      },
    );
  }
}
