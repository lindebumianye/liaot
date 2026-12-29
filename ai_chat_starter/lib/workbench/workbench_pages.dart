import '../chinese_text_menu.dart';
import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'entities.dart';
import 'longform_models.dart';
import 'workbench_store.dart';
import '../dev_config.dart';
import '../provider_store.dart';
import 'ai_patch.dart';
import 'ai_panel.dart';
import 'extras.dart';
import 'basics.dart';
import 'chapter_workspace.dart';
import 'outline_sync_ui.dart';
import 'library_store.dart';
import 'character_graph.dart';
import 'relation_graph.dart';
import 'foreshadow_page.dart';
import 'library_page.dart';
import 'work_style.dart';

/// 守卫登记器：scope + guard 实例；unregister 时按实例身份移除。
typedef GuardRegistrar = void Function(String, Future<bool> Function()?, {bool? unregister});

/// 工作台字号跟随开发者模式的 UiConfig.fontSize，限制在合理区间避免布局炸掉。
double wbFont(UiConfig ui, double base) =>
    base * (ui.fontSize / 14.0).clamp(0.78, 1.5);

/// 工作台页面分发：左侧栏六页共用同一套「自由字段 + AI 按钮 + 变更记录」机制。
class WbPageRouter extends StatelessWidget {
  final WorkbenchStore store;
  final WbWork work;
  final String scope;
  final VoidCallback onChanged;
  final ValueNotifier<int>? saveSignal;
  final VoidCallback? onNeedProvider;
  final String highlight;
  /// 按页面作用域登记离开守卫；注销时带 guard 身份，避免旧页 dispose 清掉新页守卫。
  final GuardRegistrar? registerGuard;
  final UiConfig ui;
  const WbPageRouter({
    super.key,
    required this.store,
    required this.work,
    required this.scope,
    required this.onChanged,
    this.saveSignal,
    this.onNeedProvider,
    this.highlight = '',
    this.registerGuard,
    required this.ui,
  });

  @override
  Widget build(BuildContext context) {
    switch (scope) {
      case 'detail':
        return WbDetailPage(
            store: store,
            work: work,
            onChanged: onChanged,
            onNeedProvider: onNeedProvider,
            ui: ui,
            saveSignal: saveSignal);
      case 'chapter':
        return ChapterWorkspacePage(
            store: store,
            work: work,
            onChanged: onChanged,
            ui: ui,
            registerGuard: registerGuard,
            saveSignal: saveSignal);
      case 'outline':
        return WbOutlinePage(
            key: ValueKey('outline_${work.currentOutlineId}'),
            store: store,
            work: work,
            onChanged: onChanged,
            saveSignal: saveSignal,
            onNeedProvider: onNeedProvider,
            registerGuard: registerGuard,
            ui: ui);
      case 'foreshadow':
        return ForeshadowPage(
            store: store,
            work: work,
            onChanged: onChanged,
            ui: ui);
      case 'library':
        return LibraryPage(
            store: store,
            work: work,
            onChanged: onChanged,
            ui: ui);
      default:
        return WbEntityListPage(
            store: store,
            work: work,
            kind: scope,
            onChanged: onChanged,
            initialQuery: highlight,
            onNeedProvider: onNeedProvider,
            ui: ui);
    }
  }
}

/// 页面通用头部：标题 + 说明 + AI 按钮。
class WbPageHeader extends StatelessWidget {
  final WbWork work;
  final String scope;
  final WorkbenchStore store;
  final VoidCallback onChanged;
  final String hint;
  final VoidCallback? onNeedProvider;
  final UiConfig ui;
  /// 非实体页面（伏笔 / 资料库等）可传中文标题，避免显示英文 scope。
  final String? title;
  const WbPageHeader({
    super.key,
    required this.work,
    required this.scope,
    required this.store,
    required this.onChanged,
    required this.hint,
    this.onNeedProvider,
    required this.ui,
    this.title,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 12, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.35))),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${title ?? (kWbKindNames[scope] ?? scope)} · ${work.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: wbFont(ui, 17), fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(hint,
                style: TextStyle(fontSize: wbFont(ui, 11.5), color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 3),
            // 整本文风常驻显示：一眼能看到当前全书固定的文风，点开即可改
            Builder(builder: (ctx) {
              final style = WorkConstraints.from(work.constraints).style;
              return InkWell(
                borderRadius: BorderRadius.circular(5),
                onTap: () => WorkStyleDialog.show(ctx,
                    store: store, work: work, onChanged: onChanged),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.brush_outlined, size: 12,
                      color: theme.colorScheme.primary),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Text(
                      style.isEmpty ? '整本文风：未设置（点这里固定全书文风）' : '整本文风：$style',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: wbFont(ui, 10.5),
                          color: style.isEmpty
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary),
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(Icons.edit_outlined, size: 11,
                      color: theme.colorScheme.onSurfaceVariant),
                ]),
              );
            }),
          ]),
        ),
        FilledButton.icon(
          onPressed: () async {
            // 无接入点时给一键引导，不再只丢一句错误文字
            final list = await ProviderStore().load();
            if (!context.mounted) return;
            if (list.isEmpty && onNeedProvider != null) {
              await showNoProviderDialog(context, onOpenProviders: onNeedProvider!);
              return;
            }
            await AiPanel.show(context,
                store: store,
                work: work,
                scope: scope,
                onChanged: onChanged);
          },
          icon: const Icon(Icons.auto_awesome, size: 15),
          label: const Text('AI', style: TextStyle(fontSize: 12)),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- 详情

class WbDetailPage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final VoidCallback? onNeedProvider;
  final UiConfig ui;
  final ValueNotifier<int>? saveSignal;
  const WbDetailPage(
      {super.key,
      required this.store,
      required this.work,
      required this.onChanged,
      this.onNeedProvider,
      required this.ui,
      this.saveSignal});

  @override
  State<WbDetailPage> createState() => _WbDetailPageState();
}

class _WbDetailPageState extends State<WbDetailPage> {
  bool _editing = false;
  bool _externalChange = false; // AI 面板/其它页面在编辑期间改过数据
  late TextEditingController _title;
  late TextEditingController _author;
  late TextEditingController _intro;
  late TextEditingController _target;
  late TextEditingController _outlineTarget;
  late TextEditingController _cover;

  /// 进入编辑时各字段的值，用来判断「哪些字段真的是使用者改的」。
  Map<String, String> _baseline() => {
        'title': _title.text,
        'author': _author.text,
        'intro': _intro.text,
        'targetWords': _target.text,
        'outlineTargetWords': _outlineTarget.text,
        'coverPath': _cover.text,
      };
  late Map<String, String> _editBaseline;
  final LibraryStore _lib = LibraryStore();
  bool _libReady = false;

  @override
  void initState() {
    super.initState();
    _sync();
    _lib.init().then((_) {
      if (mounted) setState(() => _libReady = true);
    });
    LibraryStore.revision.addListener(_onLibraryChanged);
    _editBaseline = _baseline();
    widget.store.addListener(_onStoreChanged);
    widget.saveSignal?.addListener(_onSaveSignal);
  }

  void _disposeControllers() {
    _title.dispose();
    _author.dispose();
    _intro.dispose();
    _target.dispose();
    _outlineTarget.dispose();
    _cover.dispose();
  }

  void _sync() {
    final w = widget.work;
    _title = TextEditingController(text: w.title);
    _author = TextEditingController(text: w.author);
    _intro = TextEditingController(text: w.intro);
    _target = TextEditingController(text: w.targetWords);
    _outlineTarget = TextEditingController(text: w.outlineTargetWords);
    _cover = TextEditingController(text: w.coverPath);
  }

  /// 资料库页导入 / 删除 / 改名后，已打开的详情页也要看到最新资料名与缺失状态。
  void _onLibraryChanged() {
    _lib.init().then((_) {
      if (mounted) setState(() {});
    });
  }

  /// Ctrl+S：仅在编辑态保存详情；非编辑态本来就没有待保存内容。
  void _onSaveSignal() {
    if (mounted && _editing) _save();
  }

