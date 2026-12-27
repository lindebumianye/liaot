import 'package:flutter/material.dart';
import 'package:ai_chat_starter/outline_store.dart';

/// AI 大纲生成页面
class AIOutlineGeneratorPage extends StatefulWidget {
  const AIOutlineGeneratorPage({super.key});

  @override
  State<AIOutlineGeneratorPage> createState() => _AIOutlineGeneratorPageState();
}

class _AIOutlineGeneratorPageState extends State<AIOutlineGeneratorPage> {
  final TextEditingController _ideaController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _totalWordCountController = TextEditingController();
  
  String _ideaText = '';
  bool _isGenerating = false;
  String _generatedOutline = '';
  
  // 预设模板
  final List<Map<String, dynamic>> _templates = [
    {
      'title': '第一章 - 序章',
      'wordCount': 1000,
      'content': '故事背景介绍，主角登场...',
    },
    {
      'title': '第二章 - 发展',
      'wordCount': 1500,
      'content': '情节发展，冲突引入...',
    },
    {
      'title': '第三章 - 高潮',
      'wordCount': 2000,
      'content': '故事高潮，矛盾爆发...',
    },
    {
      'title': '第四章 - 结局',
      'wordCount': 1500,
      'content': '故事结局，问题解决...',
    },
  ];

  @override
  void dispose() {
    _ideaController.dispose();
    _titleController.dispose();
    _totalWordCountController.dispose();
    super.dispose();
  }

  Future<void> _generateOutline() async {
    if (_ideaText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入你的想法')),
      );
      return;
    }

    setState(() {
      _isGenerating = true;
    });

    // TODO: 调用 AI 生成大纲
    // 这里应该调用 LLM API 生成大纲
    
    // 模拟生成过程
    await Future.delayed(const Duration(seconds: 2));
    
    final totalWordCount = int.tryParse(_totalWordCountController.text) ?? 2000;
    final title = _titleController.text.isEmpty 
        ? _ideaText.substring(0, (_ideaText.length ~/ 3).clamp(1, 50))
        : _titleController.text;
    
    final sections = _templates.map((template) {
      return OutlineSection(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: template['title'] as String,
        wordCount: template['wordCount'] as int,
      );
    }).toList();
    
    final generatedSections = sections.map((section) {
      return OutlineSection(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: section.title,
        wordCount: section.wordCount,
        content: section.content,
      );
    }).toList();
    
    final total = generatedSections.fold<int>(0, (sum, section) => sum + section.wordCount);
    
    setState(() {
      _generatedOutline = '''
大纲标题：$title
总字数：$total 字

章节结构:
${generatedSections.map((s) => '  - ${s.title} (${s.wordCount}字)').join('\n')}
''';
      _isGenerating = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('大纲已生成')),
    );
  }

  void _useTemplate(int index) {
    final template = _templates[index];
    _titleController.text = template['title'] as String;
    _totalWordCountController.text = template['wordCount'].toString();
    
    setState(() {
      _ideaText = _ideaText.isEmpty ? '根据模板生成大纲' : _ideaText;
    });
  }

  Future<void> _saveOutline() async {
    final outline = await OutlineStore().createOutline(
      title: _titleController.text,
      sections: _generatedOutline
          .split('\n')
          .where((line) => line.contains('-'))
          .map((line) {
            final match = RegExp(r'  - ([^(\s]+)\s*\((\d+) 字\)').firstMatch(line);
            if (match != null) {
              return OutlineSection.create(
                title: match.group(1) ?? '',
                wordCount: int.tryParse(match.group(2) ?? '500') ?? 500,
              );
            }
            return OutlineSection.create(title: '未知章节', wordCount: 500);
          }).toList(),
      totalWordCount: int.tryParse(_totalWordCountController.text) ?? 2000,
    );
    
    setState(() {
      _ideaText = '';
      _titleController.clear();
      _totalWordCountController.clear();
      _generatedOutline = '';
    });
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('大纲已创建：${outline.title}'),
        backgroundColor: Colors.green,
      ),
    );
    
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 大纲生成'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 输入想法
            TextField(
              controller: _ideaController,
              decoration: const InputDecoration(
                labelText: '输入你的想法（例如：写一个关于时间旅行的故事）',
                border: OutlineInputBorder(),
                hintText: '在这里输入你的故事想法...',
                prefixIcon: Icon(Icons.lightbulb),
              ),
              maxLines: 4,
            ),
            const SizedBox(height: 16),
            
            // 使用模板
            Text(
              '或使用模板:',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _templates.asMap().entries.map((entry) {
                final index = entry.key;
                return ChoiceChip(
                  label: Text(_templates[index]['title'] as String),
                  selected: index == 0,
                  onSelected: (selected) {
                    if (!selected) {
                      _useTemplate(index);
                    }
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            
            // 大纲标题
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: '大纲标题',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.title),
              ),
            ),
            const SizedBox(height: 16),
            
            // 总字数
            Row(
              children: [
                const Icon(Icons.text_fields),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _totalWordCountController,
                    decoration: const InputDecoration(
                      labelText: '总字数（字）',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.text_fields),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Slider(
                    value: ((_totalWordCountController.text.isNotEmpty ?
                            (int.tryParse(_totalWordCountController.text) ?? 1500).toDouble()
                            : 1500.0)),
                    min: 1000,
                    max: 10000,
                    divisions: 20,
                    label: '字数',
                    onChanged: (value) {
                      _totalWordCountController.text = value.round().toString();
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            
            // AI 生成按钮
            if (_isGenerating)
              const Center(
                child: CircularProgressIndicator(),
              )
            else
              Center(
                child: ElevatedButton.icon(
                  onPressed: _generateOutline,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('AI 生成大纲'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(200, 50),
                  ),
                ),
              ),
            const SizedBox(height: 24),
            
            // 生成结果
            if (_generatedOutline.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '生成的大纲:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Text(_generatedOutline),
                      const SizedBox(height: 16),
                      Center(
                        child: ElevatedButton.icon(
                          onPressed: _saveOutline,
                          icon: const Icon(Icons.save),
                          label: const Text('保存大纲'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 24),
            
            // 说明
            const Text(
              '使用说明:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              '1. 输入你的故事想法\n'
              '2. 点击"AI 生成大纲"按钮\n'
              '3. 预览生成的大纲\n'
              '4. 确认无误后点击"保存大纲"',
            ),
          ],
        ),
      ),
    );
  }
}
