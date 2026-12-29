import 'package:flutter/material.dart';

/// 人物关系模型与固定类型表（M4）。
/// 本文件不依赖任何 workbench 其它文件，供 entities.dart / store / 视图共用，避免类型循环。

class CharacterRelation {
  final String id;
  String fromId;
  String toId;
  String type; // 固定 8 类之一
  String label; // 具体称谓，可空
  String note;
  bool directed; // 有向（师徒/上下级）或双向
  String createdAt;

  CharacterRelation({
    required this.id,
    required this.fromId,
    required this.toId,
    this.type = '其他',
    this.label = '',
    this.note = '',
    this.directed = false,
    String? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().toIso8601String();

  Map<String, dynamic> toJson() => {
        'id': id,
        'fromId': fromId,
        'toId': toId,
        'type': type,
        'label': label,
        'note': note,
        'directed': directed,
        'createdAt': createdAt,
      };

  factory CharacterRelation.fromJson(Map<String, dynamic> j) =>
      CharacterRelation(
        id: (j['id'] ?? '').toString(),
        fromId: (j['fromId'] ?? '').toString(),
        toId: (j['toId'] ?? '').toString(),
        type: (j['type'] ?? '其他').toString(),
        label: (j['label'] ?? '').toString(),
        note: (j['note'] ?? '').toString(),
        directed: j['directed'] == true,
        createdAt: (j['createdAt'] ?? '').toString(),
      );

  static List<CharacterRelation> listFrom(dynamic raw) => (raw is List)
      ? raw
          .whereType<Map>()
          .map((e) =>
              CharacterRelation.fromJson(Map<String, dynamic>.from(e)))
          .toList()
      : <CharacterRelation>[];

  static List<Map<String, dynamic>> listToJson(List<CharacterRelation> l) =>
      l.map((e) => e.toJson()).toList();
}

/// 固定 8 类 + 颜色/线型/默认方向，保证图例与连线稳定映射。
class RelationTypeStyle {
  final String type;
  final Color color;
  final bool dashed;
  final bool dotted;
  final bool defaultDirected;

  const RelationTypeStyle(this.type, this.color,
      {this.dashed = false,
      this.dotted = false,
      this.defaultDirected = false});
}

const List<String> kRelationTypes = [
  '师徒',
  '亲属',
  '朋友/盟友',
  '敌对/仇敌',
  '恋人/道侣',
  '上下级/主仆',
  '同门',
  '其他',
];

const List<RelationTypeStyle> kRelationStyles = [
  RelationTypeStyle('师徒', Color(0xFF7C4DFF), defaultDirected: true),
  RelationTypeStyle('亲属', Color(0xFF26A69A)),
  RelationTypeStyle('朋友/盟友', Color(0xFF42A5F5)),
  RelationTypeStyle('敌对/仇敌', Color(0xFFEF5350), dashed: true),
  RelationTypeStyle('恋人/道侣', Color(0xFFEC407A)),
  RelationTypeStyle('上下级/主仆', Color(0xFF8D6E63), defaultDirected: true),
  RelationTypeStyle('同门', Color(0xFF9CCC65), dotted: true),
  RelationTypeStyle('其他', Color(0xFF78909C), dotted: true),
];

RelationTypeStyle styleOfRelation(String type) =>
    kRelationStyles.firstWhere(
      (e) => e.type == type,
      orElse: () => kRelationStyles.last,
    );

bool relationDefaultDirected(String type) =>
    styleOfRelation(type).defaultDirected;

/// 关系规则：禁止自环、禁止同对同类型重复。
String? validateRelation(CharacterRelation r, List<CharacterRelation> all) {
  if (r.fromId.isEmpty || r.toId.isEmpty) return '请选择两个人物';
  if (r.fromId == r.toId) return '不能和自己建立关系';
  if (!kRelationTypes.contains(r.type)) return '关系类型不在列表里';
  final dup = all.any((e) =>
      e.id != r.id &&
      ((e.fromId == r.fromId && e.toId == r.toId) ||
          (e.fromId == r.toId && e.toId == r.fromId)) &&
      e.type == r.type);
  if (dup) return '这两人已有同类关系';
  return null;
}

/// 与某人直接相关的一级关系（无向看待：from 或 to 命中都算）。
List<CharacterRelation> relationsOf(List<CharacterRelation> all, String id) =>
    all.where((e) => e.fromId == id || e.toId == id).toList();

String otherSide(CharacterRelation r, String focusId) =>
    r.fromId == focusId ? r.toId : r.fromId;