  /// 唯一的 didUpdateWidget：同时处理 store 切换、作品切换与 saveSignal 监听。
  @override
  void didUpdateWidget(covariant WbDetailPage old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store) {
      old.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
    if (old.saveSignal != widget.saveSignal) {
      old.saveSignal?.removeListener(_onSaveSignal);
      widget.saveSignal?.addListener(_onSaveSignal);
    }
    // 切换作品：页面 key 已带 workId，通常走全新实例；这里兜底同步
    if (old.work.id != widget.work.id && !_editing) {
      _disposeControllers();
      _sync();
      _editBaseline = _baseline();
    }
  }

  void _setControllers(Map<String, String> v) {
    _title.text = v['title'] ?? '';
    _author.text = v['author'] ?? '';
    _intro.text = v['intro'] ?? '';
    _target.text = v['targetWords'] ?? '';
    _outlineTarget.text = v['outlineTargetWords'] ?? '';
    _cover.text = v['coverPath'] ?? '';
  }

  /// 外部（AI 面板、回退、核验修复）改了作品信息：
  /// 非编辑态直接同步输入框；编辑态标记冲突，绝不静默覆盖使用者的输入。
  void _onStoreChanged() {
    if (!mounted) return;
    final w = widget.work;
    final latest = <String, String>{
      'title': w.title,
      'author': w.author,
      'intro': w.intro,
      'targetWords': w.targetWords,
      'outlineTargetWords': w.outlineTargetWords,
      'coverPath': w.coverPath,
    };
    final current = _baseline();
    final same = latest.keys.every((k) => latest[k] == current[k]);
    if (same) return;
    if (_editing) {
      if (!_externalChange) setState(() => _externalChange = true);
    } else {
      setState(() {
        _setControllers(latest);
        _editBaseline = _baseline();
        _externalChange = false;
      });
    }
  }

  void _beginEdit() {
    final w = widget.work;
    _setControllers({
      'title': w.title,
      'author': w.author,
      'intro': w.intro,
      'targetWords': w.targetWords,
      'outlineTargetWords': w.outlineTargetWords,
      'coverPath': w.coverPath,
    });
    _editBaseline = _baseline();
    _externalChange = false;
    setState(() => _editing = true);
  }

