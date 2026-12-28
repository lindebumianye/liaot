import '../chinese_text_menu.dart';
import 'package:flutter/material.dart';
import '../typing_indicator.dart';
import 'entities.dart';
import 'workbench_store.dart';
import 'usage_ledger.dart';

// ---------------------------------------------------------------- 全局搜索

/// 跨作品、跨大纲/章节正文/人物卡/世界观/事件的全书搜索。
/// 点结果可直接切作品 + 跳到对应页面，用来「更快查找资料、更快定位文本问题」。
class GlobalSearchDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final void Function(String scope, String query) onJump;

  const GlobalSearchDialog({
    super.key,
    required this.store,
    required this.work,
    required this.onJump,
  });

  static Future<void> show(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required void Function(String scope, String query) onJump,
  }) =>
      showDialog<void>(
        context: context,
        builder: (_) =>
            GlobalSearchDialog(store: store, work: work, onJump: onJump),
      );

  @override
  State<GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _Hit {
  final WbWork work;
  final WbEntity entity;
  final String key;
  final String snippet;
  _Hit(this.work, this.entity, this.key, this.snippet);
}

class _GlobalSearchDialogState extends State<GlobalSearchDialog> {
  final _q = TextEditingController();
  String _query = '';
  bool _allWorks = false;
  String _kind = '全部';
  Map<String, String> _bodies = <String, String>{};

  @override
  void initState() {
    super.initState();
    _loadBodies();
  }

  /// 章节正文迁移到独立文件后，搜索需要按需把它们读进来（只在打开搜索面板时一次）。
  Future<void> _loadBodies() async {
    final map = <String, String>{};
    final works = _allWorks ? widget.store.works : <WbWork>[widget.work];
    for (final w in works) {
      map.addAll(await widget.store.bodyMap(w));
    }
    if (mounted) setState(() => _bodies = map);
  }

