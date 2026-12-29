import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../chinese_text_menu.dart';
import '../dev_config.dart';
import 'entities.dart';
import 'library_store.dart';
import 'workbench_store.dart';

/// 资料库页（M3）：全局共享，跨作品；导入 txt/md、预览、标签、搜索、删除。
/// 只做本地文件与检索，不联网、不调用模型；作品通过详情页「引用资料库」按需引用。
class LibraryPage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final UiConfig ui;

  const LibraryPage({
    super.key,
    required this.store,
    required this.work,
    required this.onChanged,
    required this.ui,
  });

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final LibraryStore _lib = LibraryStore();
  final _search = TextEditingController();
  bool _loading = true;
  String _progress = '';
  int _missing = 0;

  double _font(double base) => base * (widget.ui.fontSize / 14.0).clamp(0.78, 1.5);

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    LibraryStore.revision.addListener(_onRevision);
    _init();
  }

  void _onRevision() {
    if (mounted) _init();
  }

  Future<void> _init() async {
    await _lib.init();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _missing = _lib.missingRefs(widget.work.libraryIds).length;
    });
  }

  @override
  void dispose() {
    LibraryStore.revision.removeListener(_onRevision);
    _search.dispose();
    super.dispose();
  }

  void _snack(String t, {int seconds = 3}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(t), duration: Duration(seconds: seconds)));
  }

  Future<void> _import() async {
    try {
      final r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md'],
        allowMultiple: true,
        dialogTitle: '导入资料（UTF-8 的 txt / md，可多选）',
      );
      if (r == null || r.files.isEmpty) return;
      final paths = r.files
          .map((e) => e.path)
          .whereType<String>()
          .toList();
      if (paths.isEmpty) {
        _snack('没拿到文件路径，请重试');
        return;
      }
      setState(() => _progress = '正在准备导入…');
      final res = await _lib.importPaths(paths, onProgress: (t) {
        if (mounted) setState(() => _progress = t);
      });
      if (!mounted) return;
      setState(() => _progress = '');
      var msg = '导入成功 ${res.ok.length} 份';
      if (res.failed.isNotEmpty) {
        msg += '，失败 ${res.failed.length} 份';
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('部分文件未导入', style: TextStyle(fontSize: 15)),
            content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                    child: Text(res.failed.join('\n'),
                        style: const TextStyle(fontSize: 11.5, height: 1.6)))),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
            ],
          ),
        );
      }
      _snack(msg);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        setState(() => _progress = '');
        _snack('导入失败：${e.runtimeType}，请确认文件是 UTF-8 的 txt/md');
      }
    }
  }

  int _refCount(String id) =>
      widget.store.works.where((w) => w.libraryIds.contains(id)).length;

  List<LibraryItem> get _list {
    final q = _search.text.trim().toLowerCase();
    return _lib.items.where((e) {
      if (q.isEmpty) return true;
      return ('${e.title} ${e.filename} ${e.tags.join(' ')}')
          .toLowerCase()
          .contains(q);
    }).toList()
      ..sort((a, b) => b.importedAt.compareTo(a.importedAt));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _list;
    return Column(children: [
      Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: theme.colorScheme.outlineVariant))),
        child: Row(children: [
          Icon(Icons.library_books_outlined,
              size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Text('资料库',
              style: TextStyle(
                  fontSize: _font(15), fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(
              child: Text('全局共享，导入一次多本作品可用；生成时只注入最相关的片段',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant))),
          FilledButton.icon(
            onPressed: _import,
            icon: const Icon(Icons.upload_file_outlined, size: 15),
            label: const Text('导入资料', style: TextStyle(fontSize: 11.5)),
          ),
        ]),
      ),
      if (_missing > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('当前作品引用了 $_missing 份本机缺失的资料，请重新导入后再生成。',
              style: TextStyle(fontSize: 11.5, color: theme.colorScheme.error)),
        ),
      if (_progress.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(children: [
            const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8),
            Text(_progress, style: const TextStyle(fontSize: 11.5)),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          contextMenuBuilder: ChineseTextMenu.builder(),
          controller: _search,
          decoration: const InputDecoration(
              isDense: true,
              hintText: '搜索标题 / 文件名 / 标签',
              prefixIcon: Icon(Icons.search, size: 16),
              border: OutlineInputBorder()),
          style: const TextStyle(fontSize: 12),
        ),
      ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : list.isEmpty
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.folder_open_outlined, size: 36),
                      const SizedBox(height: 8),
                      const Text('资料库还是空的', style: TextStyle(fontSize: 13)),
                      const SizedBox(height: 4),
                      const Text('支持 UTF-8 的 txt / md，单文件不超过 200 万字符',
                          style: TextStyle(fontSize: 11)),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                          onPressed: _import,
                          icon: const Icon(Icons.upload_file_outlined, size: 15),
                          label: const Text('导入资料')),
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

  Widget _card(ThemeData theme, LibraryItem it) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(it.ext == 'md' ? Icons.article_outlined : Icons.description_outlined,
                  size: 16, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(it.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700))),
              Text('被 ${_refCount(it.id)} 本作品引用',
                  style: TextStyle(
                      fontSize: 10.5,
                      color: theme.colorScheme.onSurfaceVariant)),
            ]),
            const SizedBox(height: 6),
            Text('${it.chars} 字 · ${it.chunkCount} 块 · ${humanBytes(it.bytes)}'
                ' · ${it.importedAt.length >= 10 ? it.importedAt.substring(0, 10) : it.importedAt}',
                style: TextStyle(
                    fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
            if (it.tags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                    spacing: 4,
                    children: it.tags
                        .map((t) => Chip(
                            label: Text(t, style: const TextStyle(fontSize: 10)),
                            visualDensity: VisualDensity.compact))
                        .toList()),
              ),
            OverflowBar(spacing: 4, children: [
              TextButton.icon(
                  onPressed: () => _preview(it),
                  icon: const Icon(Icons.visibility_outlined, size: 14),
                  label: const Text('预览', style: TextStyle(fontSize: 11))),
              TextButton.icon(
                  onPressed: () => _rename(it),
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: const Text('改名', style: TextStyle(fontSize: 11))),
              TextButton.icon(
                  onPressed: () => _tags(it),
                  icon: const Icon(Icons.label_outline, size: 14),
                  label: const Text('标签', style: TextStyle(fontSize: 11))),
              TextButton.icon(
                  onPressed: () => _delete(it),
                  icon: Icon(Icons.delete_outline,
                      size: 14, color: theme.colorScheme.error),
                  label: Text('删除',
                      style: TextStyle(fontSize: 11, color: theme.colorScheme.error))),
            ]),
          ]),
        ),
      );

  Future<void> _preview(LibraryItem it) async {
    final chunks = await _lib.chunks(it.id);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('预览《${it.title}》', style: const TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 640,
          height: 460,
          child: chunks.isEmpty
              ? const Text('没有可读内容')
              : ListView.builder(
                  itemCount: chunks.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('第 ${chunks[i].i} 块'
                              '${chunks[i].title.isEmpty ? '' : ' · ${chunks[i].title}'}',
                              style: const TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          SelectableText(
                            chunks[i].text.length > 1200
                                ? '${chunks[i].text.substring(0, 1200)}…（本块预览截断）'
                                : chunks[i].text,
                            contextMenuBuilder: ChineseTextMenu.builder(),
                            style: const TextStyle(fontSize: 12, height: 1.6),
                          ),
                        ]),
                  ),
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<void> _rename(LibraryItem it) async {
    final c = TextEditingController(text: it.title);
    try {
      final v = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('资料改名', style: TextStyle(fontSize: 15)),
          content: TextField(
              contextMenuBuilder: ChineseTextMenu.builder(),
              controller: c,
              decoration: const InputDecoration(labelText: '名称')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('保存')),
          ],
        ),
      );
      if (v == null || v.isEmpty) return;
      await _lib.rename(it.id, v);
      if (mounted) setState(() {});
    } finally {
      c.dispose();
    }
  }

  Future<void> _tags(LibraryItem it) async {
    final c = TextEditingController(text: it.tags.join(', '));
    try {
      final v = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('资料标签', style: TextStyle(fontSize: 15)),
          content: TextField(
              contextMenuBuilder: ChineseTextMenu.builder(),
              controller: c,
              decoration: const InputDecoration(
                  labelText: '标签（用逗号分隔）',
                  helperText: '用于筛选，不影响检索与生成')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('保存')),
          ],
        ),
      );
      if (v == null) return;
      await _lib.setTags(it.id,
          v.split(RegExp(r'[,，]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList());
      if (mounted) setState(() {});
    } finally {
      c.dispose();
    }
  }

  Future<void> _delete(LibraryItem it) async {
    final refs = widget.store.works
        .where((w) => w.libraryIds.contains(it.id))
        .map((w) => w.title)
        .toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这份资料？', style: TextStyle(fontSize: 15)),
        content: Text(refs.isEmpty
            ? '将删除《${it.title}》及其分块缓存，不影响作品。'
            : '《${it.title}》被 ${refs.length} 本作品引用：${refs.join('、')}。\n\n'
                '删除后作品引用保留为「缺失」状态，重新导入同样内容即可恢复。',
            style: const TextStyle(fontSize: 12, height: 1.5)),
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
    await _lib.delete(it.id);
    if (mounted) setState(() {});
    _snack('已删除《${it.title}》');
  }
}