  Future<void> _save() async {
    final now = _baseline();
    final b = _editBaseline;
    // 只提交使用者真正改动过的字段：AI 刚改过的其它字段保持最新值，不会被旧内容覆盖
    String? changed(String key, String value) =>
        now[key] == b[key] ? null : value;

    String? cover;
    var coverFailed = false;
    final p = _cover.text.trim();
    // 关键：与「进入编辑时的基线」比较，而不是 widget.work.coverPath。
    // 否则 AI 在编辑期间改了封面，这里会拿旧路径去复制并覆盖 AI 的新封面。
    final coverChanged = changed('coverPath', p) != null;
    if (coverChanged) {
      if (p.isEmpty) {
        cover = ''; // 明确移除封面
      } else if (!p.contains('/') &&
          !p.contains('\\') &&
          !p.contains(Platform.pathSeparator) &&
          !p.startsWith('http')) {
        // 已是作品目录内的封面文件名（例如 AI 改的路径），直接采用，不再复制
        cover = p;
      } else {
        final copied = await widget.store.copyCover(widget.work.id, p);
        if (copied == null) {
          // 复制失败：绝不把绝对路径写进 coverPath（否则之后显示破图）
          coverFailed = true;
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('封面图片读取失败，已保留原封面')));
          }
        } else {
          cover = copied;
        }
      }
    }
    final hasChange = ['title', 'author', 'intro', 'targetWords',
          'outlineTargetWords', 'coverPath']
        .any((k) => (coverFailed && k == 'coverPath') ? false : now[k] != b[k]);
    if (!hasChange) {
      if (mounted) {
        setState(() {
          _editing = false;
          _externalChange = false;
        });
        _editBaseline = _baseline();
      }
      return;
    }
    await widget.store.updateWorkMeta(
      widget.work,
      title: changed('title', _title.text),
      author: changed('author', _author.text),
      intro: changed('intro', _intro.text),
      targetWords: changed('targetWords', _target.text),
      outlineTargetWords: changed('outlineTargetWords', _outlineTarget.text),
      coverPath: coverFailed ? null : cover,
      summary: '修改作品详情',
    );
    if (!mounted) return;
    setState(() {
      _editing = false;
      _externalChange = false;
    });
    _editBaseline = _baseline();
    widget.onChanged();
  }

  /// 放弃本地未保存输入，采用外部（AI）最新值。
  void _adoptExternal() {
    final w = widget.work;
    setState(() {
      _setControllers({
        'title': w.title,
        'author': w.author,
        'intro': w.intro,
        'targetWords': w.targetWords,
        'outlineTargetWords': w.outlineTargetWords,
        'coverPath': w.coverPath,
      });
      _editBaseline = _baseline();
      _externalChange = false;
    });
  }

  @override
  void dispose() {
    widget.saveSignal?.removeListener(_onSaveSignal);
    widget.store.removeListener(_onStoreChanged);
    LibraryStore.revision.removeListener(_onLibraryChanged);
    _disposeControllers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final w = widget.work;
    final cover = widget.store.coverAbsolutePath(w);
    return Column(children: [
      WbPageHeader(
        work: w,
        scope: 'detail',
        store: widget.store,
        onChanged: widget.onChanged,
        hint: '展示简介、封面、字数与章节等信息；可任意修改，也可让 AI 代改',
        onNeedProvider: widget.onNeedProvider,
        ui: widget.ui,
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GestureDetector(
                onTap: _pickCoverFromDetail,
                child: Tooltip(
                  message: '点击更换封面图片',
                  child: Container(
                    width: 120,
                    height: 160,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: cover != null
                        ? Image.file(File(cover),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Center(
                                child: Icon(Icons.broken_image_outlined, size: 28)))
                        : const Center(child: Icon(Icons.menu_book, size: 34)),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  _editing ? _editForm() : _infoView(theme),
                  const SizedBox(height: 14),
                  _wordProgress(theme),
                ]),
              ),
            ]),
            if (_externalChange)
              Container(
                margin: const EdgeInsets.only(top: 14),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  Expanded(
                    child: Text('AI 已修改这本作品的信息。保存时只会提交你改过的字段；也可放弃本地输入采用 AI 版本。',
                        style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onErrorContainer)),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _adoptExternal,
                    child: const Text('采用 AI 版本', style: TextStyle(fontSize: 11.5)),
                  ),
                ]),
              ),
            const SizedBox(height: 18),
            Row(children: [
              OutlinedButton.icon(
                onPressed: () => _editing
                    ? setState(() {
                        _editing = false;
                        _externalChange = false;
                        _setControllers(_editBaseline);
                      })
                    : _beginEdit(),
                icon: Icon(_editing ? Icons.close : Icons.edit_outlined, size: 15),
                label: Text(_editing ? '取消编辑' : '编辑详情'),
              ),
              if (_editing) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.save_outlined, size: 15),
                  label: const Text('保存'),
                ),
              ],
            ]),
            const SizedBox(height: 18),
            Text('详情其它信息（可任意添加字段）',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
            const SizedBox(height: 6),
            _ExtraFields(store: widget.store, work: w, entity: w.singleton('detail'), onChanged: widget.onChanged),
          ],
        ),
      ),
    ]);
  }

  /// 点击封面直接换图：选中后立刻复制进作品目录并写回相对路径。
  Future<void> _pickCoverFromDetail() async {
    try {
      final r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
        dialogTitle: '选择作品封面图片',
      );
      final p = (r != null && r.files.isNotEmpty) ? r.files.first.path : null;
      if (p == null) return;
      final copied = await widget.store.copyCover(widget.work.id, p);
      if (copied == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('封面图片读取失败，已保留原封面')));
        }
        return;
      }
      await widget.store.updateWorkMeta(widget.work,
          coverPath: copied, summary: '更换封面图片');
      widget.onChanged();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('选择封面失败：$e')));
      }
    }
  }

  /// 已有字数 / 预计全本字数进度：口径统一，未设目标时只显示当前字数与章节完成度。
  Widget _wordProgress(ThemeData theme) {
    final w = widget.work;
    final now = w.existingWords;
    final target = w.targetWordCount;
    final ratio = target <= 0
        ? 0.0
        : (now / target).clamp(0.0, 1.0).toDouble();
    final chapterTotal = w.chapterCount;
    final withText = w.chaptersWithText;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('已有字数 $now', style: const TextStyle(fontSize: 11.5)),
          const SizedBox(width: 10),
          Text(target > 0 ? '/ 预计 $target（${(ratio * 100).toStringAsFixed(1)}%）' : '（未设预计全本字数）',
              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
          const Spacer(),
          Text('章节 $withText/$chapterTotal 已有正文',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
        ]),
        const SizedBox(height: 8),
        LinearProgressIndicator(value: target > 0 ? ratio : null, minHeight: 5),
        const SizedBox(height: 6),
        Text('字数口径：中文每字 1 词，英文连续单词 1 词，标点与空白不计；'
            '章节编辑页点标题可切换查看「含标点字符数」。',
            style: TextStyle(fontSize: 10, color: theme.colorScheme.onSurfaceVariant)),
      ]),
    );
  }

  Widget _infoView(ThemeData theme) {
    final w = widget.work;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(w.title,
          style: TextStyle(fontSize: wbFont(widget.ui, 20), fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('作者：${w.author.isEmpty ? '未填' : w.author}',
          style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 10),
      Text(w.intro.isEmpty ? '（还没有简介）' : w.intro,
          style: TextStyle(fontSize: wbFont(widget.ui, 13), height: 1.55)),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _Stat('已有字数', '${w.existingWords}'),
        _Stat('章节', '${w.chapterCount}'),
        _Stat('人物卡', '${w.characterCount}'),
        _Stat('预计全本字数', w.targetWords.isEmpty ? '未设' : w.targetWords),
        _Stat('大纲预计字数', w.outlineTargetWords.isEmpty ? '未设' : w.outlineTargetWords),
        InkWell(
          onTap: () => DiagnosticsDialog.show(context, work: w),
          borderRadius: BorderRadius.circular(8),
          child: _Stat('预计已消耗 tok（点开明细）', '${w.totalTokens}'),
        ),
        InkWell(
          onTap: () => ChangeHistoryDialog.show(context,
              store: widget.store, work: w, onChanged: widget.onChanged),
          borderRadius: BorderRadius.circular(8),
          child: _Stat('变更记录（点开可回退）', '${w.changes.length}'),
        ),
        InkWell(
          onTap: _editWorkStyle,
          borderRadius: BorderRadius.circular(8),
          child: _Stat('整本文风（点开固定全书文风）',
              (WorkConstraints.from(w.constraints).style.isEmpty)
                  ? '未设置'
                  : WorkConstraints.from(w.constraints).style),
        ),
      ]),
      const SizedBox(height: 12),
      _libraryRefCard(theme),
    ]);
  }

  /// 引用资料库：开关 + 多选，作品只存引用配置（不存资料正文）。
  Widget _libraryRefCard(ThemeData theme) {
    final w = widget.work;
    final ids = w.libraryIds;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.library_books_outlined, size: 16,
                color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            const Expanded(
                child: Text('引用资料库',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
            Switch(
              value: w.libraryEnabled,
              onChanged: (v) async {
                if (v && ids.isEmpty) {
                  _snack('先点「选择资料」勾选要引用的资料');
                  return;
                }
                await widget.store.setLibraryRefs(w, v, ids);
                widget.onChanged();
                if (mounted) setState(() {});
              },
            ),
          ]),
          Text('已选 ${ids.length} 份 · 生成时只把最相关的片段交给模型，不会发送整本资料；'
              '片段在写作包预览里可见',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          if (ids.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _libReady
                  ? Wrap(
                      spacing: 6,
                      children: ids.map((id) {
                        final it = _lib.byId(id);
                        return InputChip(
                          label: Text(it?.title ?? '缺失资料',
                              style: const TextStyle(fontSize: 10.5)),
                          onDeleted: () async {
                            final next = List<String>.from(ids)..remove(id);
                            await widget.store.setLibraryRefs(
                                w, w.libraryEnabled && next.isNotEmpty, next);
                            widget.onChanged();
                            if (mounted) setState(() {});
                          },
                        );
                      }).toList(),
                    )
                  : const Text('正在读取资料名称…',
                      style: TextStyle(fontSize: 10.5)),
            ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: _selectLibrary,
            icon: const Icon(Icons.playlist_add_check_outlined, size: 15),
            label: const Text('选择资料', style: TextStyle(fontSize: 11.5)),
          ),
        ]),
      ),
    );
  }

  Future<void> _selectLibrary() async {
    await _lib.init();
    if (!mounted) return;
    final lib = _lib;
    final w = widget.work;
    final selected = <String>{...w.libraryIds};
    final q = TextEditingController();
    try {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        return AlertDialog(
          title: const Text('选择要引用的资料', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 480,
            height: 380,
            child: Column(children: [
              TextField(
                  contextMenuBuilder: ChineseTextMenu.builder(),
                  controller: q,
                  decoration: const InputDecoration(
                      isDense: true,
                      hintText: '搜索资料名 / 标签',
                      border: OutlineInputBorder()),
                  onChanged: (_) => setLocal(() {})),
              Row(children: [
                TextButton(
                    onPressed: () => setLocal(
                        () => selected.addAll(lib.items.map((e) => e.id))),
                    child: const Text('全选')),
                TextButton(
                    onPressed: () => setLocal(() => selected.clear()),
                    child: const Text('清空')),
              ]),
              Expanded(
                child: ListView(
                  children: lib.items
                      .where((e) => q.text.trim().isEmpty ||
                          ('${e.title} ${e.tags.join(' ')}')
                              .toLowerCase()
                              .contains(q.text.trim().toLowerCase()))
                      .map((e) => CheckboxListTile(
                            dense: true,
                            value: selected.contains(e.id),
                            onChanged: (v) => setLocal(() {
                              if (v == true) {
                                selected.add(e.id);
                              } else {
                                selected.remove(e.id);
                              }
                            }),
                            title: Text(e.title, style: const TextStyle(fontSize: 12)),
                            subtitle: Text('${e.chars} 字 · ${e.chunkCount} 块',
                                style: const TextStyle(fontSize: 10.5)),
                          ))
                      .toList(),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确定')),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    final ids = lib.items
        .where((e) => selected.contains(e.id))
        .map((e) => e.id)
        .toList();
    await widget.store.setLibraryRefs(w, w.libraryEnabled && ids.isNotEmpty, ids);
    widget.onChanged();
    if (mounted) setState(() {});
    } finally {
      q.dispose();
    }
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(t), duration: const Duration(seconds: 3)));
  }

  /// 整本作品文风：与顶栏 / 页面头部同一个设置弹窗。
  Future<void> _editWorkStyle() => WorkStyleDialog.show(context,
      store: widget.store, work: widget.work, onChanged: widget.onChanged)
      .then((_) {
    if (mounted) setState(() {});
  });

  Widget _editForm() {
    return Column(children: [
      _field('作品名', _title),
      _field('作家名', _author),
      _field('简介', _intro, maxLines: 3),
      Row(children: [
        Expanded(child: _field('预计全本字数', _target)),
        const SizedBox(width: 8),
        Expanded(child: _field('大纲预计字数', _outlineTarget)),
      ]),
      Row(children: [
        OutlinedButton.icon(
          onPressed: () async {
            try {
              final r = await FilePicker.platform.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
                dialogTitle: '选择作品封面图片',
              );
              final p = (r != null && r.files.isNotEmpty)
                  ? r.files.first.path
                  : null;
              if (p != null && mounted) setState(() => _cover.text = p);
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('选择封面失败：$e')));
              }
            }
          },
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 15),
          label: const Text('选择封面图片', style: TextStyle(fontSize: 11.5)),
        ),
        if (_cover.text.isNotEmpty) ...[
          const SizedBox(width: 8),
          Expanded(
            child: Text(_cover.text.split(Platform.pathSeparator).last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11)),
          ),
          IconButton(
            onPressed: () => setState(() => _cover.text = ''),
            icon: const Icon(Icons.close, size: 15),
            tooltip: '移除封面图片',
          ),
        ],
      ]),
    ]);
  }

  Widget _field(String label, TextEditingController c, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: c,
          maxLines: maxLines,
          style: const TextStyle(fontSize: 12.5),
          decoration: InputDecoration(
            isDense: true,
            labelText: label,
            labelStyle: const TextStyle(fontSize: 11.5),
            border: const OutlineInputBorder(),
          ),
        ),
      );
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat(this.label, this.value);
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text('$label：$value', style: const TextStyle(fontSize: 11.5)),
    );
  }
}