  @override
  void didUpdateWidget(covariant GlobalSearchDialog old) {
    super.didUpdateWidget(old);
    if (old.work.id != widget.work.id) _loadBodies();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  List<_Hit> _search() {
    final q = _query.trim();
    if (q.isEmpty) return [];
    final works = _allWorks ? widget.store.works : [widget.work];
    final out = <_Hit>[];
    for (final w in works) {
      final items = <WbEntity>[...w.entities.values];
      // 作品元信息也参与搜索
      final meta = <String, String>{
        '作品名': w.title,
        '作家名': w.author,
        '简介': w.intro,
        '预计全本字数': w.targetWords,
        '大纲预计字数': w.outlineTargetWords,
      };
      for (final e in meta.entries) {
        if (_kind != '全部' && _kind != 'detail') continue;
        if (e.value.contains(q)) {
          out.add(_Hit(w,
              WbEntity(id: 'detail_main', kind: 'detail'), e.key,
              _snippet(e.value, q)));
        }
      }
      for (final e in items) {
        if (_kind != '全部' && e.kind != _kind) continue;
        if (e.title.contains(q)) {
          out.add(_Hit(w, e, '标题', e.title));
        }
        for (final f in e.data.entries) {
          final s = f.value.toString();
          if (s.contains(q)) {
            out.add(_Hit(w, e, f.key, _snippet(s, q)));
            if (out.length > 400) return out;
          }
        }
        // 独立正文文件（长篇迁移后章节正文不放在 data 里）
        final body = _bodies[e.id] ?? '';
        if (body.contains(q)) {
          out.add(_Hit(w, e, '正文', _snippet(body, q)));
          if (out.length > 400) return out;
        }
      }
    }
    return out;
  }

  String _snippet(String s, String q) {
    final i = s.indexOf(q);
    final from = (i - 28).clamp(0, s.length);
    final to = (i + q.length + 52).clamp(0, s.length);
    return '${from > 0 ? '…' : ''}${s.substring(from, to).replaceAll('\n', ' ')}'
        '${to < s.length ? '…' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hits = _search();
    return AlertDialog(
      title: const Text('全局搜索', style: TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 640,
        height: 500,
        child: Column(children: [
          TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
            controller: _q,
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(fontSize: 12.5),
            decoration: const InputDecoration(
              isDense: true,
              hintText: '搜正文、设定、人物、事件、大纲、简介…',
              prefixIcon: Icon(Icons.search, size: 17),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Checkbox(
              value: _allWorks,
              onChanged: (v) {
                setState(() => _allWorks = v ?? false);
                _loadBodies();
              },
            ),
            const Text('搜索所有作品', style: TextStyle(fontSize: 11.5)),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButton<String>(
                isDense: true,
                value: _kind,
                style: const TextStyle(fontSize: 11.5),
                items: ['全部', ...kWbKinds]
                    .map((k) => DropdownMenuItem<String>(
                          value: k,
                          child: Text(k == '全部'
                              ? '全部类型'
                              : (kWbKindNames[k] ?? k)),
                        ))
                    .toList(),
                onChanged: (v) => setState(() => _kind = v ?? '全部'),
              ),
            ),
            Text('${hits.length} 条', style: const TextStyle(fontSize: 11)),
          ]),
          const Divider(height: 12),
          Expanded(
            child: _query.trim().isEmpty
                ? Center(
                    child: Text('输入关键词开始搜索',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: theme.colorScheme.onSurfaceVariant)))
                : hits.isEmpty
                    ? Center(
                        child: Text('没有找到「${_query.trim()}」',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: theme.colorScheme.onSurfaceVariant)))
                    : ListView.builder(
                        itemCount: hits.length,
                        itemBuilder: (_, i) {
                          final h = hits[i];
                          return ListTile(
                            dense: true,
                            leading: Icon(Icons.article_outlined,
                                size: 16, color: theme.colorScheme.primary),
                            title: Text(
                                '${h.key}：${h.snippet}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5)),
                            subtitle: Text(
                                '${_allWorks ? '${h.work.title} · ' : ''}'
                                '${kWbKindNames[h.entity.kind] ?? h.entity.kind} · ${h.entity.title}',
                                style: const TextStyle(fontSize: 10.5)),
                            onTap: () async {
                              if (h.work.id != widget.work.id) {
                                await widget.store.setActive(h.work.id);
                              }
                              if (!mounted) return;
                              Navigator.pop(context);
                              widget.onJump(h.entity.kind, h.entity.title);
                            },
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

// ---------------------------------------------------------------- 请求诊断

/// 最近 N 次 AI 调用：接入点、模型、TTFT、tok/s、耗时、结果、错误原文。
/// 用来排查「回得慢 / 为什么失败」，以及查看 tok 统计口径。
class DiagnosticsDialog extends StatefulWidget {
  final WbWork work;
  const DiagnosticsDialog({super.key, required this.work});

  static Future<void> show(BuildContext context, {required WbWork work}) =>
      showDialog<void>(
        context: context,
        builder: (_) => DiagnosticsDialog(work: work),
      );

  @override
  State<DiagnosticsDialog> createState() => _DiagnosticsDialogState();
}

class _DiagnosticsDialogState extends State<DiagnosticsDialog> {
  bool _all = false;
  bool _loading = true;
  List<UsageRecord> _global = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final g = await UsageLedger.all();
    if (!mounted) return;
    setState(() {
      _global = g;
      _loading = false;
    });
  }

  /// 「本作品」看作品维度；「全部」合并全局账本（含日常聊天、无作品归属的调用），按 id 去重。
  List<UsageRecord> get _records {
    if (!_all) return widget.work.usages.reversed.toList();
    final map = <String, UsageRecord>{};
    for (final u in _global) {
      map[u.id] = u;
    }
    for (final u in widget.work.usages) {
      map[u.id] = u;
    }
    final list = map.values.toList()..sort((a, b) => b.at.compareTo(a.at));
    return list;
  }

  static String _scopeName(String scope) => switch (scope) {
        'chat' => '日常聊天',
        'verify' => '核验',
        'quick_create' => '想法速成',
        'chapter_generate' => '章节生成',
        'outline_sync' => '大纲联动',
        _ => kWbKindNames[scope] ?? scope,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = _records;
    final ok = list.where((u) => u.result == 'ok').toList();
    double avgTok = 0, avgTtft = 0;
    if (ok.isNotEmpty) {
      avgTok = ok
              .map((u) => u.tokensPerSecond ?? 0)
              .fold<double>(0, (a, b) => a + b) /
          ok.length;
      avgTtft =
          ok.map((u) => u.ttftMs ?? 0).fold<int>(0, (a, b) => a + b) /
              ok.length;
    }
    final total = list.fold<int>(0, (n, u) => n + u.totalTokens);
    return AlertDialog(
      title: Text('请求诊断 · ${widget.work.title}',
          style: const TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 620,
        height: 500,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ChoiceChip(
              label: const Text('本作品', style: TextStyle(fontSize: 11)),
              selected: !_all,
              onSelected: (_) => setState(() => _all = false),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('全部调用（含聊天/核验/速成）',
                  style: TextStyle(fontSize: 11)),
              selected: _all,
              onSelected: (_) => setState(() => _all = true),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _Chip('累计预计 tok', '$total'),
            _Chip('调用次数', '${list.length}'),
            _Chip('平均 tok/s', avgTok.toStringAsFixed(1)),
            _Chip('平均 TTFT', '${avgTtft.toInt()} ms'),
            _Chip('失败/取消', '${list.where((u) => u.result != 'ok').length}'),
            _Chip('精确用量',
                '${list.where((u) => u.exact).length} / ${list.length}'),
          ]),
          const SizedBox(height: 8),
          Text('token 为估算值（约 1.6 字符/tok）；仅当网关返回 usage 时为精确值。'
              '全部 AI 调用都进全局账本，与作品相关的同时计入本作品。',
              style: TextStyle(
                  fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Expanded(
            child: _loading && _all
                ? const Center(child: SoftLoading(label: '正在读取调用记录…'))
                : list.isEmpty
                    ? Center(
                        child: Text('还没有 AI 调用记录',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: theme.colorScheme.onSurfaceVariant)))
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final u = list[i];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              dense: true,
                              leading: Icon(
                                u.result == 'ok'
                                    ? Icons.check_circle_outline
                                    : (u.result == 'cancelled'
                                        ? Icons.stop_circle_outlined
                                        : Icons.error_outline),
                                size: 17,
                                color: u.result == 'ok'
                                    ? Colors.green
                                    : theme.colorScheme.error,
                              ),
                              title: Text(
                                  '${_scopeName(u.scope)} · ${u.model.isEmpty ? '未指定模型' : u.model} · ${u.result == 'ok' ? '成功' : (u.result == 'cancelled' ? '已取消' : '失败')}',
                                  style: const TextStyle(fontSize: 11.5)),
                              subtitle: Text(
                                  '${u.at.toString().substring(0, 19)} · '
                                  'TTFT ${u.ttftMs ?? 0}ms · 耗时 ${u.elapsedMs ?? 0}ms · '
                                  '${u.tokensPerSecond?.toStringAsFixed(1) ?? '—'} tok/s · '
                                  '${u.exact ? '' : '预计 '}${u.totalTokens} tok'
                                  '${u.error == null ? '' : '\n${u.error}'}',
                                  style: const TextStyle(fontSize: 10.5)),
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

class _Chip extends StatelessWidget {
  final String label;
  final String value;
  const _Chip(this.label, this.value);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text('$label：$value', style: const TextStyle(fontSize: 11)),
      );
}
