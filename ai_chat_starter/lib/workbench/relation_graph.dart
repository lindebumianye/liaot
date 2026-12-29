import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../chinese_text_menu.dart';
import 'character_graph.dart';
import 'entities.dart';
import 'workbench_store.dart';

/// 人物关系视图（M4）：以某个角色为中心的一级关系环形图。
/// 纯 Flutter（CustomPainter + InteractiveViewer），零新依赖；只画一级关系，
/// 点周围任一角色即切换中心，保留最近 5 个访问栈。
class RelationGraphDialog extends StatefulWidget {
  final WorkbenchStore store;
  final WbWork work;
  final String focusId;
  final VoidCallback onChanged;

  const RelationGraphDialog({
    super.key,
    required this.store,
    required this.work,
    required this.focusId,
    required this.onChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required WorkbenchStore store,
    required WbWork work,
    required String focusId,
    required VoidCallback onChanged,
  }) =>
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => RelationGraphDialog(
            store: store, work: work, focusId: focusId, onChanged: onChanged),
      );

  @override
  State<RelationGraphDialog> createState() => _RelationGraphDialogState();
}

class _RelationGraphDialogState extends State<RelationGraphDialog> {
  static const double _w = 900;
  static const double _h = 700;
  late String _focus;
  final List<String> _stack = [];
  final Set<String> _hiddenTypes = {};
  final TransformationController _trans = TransformationController();

  WbWork get w => widget.work;

  @override
  void initState() {
    super.initState();
    _focus = widget.focusId;
    widget.store.addListener(_onStore);
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    _trans.dispose();
    super.dispose();
  }

  WbEntity? _entity(String id) {
    final e = w.entities[id];
    return (e != null && e.kind == 'character') ? e : null;
  }

  String _name(String id) => _entity(id)?.title ?? '（已删除人物）';

  String _subtitle(String id) {
    final e = _entity(id);
    if (e == null) return '';
    return (e.data['身份'] ?? '').toString();
  }

  bool _dead(String id) {
    final e = _entity(id);
    if (e == null) return false;
    final v = ('${e.data['是否存活']} ${e.data['目前状态']}').toLowerCase();
    return v.contains('死') || v.contains('亡') || v.contains('殁');
  }

  List<CharacterRelation> get _visible => relationsOf(w.relations, _focus)
      .where((r) =>
          !_hiddenTypes.contains(r.type) &&
          (_entity(otherSide(r, _focus)) != null))
      .toList();

  void _go(String id) {
    if (id == _focus || _entity(id) == null) return;
    _stack.add(_focus);
    if (_stack.length > 5) _stack.removeAt(0);
    setState(() => _focus = id);
  }

  void _back() {
    if (_stack.isEmpty) return;
    setState(() => _focus = _stack.removeLast());
  }