// ---------------------------------------------------------------- 大纲

class WbOutlinePage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final ValueNotifier<int>? saveSignal;
  final VoidCallback? onNeedProvider;
  /// 按页面作用域登记离开守卫；注销时带 guard 身份，避免旧页 dispose 清掉新页守卫。
  final GuardRegistrar? registerGuard;
  final UiConfig ui;
  const WbOutlinePage(
      {super.key,
      required this.store,
      required this.work,
      required this.onChanged,
      this.saveSignal,
      this.onNeedProvider,
      this.registerGuard,
      required this.ui});

  @override
  State<WbOutlinePage> createState() => _WbOutlinePageState();
}

class _WbOutlinePageState extends State<WbOutlinePage> {
  late final Future<bool> Function() _guard;
  late TextEditingController _text;
  bool _dirty = false;
  bool _externalChange = false; // AI 改过，但使用者还有未保存输入
  bool _syncing = false; // 程序改输入框时屏蔽监听，避免嵌套 setState
  late String _baseText; // 上次与存储同步的文本
  Timer? _autoSave; // 防抖自动保存
  late TextUndoStack _undo;
  bool _saving = false;
  String _saveHint = '';
  Timer? _hintTimer;
  /// 本页绑定的大纲实体 id（切换大纲时由 WbPageRouter 的 ValueKey 重建页面）。
  late final String _outlineId;

  WbEntity get _outline =>
      widget.work.outlineById(_outlineId) ?? widget.work.currentOutline();

  String get _outlineName => widget.work.outlineName(_outlineId);

  String get _storedText => (_outline.data['大纲正文'] ?? '').toString();

  @override
  void initState() {
    super.initState();
    _outlineId = widget.work.currentOutlineId;
    _baseText = _storedText;
    _undo = TextUndoStack(_baseText);
    _text = TextEditingController(text: _baseText);
    _text.addListener(() {
      if (!mounted || _syncing) return;
      // 使用者把内容手动改成与 AI 版一致：冲突已消失，无需再弹覆盖确认
      if (_externalChange && _text.text == _storedText) {
        setState(() {
          _baseText = _text.text;
          _dirty = false;
          _externalChange = false;
        });
        return;
      }
      final d = _text.text != _baseText;
      if (d != _dirty) setState(() => _dirty = d);
      _undo.onChanged(_text.text);
      _scheduleAutoSave();
    });
    widget.store.addListener(_onStoreChanged);
    widget.saveSignal?.addListener(_onSaveSignal);
    _guard = () => flushOrWarn(context);
    widget.registerGuard?.call('outline', _guard);
  }

  void _onSaveSignal() {
    if (mounted) _save();
  }

