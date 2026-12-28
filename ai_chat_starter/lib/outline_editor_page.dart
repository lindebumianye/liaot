import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'outline_store.dart';

/// 大纲编辑器页面
class OutlineEditorPage extends StatefulWidget {
  final Outline? outline;

  const OutlineEditorPage({
    super.key,
    this.outline,
  });

  @override
  State<OutlineEditorPage> createState() => _OutlineEditorPageState();
}

class _OutlineEditorPageState extends State<OutlineEditorPage> {
  final _formKey = GlobalKey<FormState>();
  
  // 大纲信息
  late TextEditingController _titleController;
  late TextEditingController _userNotesController;
  int _totalWordCount = 2000;
  
  // 章节列表
  late List<OutlineSection> _sections;
  final _sectionTitles = TextEditingController();
  final _sectionWordCount = TextEditingController();
  
  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.outline?.title ?? '');
    _userNotesController = TextEditingController(text: widget.outline?.userNotes ?? '');
    _totalWordCount = widget.outline?.totalWordCount ?? 2000;
    
    if (widget.outline != null) {
      _sections = List.from(widget.outline!.sections);
      _sectionTitles.clear();
      _sectionWordCount.clear();
    } else {
      _sections = [];
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _userNotesController.dispose();
    _sectionTitles.dispose();
    _sectionWordCount.dispose();
    super.dispose();
  }

  void _updateTotalWordCount() {
    int total = 0;
    for (var section in _sections) {
      total += section.wordCount;
    }
    setState(() {
      _totalWordCount = total;
    });
  }

  void _addSection() {
    final title = _sectionTitles.text.trim();
    final wordCount = int.tryParse(_sectionWordCount.text.trim()) ?? 500;
    
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入章节标题')),
      );
      return;
    }
    
    setState(() {
      _sections.add(OutlineSection.create(
        title: title,
        wordCount: wordCount,
      ));
      _updateTotalWordCount();
    });
    
    _sectionTitles.clear();
    _sectionWordCount.clear();
  }

  void _removeSection(int index) {
    setState(() {
      _sections.removeAt(index);
      _updateTotalWordCount();
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    
    if (widget.outline == null) {
      // 创建新大纲
      final outline = await OutlineStore().createOutline(
        title: _titleController.text.trim(),
        sections: _sections,
        totalWordCount: _totalWordCount,
      );
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('大纲已创建：${outline.title}'),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      // 更新现有大纲：先选中，否则 updateCurrentOutline 会因 currentOutline 为空直接返回
      final store = OutlineStore();
      store.setCurrentOutline(widget.outline!);
      await store.updateCurrentOutline(
        title: _titleController.text.trim(),
        sections: _sections,
        totalWordCount: _totalWordCount,
        userNotes: _userNotesController.text.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('大纲已更新'),
          backgroundColor: Colors.blue,
        ),
      );
    }
    
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.outline != null ? '编辑大纲' : '创建大纲',
        ),
        actions: [
          TextButton(
            onPressed: _save,
            child: Text(
              widget.outline != null ? '保存' : '创建',
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 大纲标题
              TextFormField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: '大纲标题',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.title),
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return '请输入大纲标题';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              
              // 总字数
              Row(
                children: [
                  const Icon(Icons.text_fields),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Slider(
                      value: _totalWordCount.toDouble(),
                      min: 1000,
                      max: 10000,
                      divisions: 20,
                      label: '$_totalWordCount 字',
                      onChanged: (value) {
                        setState(() {
                          _totalWordCount = value.round();
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text('总字数：$_totalWordCount 字'),
                ],
              ),
              const SizedBox(height: 16),
              
              // 章节列表
              const Text(
                '章节列表',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              
              if (_sections.isEmpty)
                const Center(
                  child: Text(
                    '暂无章节，请添加章节',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else
                ..._sections.asMap().entries.map((entry) {
                  final index = entry.key;
                  final section = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      child: ListTile(
                        leading: const Icon(Icons.book),
                        title: Text('${index + 1}. ${section.title}'),
                        subtitle: Text('字数：${section.wordCount}字'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          onPressed: () => _removeSection(index),
                        ),
                      ),
                    ),
                  );
                }),
              
              const SizedBox(height: 16),
              
              // 添加新章节
              Row(
                children: [
                  Expanded(
                    child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                      controller: _sectionTitles,
                      decoration: const InputDecoration(
                        labelText: '章节标题',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.add),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
                      controller: _sectionWordCount,
                      decoration: const InputDecoration(
                        labelText: '字数',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.text_fields),
                      ),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 16),
                  ElevatedButton.icon(
                    onPressed: _addSection,
                    icon: const Icon(Icons.add),
                    label: const Text('添加'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              
              // 用户备注
              TextFormField(
                controller: _userNotesController,
                decoration: const InputDecoration(
                  labelText: '备注说明（可选）',
                  border: OutlineInputBorder(),
                  hintText: '在此处添加大纲相关的说明...',
                ),
                maxLines: 3,
              ),
              const SizedBox(height: 16),
              
              // 大纲预览
              const Text(
                '大纲预览',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              _buildOutlinePreview(),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOutlinePreview() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _titleController.text.isEmpty ? '大纲标题' : _titleController.text,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text('总字数：$_totalWordCount 字'),
            const SizedBox(height: 8),
            if (_sections.isNotEmpty)
              ..._sections.map((section) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('  - ${section.title} (${section.wordCount}字)'),
              ))
            else
              const Text('  暂无章节'),
          ],
        ),
      ),
    );
  }
}