  void _snack(String t) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(t), duration: const Duration(seconds: 3)));
  }

  /// 关系写入走统一 ChangeSet 管线（scope='work' 快照，可单条撤销）。
  Future<void> _write(String summary, void Function(List<CharacterRelation>) mutate) =>
      widget.store.applyRelationChange(w, summary, mutate).then((_) {
        widget.onChanged();
        if (mounted) setState(() {});
      });

  Future<void> _editRelation(CharacterRelation? existing) async {
    final chars = w.ofKind('character');
    if (chars.length < 2) {
      _snack('至少需要两个人物卡才能建立关系');
      return;
    }
    var other = existing == null
        ? (chars.firstWhere((e) => e.id != _focus,
            orElse: () => chars.first).id)
        : otherSide(existing, _focus);
    var type = existing?.type ?? kRelationTypes.first;
    var directed = existing?.directed ?? relationDefaultDirected(type);
    final labelC = TextEditingController(text: existing?.label ?? '');
    final noteC = TextEditingController(text: existing?.note ?? '');
    try {
      final data = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? '添加关系' : '编辑关系',
              style: const TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('中心人物：${_name(_focus)}',
                    style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: other,
                  decoration: const InputDecoration(labelText: '对方人物'),
                  items: chars
                      .where((e) => e.id != _focus)
                      .map((e) => DropdownMenuItem(
                          value: e.id,
                          child: Text(e.title,
                              style: const TextStyle(fontSize: 11.5))))
                      .toList(),
                  onChanged: (v) => setLocal(() => other = v ?? other),
                ),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: '关系类型'),
                  items: kRelationTypes
                      .map((t) => DropdownMenuItem(
                          value: t,
                          child: Text(t,
                              style: const TextStyle(fontSize: 11.5))))
                      .toList(),
                  onChanged: (v) => setLocal(() {
                    type = v ?? type;
                    directed = relationDefaultDirected(type);
                  }),
                ),
                TextField(
                    contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: labelC,
                    decoration: const InputDecoration(
                        labelText: '具体称谓（选填，如 师父 / 养父 / 结拜兄弟）')),
                TextField(
                    contextMenuBuilder: ChineseTextMenu.builder(),
                    controller: noteC,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: '备注（选填）')),
                SwitchListTile(
                  dense: true,
                  title: const Text('有向关系（画箭头）',
                      style: TextStyle(fontSize: 11.5)),
                  value: directed,
                  onChanged: (v) => setLocal(() => directed = v),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, <String, dynamic>{
                      'other': other,
                      'type': type,
                      'label': labelC.text.trim(),
                      'note': noteC.text.trim(),
                      'directed': directed,
                    }),
                child: const Text('保存')),
          ],
        )),
      );
      if (data == null || !mounted) return;
      final to = (data['other'] ?? '').toString();
      final rel = existing ??
          CharacterRelation(
              id: 'rel_${DateTime.now().microsecondsSinceEpoch}',
              fromId: _focus,
              toId: to);
      rel.fromId = _focus;
      rel.toId = to;
      rel.type = (data['type'] ?? '其他').toString();
      rel.label = (data['label'] ?? '').toString();
      rel.note = (data['note'] ?? '').toString();
      rel.directed = data['directed'] == true;
      final err = validateRelation(rel, w.relations);
      if (err != null) {
        _snack(err);
        return;
      }
      await _write(
          '${existing == null ? '新增' : '编辑'}关系：${_name(_focus)} →[${rel.type}]→ ${_name(to)}',
          (all) {
            if (existing == null) all.add(rel);
          });
      _snack(existing == null ? '已添加关系' : '已保存关系');
    } finally {
      labelC.dispose();
      noteC.dispose();
    }
  }

  Future<void> _deleteRelation(CharacterRelation r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条关系？', style: TextStyle(fontSize: 15)),
        content: Text('${_name(r.fromId)} →[${r.type}]→ ${_name(r.toId)}'
            '，可在变更历史里撤销。', style: const TextStyle(fontSize: 12)),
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
    await _write('删除关系：${_name(r.fromId)} →[${r.type}]→ ${_name(r.toId)}',
        (all) => all.removeWhere((e) => e.id == r.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rels = _visible;
    final center = Offset(_w / 2, _h / 2);
    final radius = rels.length > 12 ? 275.0 : 235.0;
    final positions = <CharacterRelation, Offset>{};
    for (var i = 0; i < rels.length; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / (rels.isEmpty ? 1 : rels.length);
      positions[rels[i]] = Offset(
          center.dx + radius * math.cos(a), center.dy + radius * math.sin(a));
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 1180,
        height: 720,
        child: Column(children: [
          // 顶部
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: theme.colorScheme.outlineVariant))),
            child: Row(children: [
              Icon(Icons.hub_outlined, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text('人物关系视图 · ${_name(_focus)}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              Text('点击周围角色即以他为中心 · 拖动画布平移 · 滚轮缩放',
                  style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
              const Spacer(),
              TextButton.icon(
                onPressed: _stack.isEmpty ? null : _back,
                icon: const Icon(Icons.arrow_back, size: 14),
                label: const Text('上一个人物', style: TextStyle(fontSize: 11.5)),
              ),
              IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: '返回人物卡'),
            ]),
          ),
          Expanded(
            child: Row(children: [
              Expanded(
                child: Column(children: [
                  // 图例
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: kRelationStyles
                          .map((st) => Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: FilterChip(
                                  label: Text(st.type,
                                      style: const TextStyle(fontSize: 10)),
                                  selected: !_hiddenTypes.contains(st.type),
                                  selectedColor: st.color.withValues(alpha: 0.18),
                                  onSelected: (_) => setState(() {
                                    if (_hiddenTypes.contains(st.type)) {
                                      _hiddenTypes.remove(st.type);
                                    } else {
                                      _hiddenTypes.add(st.type);
                                    }
                                  }),
                                  avatar: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                          color: st.color,
                                          shape: BoxShape.circle)),
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  Expanded(
                    child: InteractiveViewer(
                      transformationController: _trans,
                      minScale: 0.45,
                      maxScale: 2.4,
                      constrained: false,
                      child: SizedBox(
                        width: _w,
                        height: _h,
                        child: Stack(children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _RelationPainter(
                                center: center,
                                relations: rels,
                                positions: positions,
                                focusId: _focus,
                              ),
                            ),
                          ),
                          // 中心节点
                          Positioned(
                            left: center.dx - 70,
                            top: center.dy - 30,
                            child: _node(theme, _name(_focus), _subtitle(_focus),
                                isCenter: true, dead: _dead(_focus), onTap: null),
                          ),
                          // 周围节点
                          for (final r in rels)
                            Positioned(
                              left: positions[r]!.dx - 62,
                              top: positions[r]!.dy - 26,
                              child: _node(theme, _name(otherSide(r, _focus)),
                                  _subtitle(otherSide(r, _focus)),
                                  dead: _dead(otherSide(r, _focus)),
                                  onTap: () => _go(otherSide(r, _focus))),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ]),
              ),
              // 右侧关系列表
              Container(
                width: 300,
                decoration: BoxDecoration(
                    border: Border(
                        left: BorderSide(color: theme.colorScheme.outlineVariant))),
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(children: [
                      const Expanded(
                          child: Text('关系列表',
                              style: TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w700))),
                      FilledButton.icon(
                        onPressed: () => _editRelation(null),
                        icon: const Icon(Icons.add, size: 14),
                        label: const Text('添加关系',
                            style: TextStyle(fontSize: 11)),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: relationsOf(w.relations, _focus).isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('还没有关系\n点「添加关系」建立第一条',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12)),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                            itemCount: relationsOf(w.relations, _focus).length,
                            itemBuilder: (_, i) {
                              final r = relationsOf(w.relations, _focus)[i];
                              final st = styleOfRelation(r.type);
                              return Card(
                                margin: const EdgeInsets.only(bottom: 6),
                                child: ListTile(
                                  dense: true,
                                  leading: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                          color: st.color,
                                          shape: BoxShape.circle)),
                                  title: Text(
                                      '${r.type}${r.label.isEmpty ? '' : ' · ${r.label}'}'
                                      '${r.directed ? ' →' : ' ↔'} ${_name(otherSide(r, _focus))}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5)),
                                  subtitle: r.note.isEmpty
                                      ? null
                                      : Text(r.note,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10.5)),
                                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                    IconButton(
                                        onPressed: () => _editRelation(r),
                                        icon: const Icon(Icons.edit_outlined, size: 15),
                                        tooltip: '编辑'),
                                    IconButton(
                                        onPressed: () => _deleteRelation(r),
                                        icon: const Icon(Icons.delete_outline, size: 15),
                                        tooltip: '删除'),
                                  ]),
                                ),
                              );
                            },
                          ),
                  ),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _node(ThemeData theme, String name, String subtitle,
      {required bool dead, bool isCenter = false, VoidCallback? onTap}) {
    final c = isCenter ? theme.colorScheme.primary : theme.colorScheme.onSurface;
    return GestureDetector(
      onTap: onTap,
      child: Tooltip(
        message: onTap == null ? name : '点一下以「$name」为中心展开关系',
        child: Container(
          width: isCenter ? 140 : 124,
          height: isCenter ? 60 : 52,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: dead
                ? theme.colorScheme.surfaceContainerHighest
                : theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: isCenter ? c : c.withValues(alpha: 0.45),
                width: isCenter ? 2 : 1),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: isCenter ? 13 : 11.5,
                    fontWeight: FontWeight.w700,
                    color: dead ? theme.colorScheme.onSurfaceVariant : null)),
            if (subtitle.isNotEmpty)
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10,
                      color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

/// 连线：二次贝塞尔曲线（弯曲避开中心）、类型颜色/线型、有向箭头、中点关系名标签。
class _RelationPainter extends CustomPainter {
  final Offset center;
  final List<CharacterRelation> relations;
  final Map<CharacterRelation, Offset> positions;
  final String focusId;

  const _RelationPainter({
    required this.center,
    required this.relations,
    required this.positions,
    required this.focusId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < relations.length; i++) {
      final r = relations[i];
      final p = positions[r]!;
      final st = styleOfRelation(r.type);
      final paint = Paint()
        ..color = st.color
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      final mid = Offset((center.dx + p.dx) / 2, (center.dy + p.dy) / 2);
      final dx = p.dx - center.dx, dy = p.dy - center.dy;
      final len = math.sqrt(dx * dx + dy * dy);
      final bend = (i % 3 - 1) * 22.0;
      final ctrl = Offset(
          mid.dx - dy / (len == 0 ? 1 : len) * bend,
          mid.dy + dx / (len == 0 ? 1 : len) * bend);
      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, p.dx, p.dy);
      if (st.dashed || st.dotted) {
        _drawDashed(canvas, path, paint, dotted: st.dotted);
      } else {
        canvas.drawPath(path, paint);
      }
      if (r.directed) _arrow(canvas, p, ctrl, paint);
      // 关系名标签（带底色圆角）
      final label = r.label.isEmpty ? r.type : r.label;
      final tp = TextPainter(
          text: TextSpan(
              text: label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF212121))),
          textDirection: TextDirection.ltr)
        ..layout();
      final lp = Offset(ctrl.dx - tp.width / 2, ctrl.dy - tp.height / 2);
      final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(lp.dx - 5, lp.dy - 3, tp.width + 10, tp.height + 6),
          const Radius.circular(6));
      canvas.drawRRect(rect, Paint()..color = const Color(0xF8FFFFFF));
      canvas.drawRRect(
          rect,
          Paint()
            ..color = st.color.withValues(alpha: 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1);
      tp.paint(canvas, lp);
    }
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint, {bool dotted = false}) {
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      final dash = dotted ? 3.0 : 9.0;
      final gap = dotted ? 4.0 : 6.0;
      while (d < m.length) {
        final e = (d + dash).clamp(0.0, m.length);
        canvas.drawPath(m.extractPath(d, e), paint);
        d += dash + gap;
      }
    }
  }

  void _arrow(Canvas canvas, Offset tip, Offset ctrl, Paint paint) {
    final a = math.atan2(tip.dy - ctrl.dy, tip.dx - ctrl.dx);
    const size = 11.0;
    final p1 = Offset(tip.dx - size * math.cos(a - 0.4),
        tip.dy - size * math.sin(a - 0.4));
    final p2 = Offset(tip.dx - size * math.cos(a + 0.4),
        tip.dy - size * math.sin(a + 0.4));
    canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..close(),
        paint..style = PaintingStyle.fill);
    paint.style = PaintingStyle.stroke;
  }

  @override
  // 关系对象是原地修改的（改类型 / 称谓后旧 painter 持有的还是同一批对象），
  // 只比较 length / focusId 会漏判导致连线不重画，这里统一在重建时重绘。
  bool shouldRepaint(covariant _RelationPainter old) => true;
}