  @override
  void didUpdateWidget(covariant WbOutlinePage old) {
    super.didUpdateWidget(old);
    if (old.store != widget.store) {
      old.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
    if (old.saveSignal != widget.saveSignal) {
      old.saveSignal?.removeListener(_onSaveSignal);
      widget.saveSignal?.addListener(_onSaveSignal);
    }
  }

  /// AI 面板 / 回退 / 核验修复改了大纲：无本地输入时静默同步；有输入时标冲突，不覆盖。
  void _onStoreChanged() {
    if (!mounted) return;
    final latest = _storedText;
    if (latest == _baseText) return;
    if (_dirty) {
      if (!_externalChange) setState(() => _externalChange = true);
      _baseText = latest; // 基线跟上，但输入框保留使用者内容
    } else {
      setState(() {
        _syncing = true;
        _text.text = latest;
        _syncing = false;
        _baseText = latest;
        _dirty = false;
        _externalChange = false;
      });
    }
  }

  void _adoptExternal() {
    setState(() {
      _syncing = true;
      _text.text = _storedText;
      _syncing = false;
      _baseText = _storedText;
      _dirty = false;
      _externalChange = false;
    });
  }

  @override
  void dispose() {
    _autoSave?.cancel();
    _hintTimer?.cancel();
    widget.store.removeListener(_onStoreChanged);
    widget.saveSignal?.removeListener(_onSaveSignal);
    widget.registerGuard?.call('outline', _guard, unregister: true);
    // 切页销毁时若还有未保存内容且没有 AI 冲突，兜底落盘一次
    if (_text.text != _storedText && !_externalChange) {
      unawaited(_save(silent: true));
    }
    _text.dispose();
    super.dispose();
  }

  /// 停手 1.5 秒自动保存；AI 期间改过内容（外部冲突）时不自动保存，留给使用者决定。
  void _scheduleAutoSave() {
    _autoSave?.cancel();
    if (_externalChange) return;
    _autoSave = Timer(const Duration(milliseconds: 1500), () async {
      if (!mounted || _externalChange || _saving) return;
      if (_text.text == _storedText) return;
      await _save(silent: true);
    });
  }

  void _undoStep() {
    final v = _undo.undo(_text.text);
    if (v == null) return;
    setState(() {
      _syncing = true;
      _text.text = v;
      _syncing = false;
      _dirty = v != _baseText;
    });
    _scheduleAutoSave();
  }

  void _redoStep() {
    final v = _undo.redo(_text.text);
    if (v == null) return;
    setState(() {
      _syncing = true;
      _text.text = v;
      _syncing = false;
      _dirty = v != _baseText;
    });
    _scheduleAutoSave();
  }

  /// 切页前由外壳调用：有未保存内容时先保存，返回 false 表示使用者选择留下。
  Future<bool> flushOrWarn(BuildContext context) async {
    if (_text.text == _storedText || _externalChange == false) {
      if (_text.text != _storedText) await _save(silent: true);
      return true;
    }
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: const Text('大纲有未保存的修改'),
        content: const Text('AI 也改过大纲，直接保存会覆盖 AI 版本；留在这里可以先决定采用哪一边。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'stay'), child: const Text('留在这里')),
          TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('放弃本地输入')),
          FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('保存我的版本')),
        ],
      ),
    );
    if (choice == 'save') {
      await _save(silent: true, forceOverwrite: true);
      return true;
    }
    if (choice == 'discard') {
      _adoptExternal();
      return true;
    }
    return false;
  }

  Future<void> _save({bool silent = false, bool forceOverwrite = false}) async {
    final beforeText = _storedText;
    // 有 AI 新内容且使用者还在编辑旧内容：先确认，避免把 AI 刚写的覆盖回旧版
    if (_externalChange && _dirty && !forceOverwrite) {
      // 显式三态：null / 未知值（含点弹窗外部、返回键）一律按「取消」处理，
      // 绝不能把点空白当成「仍然覆盖」而用旧输入盖掉 AI 刚写的大纲。
      const cancel = 'cancel', adopt = 'adopt', overwrite = 'overwrite';
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('大纲已被 AI 修改'),
          content: const Text(
              '你正在编辑的是修改前的内容，直接保存会覆盖 AI 刚写入的大纲。\n\n'
              '选择「采用 AI 版本」放弃本地输入；选择「仍然覆盖」按你的输入保存。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, cancel),
                child: const Text('取消')),
            TextButton(
                onPressed: () => Navigator.pop(context, adopt),
                child: const Text('采用 AI 版本')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(context, overwrite),
                child: const Text('仍然覆盖')),
          ],
        ),
      );
      if (choice == adopt) {
        _adoptExternal();
        return;
      }
      if (choice != overwrite) return; // 取消 / 点空白 / 返回键：什么都不做
    }

    final afterText = _text.text;
    final o = _outline;
    // 以最新数据为基底，只改「大纲正文」，AI 新增的其它字段原样保留
    final data = Map<String, dynamic>.from(o.data);
    data['大纲正文'] = _text.text;
    data.putIfAbsent('预计字数', () => widget.work.outlineTargetWords);
    final next = o.copy().toJson();
    next['data'] = data;
    if (mounted && !silent) setState(() => _saving = true);
    await widget.store.applyEntityChange(
      widget.work,
      scope: 'outline',
      entityId: o.id,
      after: next,
      summary: '手动修改大纲《$_outlineName》',
    );
    if (!mounted) return;
    setState(() {
      _baseText = _text.text;
      _dirty = false;
      _externalChange = false;
      _saving = false;
      _saveHint = silent ? '已自动保存' : '已保存';
    });
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _saveHint = '');
    });
    widget.onChanged();
    _autoSave?.cancel();
    // T3：手动保存只提示、不自动调模型（自动保存 silent 不打扰）
    if (!silent && beforeText.trim() != afterText.trim() && mounted) {
      final m = ScaffoldMessenger.maybeOf(context);
      m?.showSnackBar(SnackBar(
        content: const Text('大纲已保存 · 可把新出现的设定同步到人物卡等板块'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: '同步新设定',
          onPressed: () => OutlineSyncUi.proposeAndConfirm(
            context,
            store: widget.store,
            work: widget.work,
            beforeText: beforeText,
            afterText: afterText,
            label: '大纲《$_outlineName》（手动保存）',
            outlineId: _outlineId,
            manual: true,
            onChanged: widget.onChanged,
          ),
        ),
      ));
    }
  }

  /// 大纲切换条：总纲 | 第一卷大纲 | … | ＋新建；切走前先 flush 当前输入。
  Widget _outlineBar(BuildContext context) {
    final theme = Theme.of(context);
    final list = widget.work.outlineList();
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
          border: Border(
              bottom: BorderSide(color: theme.colorScheme.outlineVariant))),
      child: Row(children: [
        Icon(Icons.account_tree_outlined, size: 15,
            color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final e in list)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: ChoiceChip(
                    label: Text(widget.work.outlineName(e.id),
                        style: const TextStyle(fontSize: 11)),
                    selected: e.id == _outlineId,
                    onSelected: (_) => _switchOutline(e.id),
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          onPressed: _newOutlineDialog,
          icon: const Icon(Icons.add, size: 16),
          tooltip: '新建大纲（空白 / 复制当前 / AI 生成）',
        ),
        PopupMenuButton<String>(
          tooltip: '大纲管理',
          icon: const Icon(Icons.more_horiz, size: 16),
          onSelected: (v) {
            if (v == 'rename') _renameOutlineDialog();
            if (v == 'meta') _outlineMetaDialog();
            if (v == 'delete') _deleteOutlineConfirm();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'rename', child: Text('重命名当前大纲')),
            PopupMenuItem(value: 'meta', child: Text('覆盖章节 / 状态')),
            PopupMenuItem(value: 'delete', child: Text('删除当前大纲')),
          ],
        ),
      ]),
    );
  }

  Future<void> _switchOutline(String id) async {
    if (id == _outlineId) return;
    // 切走前先落盘（有 AI 冲突时按既有三态守卫处理）
    if (!(await flushOrWarn(context))) return;
    await widget.store.setCurrentOutline(widget.work, id);
    widget.onChanged(); // WbPageRouter 用 ValueKey(outlineId) 重建本页
  }

  Future<void> _newOutlineDialog() async {
    final nameC = TextEditingController(text: '第 ${widget.work.outlineList().length + 1} 卷大纲');
    final startC = TextEditingController();
    final endC = TextEditingController();
    var mode = '空白';
    try {
      final v = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
          title: const Text('新建大纲', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                  controller: nameC,
                  decoration: const InputDecoration(labelText: '大纲名称（必填）')),
              Row(children: [
                Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: startC,
                    decoration: const InputDecoration(labelText: '起始章（可空）'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: endC,
                    decoration: const InputDecoration(labelText: '结束章（可空）'))),
              ]),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: mode,
                decoration: const InputDecoration(labelText: '创建方式'),
                items: const [
                  DropdownMenuItem(value: '空白', child: Text('空白')),
                  DropdownMenuItem(value: '复制当前', child: Text('复制当前大纲')),
                  DropdownMenuItem(value: 'AI 生成', child: Text('AI 按想法生成（复用长文本通道）')),
                ],
                onChanged: (v) => setLocal(() => mode = v ?? '空白'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, <String, dynamic>{
                      'name': nameC.text.trim(),
                      'start': int.tryParse(startC.text.trim()) ?? 0,
                      'end': int.tryParse(endC.text.trim()) ?? 0,
                      'mode': mode,
                    }),
                child: const Text('创建')),
          ],
        )),
      );
      if (v == null || !mounted) return;
      final name = (v['name'] ?? '').toString();
      if (name.isEmpty) {
        _snack('大纲名称不能为空');
        return;
      }
      if (!(await flushOrWarn(context))) return;
      final id = await widget.store.createOutline(widget.work,
          name: name,
          fromId: v['mode'] == '复制当前' ? _outlineId : '',
          start: v['start'] as int,
          end: v['end'] as int);
      widget.onChanged();
      if (v['mode'] == 'AI 生成') {
        // 复用长文本通道：打开 AI 面板并让它针对这本新大纲生成
        _snack('已创建《$name》并设为当前，可点右上 AI 把想法交给它生成正文');
      } else {
        _snack('已创建大纲《$name》');
      }
      if (id.isEmpty) _snack('创建失败，请重试');
    } finally {
      nameC.dispose();
      startC.dispose();
      endC.dispose();
    }
  }

  Future<void> _renameOutlineDialog() async {
    final c = TextEditingController(text: _outlineName);
    try {
      final v = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('重命名大纲', style: TextStyle(fontSize: 15)),
          content: TextField(contextMenuBuilder: ChineseTextMenu.builder(),
              controller: c, decoration: const InputDecoration(labelText: '大纲名称')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('确定')),
          ],
        ),
      );
      if (v == null || v.isEmpty || !mounted) return;
      await widget.store.updateOutlineMeta(widget.work, _outlineId, name: v);
      widget.onChanged();
      _snack('已重命名为《$v》');
    } finally {
      c.dispose();
    }
  }

  Future<void> _outlineMetaDialog() async {
    final o = _outline;
    final startC = TextEditingController(text: (o.data['起始章'] ?? '').toString());
    final endC = TextEditingController(text: (o.data['结束章'] ?? '').toString());
    var status = (o.data['状态'] ?? '进行中').toString();
    try {
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
          title: Text('《$_outlineName》设置', style: const TextStyle(fontSize: 15)),
          content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('覆盖章节用于「按章自动选用哪本大纲」；写作时章节手动绑定优先。',
                style: TextStyle(fontSize: 11)),
            Row(children: [
              Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                  controller: startC, decoration: const InputDecoration(labelText: '起始章'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(contextMenuBuilder: ChineseTextMenu.builder(),
                  controller: endC, decoration: const InputDecoration(labelText: '结束章'))),
            ]),
            DropdownButtonFormField<String>(
              initialValue: status,
              decoration: const InputDecoration(labelText: '状态'),
              items: const [
                DropdownMenuItem(value: '进行中', child: Text('进行中')),
                DropdownMenuItem(value: '已完成', child: Text('已完成')),
                DropdownMenuItem(value: '废弃', child: Text('废弃')),
              ],
              onChanged: (v) => setLocal(() => status = v ?? '进行中'),
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
          ],
        )),
      );
      if (ok != true || !mounted) return;
      await widget.store.updateOutlineMeta(widget.work, _outlineId,
          start: int.tryParse(startC.text.trim()) ?? 0,
          end: int.tryParse(endC.text.trim()) ?? 0,
          status: status);
      widget.onChanged();
      _snack('已保存大纲设置');
    } finally {
      startC.dispose();
      endC.dispose();
    }
  }

  Future<void> _deleteOutlineConfirm() async {
    if (widget.work.outlineList().length <= 1) {
      _snack('至少要保留一本大纲');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这本大纲？', style: TextStyle(fontSize: 15)),
        content: Text('将删除《$_outlineName》。若章节/节点绑定了这本大纲，将解除绑定（节点不会丢失）。'
            '删除可在变更历史里撤销。', style: const TextStyle(fontSize: 12)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认删除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final done = await widget.store.deleteOutline(widget.work, _outlineId);
    widget.onChanged();
    _snack(done ? '已删除大纲，可到变更历史撤销' : '至少要保留一本大纲');
  }

  void _snack(String text) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final o = _outline;
    return Column(children: [
      WbPageHeader(
        work: widget.work,
        scope: 'outline',
        store: widget.store,
        onChanged: widget.onChanged,
        hint: '可以自己写，也可以把想法交给 AI；停手 1.5 秒自动保存',
        onNeedProvider: widget.onNeedProvider,
        ui: widget.ui,
      ),
      _outlineBar(context),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 12, 4),
        child: Row(children: [
          Expanded(
            child: Row(children: [
              if (_externalChange)
                Flexible(
                  child: Text('AI 已改过大纲，本地输入是修改前的内容',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.error)),
                )
              else if (_dirty)
                Flexible(
                  child: Text('有未保存的修改',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11.5,
                          color: Theme.of(context).colorScheme.error)),
                ),
              if (_externalChange) ...[
                const SizedBox(width: 6),
                TextButton(
                  onPressed: _adoptExternal,
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28)),
                  child: const Text('采用 AI 版本', style: TextStyle(fontSize: 11.5)),
                ),
              ],
              if (_saveHint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 8),
                  child: Text(_saveHint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.green)),
                ),
            ]),
          ),
          IconButton(
            onPressed: _undoStep,
            icon: const Icon(Icons.undo, size: 16),
            tooltip: '撤销（Ctrl+Z）',
          ),
          IconButton(
            onPressed: _redoStep,
            icon: const Icon(Icons.redo, size: 16),
            tooltip: '重做（Ctrl+Y）',
          ),
          IconButton(
            onPressed: () => copyText(context, _text.text, label: '大纲已复制'),
            icon: const Icon(Icons.copy_all_outlined, size: 16),
            tooltip: '复制大纲全文',
          ),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(),
            icon: const Icon(Icons.save_outlined, size: 15),
            label: const Text('保存大纲', style: TextStyle(fontSize: 12)),
          ),
        ]),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
          // 打字级撤销/重做快捷键；Ctrl+S 交给外壳统一处理
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undoStep,
              const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redoStep,
              const SingleActivator(LogicalKeyboardKey.keyZ,
                  control: true, shift: true): _redoStep,
            },
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _text,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(fontSize: wbFont(widget.ui, 13.5), height: 1.7),
              decoration: const InputDecoration(
                hintText: '在这里写大纲，或点右上角 AI 把想法告诉它…（停手 1.5 秒自动保存）',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
        child: Text('大纲其它字段（可任意添加）',
            style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.primary)),
      ),
      SizedBox(
        height: 150,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: _ExtraFields(
              store: widget.store, work: widget.work, entity: o, onChanged: widget.onChanged),
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- 通用实体列表

const List<String> _characterFilters = [
  '全部', '已出场', '未出场', '死亡', '存活', '受伤', '主角', '配角', '路人'
];

class WbEntityListPage extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final String kind;
  final VoidCallback onChanged;
  final String initialQuery;
  final VoidCallback? onNeedProvider;
  final UiConfig ui;
  const WbEntityListPage({
    super.key,
    required this.store,
    required this.work,
    required this.kind,
    required this.onChanged,
    this.initialQuery = '',
    this.onNeedProvider,
    required this.ui,
  });

  @override
  State<WbEntityListPage> createState() => _WbEntityListPageState();
}

