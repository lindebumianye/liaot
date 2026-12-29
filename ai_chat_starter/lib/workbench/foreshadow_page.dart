import 'package:flutter/material.dart';
import '../chinese_text_menu.dart';
import '../dev_config.dart';
import 'entities.dart';
import 'library_store.dart';
import 'longform_models.dart';
import 'workbench_store.dart';

/// 伏笔功能页（M2）：一屏看完伏笔生命周期，筛选/搜索/排序、超期只提示不改状态。
/// 所有写入统一走 persistWorkWithChange（longformSnapshot 含 Foreshadow 全部字段），可逐条回退。
class ForeshadowPage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final UiConfig ui;

  const ForeshadowPage({
    super.key,
    required this.store,
    required this.work,
    required this.onChanged,
    required this.ui,
  });

  @override
  State<ForeshadowPage> createState() => _ForeshadowPageState();
}

class _ForeshadowPageState extends State<ForeshadowPage> {
  final _search = TextEditingController();
  String _status = '全部';
  String _sort = '埋设章';
  static const _statuses = ['全部', '待回收', '已埋', '已回收', '已废弃', '可能超期'];

  WbWork get w => widget.work;

  double _font(double base) => base * (widget.ui.fontSize / 14.0).clamp(0.78, 1.5);

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStore);
    _search.addListener(() => setState(() {}));
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant ForeshadowPage old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store) {
      old.store.removeListener(_onStore);
      widget.store.addListener(_onStore);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _search.dispose();
    super.dispose();
  }

  /// 当前「已写章序」：保守取章节实体数量。
  int get _currentChapter => w.ofKind('chapter').length;

  bool _overdue(Foreshadow f) {
    if (f.status != '已埋' && f.status != '待回收') return false;
    final up = expectUpperBound(f.expectRange);
    return up != null && _currentChapter > up;
  }

  int _plantedOrder(Foreshadow f) {
    final m = RegExp(r'\d+').allMatches(f.plantedChapter).toList();
    return m.isEmpty ? 0 : (int.tryParse(m.last.group(0)!) ?? 0);
  }

  int _expectOrder(Foreshadow f) => expectUpperBound(f.expectRange) ?? 0;

  DateTime _updatedAt(Foreshadow f) =>
      DateTime.tryParse(f.updatedAt) ?? DateTime.fromMillisecondsSinceEpoch(0);

  List<Foreshadow> get _list {
    final q = _search.text.trim().toLowerCase();
    var out = w.foreshadows.where((f) {
      if (_status == '可能超期') {
        if (!_overdue(f)) return false;
      } else if (_status != '全部' && f.status != _status) {
        return false;
      }
      if (q.isEmpty) return true;
      return ('${f.title} ${f.note} ${f.plantedChapter} ${f.expectRange} ${f.resolvedChapter}')
          .toLowerCase()
          .contains(q);
    }).toList();
    switch (_sort) {
      case '预计回收':
        out.sort((a, b) => _expectOrder(a).compareTo(_expectOrder(b)));
        break;
      case '最近更新':
        out.sort((a, b) => _updatedAt(b).compareTo(_updatedAt(a)));
        break;
      default:
        out.sort((a, b) => _plantedOrder(a).compareTo(_plantedOrder(b)));
    }
    return out;
  }

  /// 正确顺序：取快照 → 改内存 → 走统一写入管线（记 ChangeSet 可回退）。
  Future<void> _write(String summary, void Function() mutate) async {
    final before = WorkbenchStore.longformSnapshot(w);
    mutate();
    await widget.store.persistWorkWithChange(w, before, summary);
    widget.onChanged();
    if (mounted) setState(() {});
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(t), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _list;
    final all = w.foreshadows;
    int count(String s) => all.where((e) => e.status == s).length;
    final overdue = all.where(_overdue).length;

    return Column(children: [
      _header(theme),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('待回收 ${count('待回收')} · 已埋 ${count('已埋')} · 已回收 ${count('已回收')} · '
              '已废弃 ${count('已废弃')} · 可能超期 $overdue',
              style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant)),
          FilledButton.icon(
            onPressed: () => _editDialog(null),
            icon: const Icon(Icons.add, size: 15),
            label: const Text('＋新增伏笔', style: TextStyle(fontSize: 11.5)),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          Expanded(
            child: TextField(
              contextMenuBuilder: ChineseTextMenu.builder(),
              controller: _search,
              decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索标题 / 备注 / 章节',
                  prefixIcon: Icon(Icons.search, size: 16),
                  border: OutlineInputBorder()),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          DropdownButton<String>(
            value: _sort,
            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurface),
            items: const ['埋设章', '预计回收', '最近更新']
                .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                .toList(),
            onChanged: (v) => setState(() => _sort = v ?? '埋设章'),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      SizedBox(
        height: 38,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: _statuses
              .map((s) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(s, style: const TextStyle(fontSize: 11)),
                      selected: _status == s,
                      onSelected: (_) => setState(() => _status = s),
                    ),
                  ))
              .toList(),
        ),
      ),
      Expanded(
        child: list.isEmpty
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.bookmark_added_outlined, size: 36),
                  const SizedBox(height: 8),
                  Text(all.isEmpty ? '还没有伏笔' : '没有符合条件的伏笔',
                      style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 4),
                  const Text('在这里管理埋设、预计回收、实际回收，写作包只会带与本章相关的几条',
                      style: TextStyle(fontSize: 11)),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                      onPressed: () => _editDialog(null),
                      icon: const Icon(Icons.add, size: 15),
                      label: const Text('新增伏笔')),
                ]),
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                itemCount: list.length,
                itemBuilder: (_, i) => _card(theme, list[i]),
              ),
      ),
    ]);
  }

  Widget _header(ThemeData theme) => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant))),
        child: Row(children: [
          Icon(Icons.bookmark_added_outlined,
              size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Text('伏笔',
              style: TextStyle(
                  fontSize: _font(15),
                  fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(
              child: Text('伏笔 / 坑 / 线索：只提示超期，不会自动改状态',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant))),
        ]),
      );

  Widget _card(ThemeData theme, Foreshadow f) {
    final od = _overdue(f);
    final color = switch (f.status) {
      '已回收' => Colors.green,
      '已废弃' => theme.colorScheme.onSurfaceVariant,
      '待回收' => Colors.orange,
      _ => theme.colorScheme.primary,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 8, height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(
                child: Text(f.title,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
            Chip(label: Text(f.status, style: const TextStyle(fontSize: 10)),
                visualDensity: VisualDensity.compact),
            if (od) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: '已写到第 $_currentChapter 章，超过预计回收上限仍没回收（只提示，不改状态）',
                child: Chip(
                    label: const Text('可能超期', style: TextStyle(fontSize: 10)),
                    backgroundColor: theme.colorScheme.errorContainer,
                    visualDensity: VisualDensity.compact),
              ),
            ],
          ]),
          const SizedBox(height: 6),
          Text('埋于 ${f.plantedChapter.isEmpty ? '—' : f.plantedChapter}'
              ' → 预计 ${f.expectRange.isEmpty ? '—' : f.expectRange}'
              ' → 实际 ${f.resolvedChapter.isEmpty ? '—' : f.resolvedChapter}',
              style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant)),
          if (f.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_clip(f.note, 140),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11)),
            ),
          Text('关联节点 ${f.nodeIds.length} 个',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 4),
          OverflowBar(spacing: 4, children: [
            if (f.status != '已回收')
              TextButton.icon(
                  onPressed: () => _resolveDialog(f),
                  icon: const Icon(Icons.check_circle_outline, size: 14),
                  label: const Text('标记已回收', style: TextStyle(fontSize: 11))),
            TextButton.icon(
                onPressed: () => _editDialog(f),
                icon: const Icon(Icons.edit_outlined, size: 14),
                label: const Text('编辑', style: TextStyle(fontSize: 11))),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz, size: 15),
              tooltip: '更多',
              onSelected: (v) {
                if (v == 'deprecate') _setStatus(f, '已废弃');
                if (v == 'revive') _setStatus(f, '已埋');
                if (v == 'delete') _delete(f);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'revive', child: Text('重新启用（已埋）')),
                PopupMenuItem(value: 'deprecate', child: Text('标为已废弃')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _setStatus(Foreshadow f, String status) => _write(
      '伏笔「${f.title}」状态改为$status',
      () {
        f.status = status;
        f.updatedAt = DateTime.now().toIso8601String();
      });

  Future<void> _delete(Foreshadow f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条伏笔？', style: TextStyle(fontSize: 15)),
        content: Text('「${f.title}」可在变更历史里撤销。', style: const TextStyle(fontSize: 12)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    await _write('删除伏笔「${f.title}」',
        () => w.foreshadows.removeWhere((e) => e.id == f.id));
  }

  Future<void> _resolveDialog(Foreshadow f) async {
    final c = TextEditingController(text: chapterLabel(_currentChapter));
    try {
      final v = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('标记已回收', style: TextStyle(fontSize: 15)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('伏笔：${f.title}', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                controller: c,
                decoration: const InputDecoration(
                    labelText: '实际回收章（可空，如「第 315 章」或「315」）')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('确定')),
          ],
        ),
      );
      if (v == null || !mounted) return;
      await _write('伏笔「${f.title}」标记为已回收', () {
        f.status = '已回收';
        f.resolvedChapter = v;
        f.updatedAt = DateTime.now().toIso8601String();
      });
      _snack('已标记为已回收');
    } finally {
      c.dispose();
    }
  }

  Future<void> _editDialog(Foreshadow? existing) async {
    final isNew = existing == null;
    final titleC = TextEditingController(text: existing?.title ?? '');
    final plantedC = TextEditingController(text: existing?.plantedChapter ?? '');
    final expectC = TextEditingController(text: existing?.expectRange ?? '');
    final resolvedC = TextEditingController(text: existing?.resolvedChapter ?? '');
    final noteC = TextEditingController(text: existing?.note ?? '');
    var status = existing?.status ?? '已埋';
    final nodes = w.outlineNodes;
    // 关联节点可能已被删除：先校验还在列表里，避免下拉框初值不在选项内
    var nodeId = (existing != null &&
            existing.nodeIds.isNotEmpty &&
            nodes.any((n) => n.id == existing.nodeIds.first))
        ? existing.nodeIds.first
        : '';
    try {
      final data = await showDialog<Map<String, String>>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
          title: Text(isNew ? '新增伏笔' : '编辑伏笔', style: const TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: titleC, decoration: const InputDecoration(labelText: '标题（必填）')),
                TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: plantedC, decoration: const InputDecoration(labelText: '埋设章节（可带「第X章」）')),
                TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: expectC,
                    decoration: const InputDecoration(labelText: '预计回收范围（如「第 300-320 章」）')),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: '状态'),
                  items: const ['已埋', '待回收', '已回收', '已废弃']
                      .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                      .toList(),
                  onChanged: (v) => setLocal(() => status = v ?? '已埋'),
                ),
                TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: resolvedC, decoration: const InputDecoration(labelText: '实际回收章（可空）')),
                TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: noteC,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: '备注（可多行）')),
                if (nodes.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: nodeId,
                    decoration: const InputDecoration(labelText: '关联大纲节点（可选）'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('不关联')),
                      ...nodes.map((n) => DropdownMenuItem(
                          value: n.id, child: Text(_clip(n.title, 30), style: const TextStyle(fontSize: 11)))),
                    ],
                    onChanged: (v) => setLocal(() => nodeId = v ?? ''),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, <String, String>{
                      'title': titleC.text.trim(),
                      'planted': plantedC.text.trim(),
                      'expect': expectC.text.trim(),
                      'resolved': resolvedC.text.trim(),
                      'note': noteC.text.trim(),
                      'status': status,
                      'nodeId': nodeId,
                    }),
                child: const Text('保存')),
          ],
        )),
      );
      if (data == null || !mounted) return;
      final title = data['title'] ?? '';
      if (title.isEmpty) {
        _snack('标题不能为空');
        return;
      }
      await _write(
          isNew ? '新增伏笔「$title」' : '编辑伏笔「$title」', () {
        final f = existing ??
            Foreshadow(id: 'fs_${DateTime.now().microsecondsSinceEpoch}');
        f.title = title;
        f.plantedChapter = data['planted'] ?? '';
        f.expectRange = data['expect'] ?? '';
        f.resolvedChapter = data['resolved'] ?? '';
        f.status = data['status'] ?? '已埋';
        f.note = data['note'] ?? '';
        f.updatedAt = DateTime.now().toIso8601String();
        final nid = data['nodeId'] ?? '';
        f.nodeIds
          ..clear()
          ..addAll(nid.isEmpty ? <String>[] : <String>[nid]);
        if (isNew) w.foreshadows.add(f);
      });
      _snack(isNew ? '已新增伏笔' : '已保存伏笔');
    } finally {
      titleC.dispose();
      plantedC.dispose();
      expectC.dispose();
      resolvedC.dispose();
      noteC.dispose();
    }
  }

  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
}
