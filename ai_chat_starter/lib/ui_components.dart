import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'outline_store.dart';
import 'writing_store.dart';

/// 侧栏项数据类
class SidebarItem {
  final String icon;
  final String label;
  final IconData iconData;
  final VoidCallback? onTap;

  SidebarItem({
    required this.icon,
    required this.label,
    required this.iconData,
    this.onTap,
  });
}

/// 大纲列表项 Widget
class OutlineListItem extends StatelessWidget {
  final Outline outline;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool isSelected;

  const OutlineListItem({
    super.key,
    required this.outline,
    this.onTap,
    this.onEdit,
    this.onDelete,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final statusColor = _getStatusColor(outline.status);
    
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: statusColor.withOpacity(0.1),
        child: Icon(
          isSelected ? Icons.star : Icons.book,
          color: statusColor,
        ),
      ),
      title: Text(
        outline.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '章节数：${outline.sections.length}',
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[600],
            ),
          ),
          Text(
            '总字数：${outline.totalWordCount}字',
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[600],
            ),
          ),
        ],
      ),
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          if (value == 'edit') onEdit?.call();
          if (value == 'delete') onDelete?.call();
        },
        itemBuilder: (context) => [
          const PopupMenuItem(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit),
                SizedBox(width: 8),
                Text('编辑'),
              ],
            ),
          ),
          const PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete, color: Colors.red),
                SizedBox(width: 8),
                Text('删除', style: TextStyle(color: Colors.red)),
              ],
            ),
          ),
        ],
      ),
      onTap: onTap,
    );
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'draft':
        return Colors.grey;
      case 'in_progress':
        return Colors.orange;
      case 'completed':
        return Colors.green;
      default:
        return Colors.blue;
    }
  }
}

/// 章节列表项 Widget
class ChapterListItem extends StatelessWidget {
  final ChapterContent content;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool isSelected;

  const ChapterListItem({
    super.key,
    required this.content,
    this.onTap,
    this.onEdit,
    this.onDelete,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final progress = content.wordCount.toDouble() / 
                     content.targetWordCount.clamp(1, content.targetWordCount).toDouble();
    
    return Card(
      margin: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: progress >= 1 ? Colors.green : Colors.orange,
          child: Icon(
            isSelected ? Icons.star : Icons.edit_note,
            color: Colors.white,
          ),
        ),
        title: Text(
          content.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              content.sectionTitle,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[600],
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 4,
              ),
            ),
            Text(
              '${content.wordCount}/${content.targetWordCount}字',
              style: TextStyle(
                fontSize: 12,
                color: progress >= 1 ? Colors.green : Colors.orange,
              ),
            ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit') onEdit?.call();
            if (value == 'delete') onDelete?.call();
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'edit',
              child: Row(
                children: [
                  Icon(Icons.edit),
                  SizedBox(width: 8),
                  Text('编辑'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  Icon(Icons.delete, color: Colors.red),
                  SizedBox(width: 8),
                  Text('删除', style: TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

/// 大纲编辑器 Widget
class OutlineEditor extends StatefulWidget {
  final Outline? outline;

  const OutlineEditor({
    super.key,
    this.outline,
  });

  @override
  State<OutlineEditor> createState() => _OutlineEditorState();
}

class _OutlineEditorState extends State<OutlineEditor> {
  final _titleController = TextEditingController();
  final _sectionsController = TextEditingController();
  int _totalWordCount = 2000;

  @override
  void initState() {
    super.initState();
    if (widget.outline != null) {
      _titleController.text = widget.outline!.title;
      _sectionsController.text = 
        widget.outline!.sections
            .map((s) => '${s.title} (${s.wordCount}字)')
            .join('\n');
      _totalWordCount = widget.outline!.totalWordCount;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _sectionsController.dispose();
    super.dispose();
  }

  void _save() {
    // TODO: 实现保存逻辑
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('保存功能待实现')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: _titleController,
          decoration: InputDecoration(
            labelText: '大纲标题',
            border: OutlineInputBorder(),
          ),
        ),
        SizedBox(height: 16),
        TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          controller: _sectionsController,
          decoration: InputDecoration(
            labelText: '章节列表（每行一个章节，格式：标题 (字数)）',
            border: OutlineInputBorder(),
            hintText: '第一章 (1000 字)\n第二章 (1000 字)',
          ),
          maxLines: 5,
        ),
        SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: _totalWordCount.toDouble(),
                min: 1000,
                max: 10000,
                divisions: 20,
                label: '${_totalWordCount}字',
                onChanged: (value) {
                  setState(() {
                    _totalWordCount = value.round();
                  });
                },
              ),
            ),
            Text('总字数：$_totalWordCount 字'),
          ],
        ),
        SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: _save,
          icon: Icon(Icons.save),
          label: Text('保存'),
        ),
      ],
    );
  }
}

/// 写作设置 Widget
class WritingSettings extends StatefulWidget {
  const WritingSettings({super.key});

  @override
  State<WritingSettings> createState() => _WritingSettingsState();
}

class _WritingSettingsState extends State<WritingSettings> {
  String _savePath = 'D:/文档/写作/';
  String _fileFormat = '.txt';
  int _wordCount = 500;
  bool _aiSuggestion = true;
  bool _autoSave = true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('保存设置', style: TextStyle(fontWeight: FontWeight.bold)),
        SizedBox(height: 16),
        TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
          decoration: InputDecoration(
            labelText: '默认保存路径',
            border: OutlineInputBorder(),
          ),
          controller: TextEditingController(text: _savePath),
        ),
        SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _fileFormat,
          items: ['.txt', '.md', '.docx'].map((format) {
            return DropdownMenuItem(
              value: format,
              child: Text('$format 格式'),
            );
          }).toList(),
          onChanged: (value) {
            setState(() {
              _fileFormat = value!;
            });
          },
        ),
        SizedBox(height: 16),
        Text('写作参数', style: TextStyle(fontWeight: FontWeight.bold)),
        SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: _wordCount.toDouble(),
                min: 200,
                max: 2000,
                divisions: 18,
                label: '$_wordCount 字',
                onChanged: (value) {
                  setState(() {
                    _wordCount = value.round();
                  });
                },
              ),
            ),
            Text('每节字数'),
          ],
        ),
        SizedBox(height: 16),
        CheckboxListTile(
          title: Text('AI 生成前提供灵感建议'),
          value: _aiSuggestion,
          onChanged: (value) {
            setState(() {
              _aiSuggestion = value ?? false;
            });
          },
        ),
        CheckboxListTile(
          title: Text('自动保存'),
          value: _autoSave,
          onChanged: (value) {
            setState(() {
              _autoSave = value ?? false;
            });
          },
        ),
      ],
    );
  }
}