class _WbEntityListPageState extends State<WbEntityListPage> {
  String _filter = '全部';
  String _query = '';
  final _queryC = TextEditingController();

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery.trim();
    _queryC.text = _query;
    // AI 面板改完人物卡 / 世界观 / 事件后立刻刷新，不用切页再切回
    widget.store.addListener(_onStoreChanged);
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant WbEntityListPage old) {
    super.didUpdateWidget(old);
    if (widget.initialQuery != old.initialQuery) {
      _query = widget.initialQuery.trim();
      _queryC.text = _query;
    }
    if (old.store != widget.store) {
      old.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    _queryC.dispose();
    super.dispose();
  }

  /// 筛选只看「状态类字段」，不去扫全部字段：
  /// 否则正文 / 设定里出现「死」「受伤」等字眼就会把人物误筛进来。
  /// 约定键名只是共同语言，字段本身仍可任意增删；找不到约定键时退回短值字段。
  static const _stateKeys = [
    '是否存活',
    '目前状态',
    '是否出场',
    '存活',
    '状态',
    '出场',
  ];

  List<String> _statusValues(WbEntity e) {
    final out = <String>[];
    for (final k in _stateKeys) {
      final v = e.data[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) out.add(s);
    }
    if (out.isEmpty) {
      // 用户完全自定义字段时，用短值兜底（长正文不算状态）
      for (final v in e.data.values) {
        final s = v.toString().trim();
        if (s.isNotEmpty && s.length <= 20) out.add(s);
      }
    }
    return out;
  }

  bool _match(WbEntity e, String f) {
    if (f == '全部') return true;
    // 身份类只看身份字段，状态类只看状态字段，互不串扰
    if (const ['主角', '配角', '路人'].contains(f)) {
      final v = (e.data['身份'] ?? '').toString().trim();
      return v == f || v.contains(f);
    }
    final values = _statusValues(e);
    bool has(String k) => values.any((v) => v.contains(k));
    switch (f) {
      case '死亡':
        return has('死') || has('亡') || has('阵亡') || has('已故');
      case '存活':
        if (has('死') || has('亡') || has('阵亡') || has('已故')) return false;
        return has('存活') || has('活着') || has('健在');
      case '已出场':
        return has('已出场') || (has('出场') && !has('未出场'));
      case '未出场':
        return has('未出场');
      case '受伤':
        return has('受伤') || has('负伤') || has('重伤');
      default:
        // 身份（主角/配角/路人）只看状态字段里的身份值
        return values.any((v) => v == f || v.contains(f));
    }
  }

  Future<void> _openAi(BuildContext context) async {
    final list = await ProviderStore().load();
    if (!context.mounted) return;
    if (list.isEmpty && widget.onNeedProvider != null) {
      await showNoProviderDialog(context, onOpenProviders: widget.onNeedProvider!);
      return;
    }
    await AiPanel.show(context,
        store: widget.store,
        work: widget.work,
        scope: widget.kind,
        onChanged: widget.onChanged);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = widget.work.ofKind(widget.kind).where((e) {
      if (!_match(e, _filter)) return false;
      if (_query.isEmpty) return true;
      return e.data.values.any((v) => v.toString().contains(_query));
    }).toList();

    return Column(children: [
      WbPageHeader(
        work: widget.work,
        scope: widget.kind,
        store: widget.store,
        onChanged: widget.onChanged,
        hint: _hintOf(widget.kind),
        onNeedProvider: widget.onNeedProvider,
        ui: widget.ui,
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
        child: Row(children: [
          Expanded(
            child: SizedBox(
              height: 36,
              child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                controller: _queryC,
                onChanged: (v) => setState(() => _query = v.trim()),
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索…',
                  prefixIcon: Icon(Icons.search, size: 16),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => _edit(context, null),
            icon: const Icon(Icons.add, size: 15),
            label: Text('添加${kWbKindNames[widget.kind] ?? ''}',
                style: const TextStyle(fontSize: 12)),
          ),
        ]),
      ),
      if (widget.kind == 'character')
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 4),
          // 筛选标签自动换行：窄窗口也能看到全部筛选项，不再被横向裁掉
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _characterFilters
                .map((f) => ChoiceChip(
                      label: Text(f, style: const TextStyle(fontSize: 11)),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ))
                .toList(),
          ),
        ),
      Expanded(
        child: list.isEmpty && _query.isEmpty && _filter == '全部'
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.auto_stories_outlined,
                      size: 46, color: theme.colorScheme.outlineVariant),
                  const SizedBox(height: 10),
                  Text('还没有${kWbKindNames[widget.kind] ?? ''}',
                      style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 12),
                  OverflowBar(
                    alignment: MainAxisAlignment.center,
                    spacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => _edit(context, null),
                        icon: const Icon(Icons.edit_outlined, size: 15),
                        label: Text('自己写一条', style: TextStyle(fontSize: 11.5)),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _openAi(context),
                        icon: const Icon(Icons.auto_awesome, size: 15),
                        label: const Text('让 AI 生成', style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                ]),
              )
            : list.isEmpty
                ? Center(
                    child: Text('没有符合条件的内容，换个筛选或关键词试试',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: theme.colorScheme.onSurfaceVariant)))
                : ListView.builder(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
                itemCount: list.length,
                itemBuilder: (_, i) => _WbCard(
                  entity: list[i],
                  store: widget.store,
                  work: widget.work,
                  onChanged: widget.onChanged,
                  onEdit: () => _edit(context, list[i]),
                  ui: widget.ui,
                ),
              ),
      ),
    ]);
  }

  String _hintOf(String kind) => switch (kind) {
        'chapter' => '展示作品现有章节；正文与字段可任意修改',
        'character' => '卡片展示简略信息，点开看详情；可编辑任意信息、定身份、按状态筛选',
        'world' => '世界基本设定，可任意添加或修改',
        'event' => '世界状态与已发生事件，可任意添加或修改',
        _ => '可任意添加与修改信息',
      };

  Future<void> _edit(BuildContext context, WbEntity? e) async {
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => FreeFieldsDialog(
        title: '${e == null ? '添加' : '编辑'}${kWbKindNames[widget.kind] ?? ''}',
        data: e?.data ?? _defaults(widget.kind),
        suggestedKeys: kWbStandardKeys[widget.kind] ?? const [],
      ),
    );
    if (data == null) return;
    final id = e?.id ??
        '${widget.kind}_${DateTime.now().microsecondsSinceEpoch}';
    final base = e?.copy().toJson() ?? {
      'id': id,
      'kind': widget.kind,
      'order': widget.work.ofKind(widget.kind).length,
      'updatedAt': DateTime.now().toIso8601String(),
    };
    base['data'] = data;
    await widget.store.applyEntityChange(
      widget.work,
      scope: widget.kind,
      entityId: id,
      after: base,
      summary: '${e == null ? '新建' : '修改'}${kWbKindNames[widget.kind] ?? ''}·${_nameOf(data)}',
    );
    widget.onChanged();
  }

  static String _nameOf(Map<String, dynamic> d) {
    for (final k in ['姓名', '章节名', '设定名称', '事件名称', '作品名']) {
      final v = d[k];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString();
    }
    return '';
  }

  static Map<String, dynamic> _defaults(String kind) {
    final out = <String, dynamic>{};
    for (final k in kWbStandardKeys[kind] ?? const <String>[]) {
      out[k] = '';
    }
    return out;
  }
}

class _WbCard extends StatelessWidget {
  final WbEntity entity;
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;
  final VoidCallback onEdit;
  final UiConfig ui;
  const _WbCard({
    required this.entity,
    required this.store,
    required this.work,
    required this.onChanged,
    required this.onEdit,
    required this.ui,
  });

  /// 关系摘要由 relations 实时计算（人物卡 data 不存关系，单一数据源）。
  Widget _relationSummary(ThemeData theme, BuildContext context) {
    final rels = relationsOf(work.relations, entity.id);
    String side(String id) => (work.entities[id]?.title ?? '').toString();
    final text = rels.isEmpty
        ? '还没有关系'
        : rels
            .take(6)
            .map((r) =>
                '${r.label.isEmpty ? r.type : r.label}：${side(otherSide(r, entity.id))}')
            .join('　');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        Icon(Icons.hub_outlined, size: 14, color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Expanded(
            child: Text(text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11))),
        TextButton.icon(
          onPressed: () => RelationGraphDialog.show(context,
              store: store,
              work: work,
              focusId: entity.id,
              onChanged: onChanged),
          icon: const Icon(Icons.open_in_new, size: 13),
          label: const Text('关系视图', style: TextStyle(fontSize: 11)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        title: Text(entity.title,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        subtitle: Text(
          entity.brief.map((e) => '${e.key}：${e.value}').join('　'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in entity.data.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: SelectableText.rich(
                      contextMenuBuilder: ChineseTextMenu.builder(),
                      TextSpan(children: [
                        TextSpan(
                            text: '${e.key}：',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: wbFont(ui, 12))),
                        TextSpan(text: e.value.toString(),
                            style: TextStyle(fontSize: wbFont(ui, 12))),
                      ]),
                    ),
                  ),
                if (entity.kind == 'character') ...[
                  const SizedBox(height: 8),
                  _relationSummary(theme, context),
                ],
                const SizedBox(height: 6),
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton.icon(
                    onPressed: () => copyText(
                        context,
                        '${entity.title}\n' +
                            entity.data.entries
                                .map((e) => '${e.key}：${e.value}')
                                .join('\n'),
                        label: '已复制卡片内容'),
                    icon: const Icon(Icons.copy, size: 14),
                    label: const Text('复制', style: TextStyle(fontSize: 11.5)),
                  ),
                  TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label: const Text('编辑', style: TextStyle(fontSize: 11.5)),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      // 删除人物 + 清理相关关系用同一个 batchId，变更历史里「撤销这一批」一次还原
                      final hasRel = entity.kind == 'character' &&
                          work.relations.any((r) =>
                              r.fromId == entity.id || r.toId == entity.id);
                      final batch = hasRel
                          ? 'char_del_${DateTime.now().microsecondsSinceEpoch}'
                          : null;
                      await store.applyEntityChange(work,
                          scope: entity.kind,
                          entityId: entity.id,
                          after: null,
                          batchId: batch,
                          summary: '删除${kWbKindNames[entity.kind]}·${entity.title}');
                      if (batch != null) {
                        await store.applyRelationChange(
                            work,
                            '删除人物「${entity.title}」时清理相关关系',
                            (all) => all.removeWhere((r) =>
                                r.fromId == entity.id ||
                                r.toId == entity.id),
                            batchId: batch);
                      }
                      onChanged();
                    },
                    icon: const Icon(Icons.delete_outline, size: 14, color: Colors.red),
                    label: const Text('删除',
                        style: TextStyle(fontSize: 11.5, color: Colors.red)),
                  ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 自由字段编辑

/// 任意信息的关键：字段可自由增删，不设枚举限制；建议键名只是提示。
class FreeFieldsDialog extends StatefulWidget {
  final String title;
  final Map<String, dynamic> data;
  final List<String> suggestedKeys;
  const FreeFieldsDialog({
    super.key,
    required this.title,
    required this.data,
    this.suggestedKeys = const [],
  });

  @override
  State<FreeFieldsDialog> createState() => _FreeFieldsDialogState();
}

class _FreeFieldsDialogState extends State<FreeFieldsDialog> {
  late List<MapEntry<String, TextEditingController>> _rows;
  final _newKey = TextEditingController();

  @override
  void initState() {
    super.initState();
    _rows = widget.data.entries
        .map((e) => MapEntry(
            e.key, TextEditingController(text: e.value.toString())))
        .toList();
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.value.dispose();
    }
    _newKey.dispose();
    super.dispose();
  }

  void _addKey([String? key]) {
    final k = (key ?? _newKey.text).trim();
    if (k.isEmpty) return;
    if (_rows.any((r) => r.key == k)) return;
    setState(() => _rows.add(MapEntry(k, TextEditingController())));
    _newKey.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.title, style: const TextStyle(fontSize: 15)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < _rows.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  SizedBox(
                    width: 120,
                    child: Text(_rows[i].key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  Expanded(
                    child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                      controller: _rows[i].value,
                      maxLines: 3,
                      minLines: 1,
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => setState(() {
                      _rows[i].value.dispose();
                      _rows.removeAt(i);
                    }),
                    icon: const Icon(Icons.remove_circle_outline, size: 16, color: Colors.red),
                    tooltip: '删除这个字段',
                  ),
                ]),
              ),
            const Divider(),
            if (widget.suggestedKeys.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 5,
                  children: widget.suggestedKeys
                      .map((k) => ActionChip(
                            label: Text('+ $k', style: const TextStyle(fontSize: 10.5)),
                            onPressed: () => _addKey(k),
                          ))
                      .toList(),
                ),
              ),
            Row(children: [
              Expanded(
                child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                  controller: _newKey,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '自定义新字段名',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _addKey(),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton(onPressed: () => _addKey(), child: const Text('添加字段')),
            ]),
            const SizedBox(height: 6),
            Text('字段完全自由：可以新增任意信息，删除字段也没问题。',
                style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final out = <String, dynamic>{};
            for (final r in _rows) {
              out[r.key] = r.value.text;
            }
            Navigator.pop(context, out);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 单例实体（详情 / 大纲）的自由字段区。
class _ExtraFields extends StatelessWidget {
  final WorkbenchStore store;
  final WbWork work;
  final WbEntity entity;
  final VoidCallback onChanged;
  const _ExtraFields({
    required this.store,
    required this.work,
    required this.entity,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final keys = entity.data.keys.toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: keys
            .map((k) => Chip(
                  label: Text('$k：${_clip(entity.data[k].toString())}',
                      style: const TextStyle(fontSize: 10.5)),
                ))
            .toList(),
      ),
      const SizedBox(height: 6),
      OutlinedButton.icon(
        onPressed: () async {
          final data = await showDialog<Map<String, dynamic>>(
            context: context,
            builder: (_) => FreeFieldsDialog(
              title: '编辑${kWbKindNames[entity.kind] ?? ''}字段',
              data: Map<String, dynamic>.from(entity.data),
              suggestedKeys: kWbStandardKeys[entity.kind] ?? const [],
            ),
          );
          if (data == null) return;
          final next = entity.copy().toJson();
          next['data'] = data;
          await store.applyEntityChange(work,
              scope: entity.kind,
              entityId: entity.id,
              after: next,
              summary: '修改${kWbKindNames[entity.kind]}字段');
          onChanged();
        },
        icon: const Icon(Icons.tune, size: 14),
        label: const Text('编辑字段', style: TextStyle(fontSize: 11.5)),
      ),
    ]);
  }

  static String _clip(String s) => s.length <= 30 ? s : '${s.substring(0, 30)}…';
}

// ---------------------------------------------------------------- 变更历史 / 手动回退

/// 全部 ChangeSet 的统一入口：手动编辑、删除、AI 修改、核验修复、回退记录都在这里，
/// 关掉 AI 面板之后也能逐条看对比、逐条回退。
class ChangeHistoryDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final VoidCallback onChanged;

  const ChangeHistoryDialog({
    super.key,
    required this.store,
    required this.work,
    required this.onChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required VoidCallback onChanged,
  }) =>
      showDialog<void>(
        context: context,
        builder: (_) => ChangeHistoryDialog(
            store: store, work: work, onChanged: onChanged),
      );

  @override
  State<ChangeHistoryDialog> createState() => _ChangeHistoryDialogState();
}

class _ChangeHistoryDialogState extends State<ChangeHistoryDialog> {
  String _filter = '全部';

  /// 该变更所属 AI 会话的用量（ChangeSet.aiSessionId ↔ UsageRecord.sessionId）。
  UsageRecord? _usageOf(ChangeSet c) {
    final sid = c.aiSessionId;
    if (sid == null || sid.isEmpty) return null;
    for (final u in widget.work.usages) {
      if (u.sessionId == sid) return u;
    }
    return null;
  }

  static String _time(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _revert(ChangeSet c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('回退这条变更'),
        content: Text(
            '${c.summary}\n\n将恢复到这条变更之前的状态。回退本身也会记录，可再回退回来。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认回退')),
        ],
      ),
    );
    if (ok != true) return;
    final done = await widget.store.revert(widget.work, c.id);
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(done ? '已回退：${c.summary}' : '回退失败，记录可能已不存在')));
  }

  Future<void> _revertBatch(String batchId) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤销这一批联动', style: TextStyle(fontSize: 15)),
        content: const Text('同一批大纲联动产生的变更会一起回退：新建的卡片删除、'
            '更新的字段恢复到联动前的值。回退本身也会记录，可再回退回来。',
            style: TextStyle(fontSize: 12, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认撤销')),
        ],
      ),
    );
    if (ok != true) return;
    final n = await widget.store.revertBatch(widget.work, batchId);
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已撤销这一批联动（$n 条变更）')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = widget.work.changes.reversed.toList();
    final list = all.where((c) {
      return switch (_filter) {
        'AI 修改' => c.source == 'ai',
        '手动' => c.source == 'manual',
        '未核验' => !c.verified,
        '回退记录' => c.summary.startsWith('回退：'),
        '大纲联动' => c.batchId != null,
        _ => true,
      };
    }).toList();

    return AlertDialog(
      title: Text('变更历史 · ${widget.work.title}',
          style: const TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 620,
        height: 500,
        child: Column(children: [
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: ['全部', 'AI 修改', '手动', '未核验', '回退记录', '大纲联动']
                  .map((f) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(f, style: const TextStyle(fontSize: 11)),
                          selected: _filter == f,
                          onSelected: (_) => setState(() => _filter = f),
                        ),
                      ))
                  .toList(),
            ),
          ),
          const SizedBox(height: 4),
          Text('本作品预计已消耗 ${widget.work.totalTokens} tok · '
              'AI 调用 ${widget.work.usages.length} 次（可在请求诊断里看明细）',
              style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text('没有符合条件的变更',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: theme.colorScheme.onSurfaceVariant)))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final c = list[i];
                      final u = _usageOf(c);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ExpansionTile(
                          leading: Icon(
                            c.source == 'ai'
                                ? Icons.auto_awesome
                                : Icons.edit_outlined,
                            size: 18,
                            color: c.source == 'ai'
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          title: Text(c.summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5)),
                          subtitle: Text(
                              '${_time(c.at)} · ${c.source == 'ai' ? 'AI' : '手动'} · ${kWbKindNames[c.scope] ?? c.scope} · ${c.verified ? '已核验' : '未核验'}'
                              '${u == null ? '' : '\n${u.exact ? '' : '预计 '}${u.totalTokens} tok · ${u.tokensPerSecond?.toStringAsFixed(1) ?? '—'} tok/s · TTFT ${u.ttftMs ?? 0}ms'}',
                              style: const TextStyle(fontSize: 10.5)),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text('修改前后对比',
                                        style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: theme.colorScheme.primary)),
                                    const SizedBox(height: 4),
                                    SelectableText(diffOf(c), contextMenuBuilder: ChineseTextMenu.builder(),
                                        style: const TextStyle(
                                            fontSize: 11, height: 1.55)),
                                    OverflowBar(
                                      alignment: MainAxisAlignment.end,
                                      children: [
                                        if (c.batchId != null)
                                          TextButton.icon(
                                            onPressed: () => _revertBatch(c.batchId!),
                                            icon: const Icon(Icons.undo, size: 14),
                                            label: const Text('撤销这一批',
                                                style: TextStyle(fontSize: 11)),
                                          ),
                                        TextButton.icon(
                                          onPressed: () => copyText(
                                              context, diffOf(c),
                                              label: '已复制修改前后对比'),
                                          icon: const Icon(Icons.copy, size: 14),
                                          label: const Text('复制对比',
                                              style: TextStyle(fontSize: 11.5)),
                                        ),
                                        TextButton.icon(
                                          onPressed: () => _revert(c),
                                          icon: const Icon(Icons.undo, size: 14),
                                          label: const Text('回退这一条',
                                              style: TextStyle(fontSize: 11.5)),
                                        ),
                                      ],
                                    ),
                                  ]),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }
}
