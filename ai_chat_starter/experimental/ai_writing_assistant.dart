import 'package:flutter/material.dart';
import 'package:ai_chat_starter/writing_store.dart';

/// AI 动作类
class AIAction {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback action;

  AIAction({
    required this.icon,
    required this.label,
    required this.description,
    required this.action,
  });
}

/// AI 写作辅助页面
class AIWritingAssistantPage extends StatefulWidget {
  const AIWritingAssistantPage({super.key});

  @override
  State<AIWritingAssistantPage> createState() => _AIWritingAssistantPageState();
}

class _AIWritingAssistantPageState extends State<AIWritingAssistantPage> {
  final TextEditingController _promptController = TextEditingController();
  String _currentAction = '续写';
  
  // AI 功能选项
  late final List<AIAction> _actions;

  @override
  void initState() {
    super.initState();
    _actions = [
      AIAction(
        icon: Icons.auto_awesome,
        label: '续写',
        description: '根据当前内容继续写作',
        action: () async {
          await _continueWriting();
        },
      ),
      AIAction(
        icon: Icons.format_align_left,
        label: '润色',
        description: '优化语言表达，使文字更优美',
        action: () async {
          await _polish();
        },
      ),
      AIAction(
        icon: Icons.refresh,
        label: '重写',
        description: '重新生成段落或章节',
        action: () async {
          await _rewrite();
        },
      ),
      AIAction(
        icon: Icons.lightbulb,
        label: '灵感',
        description: '提供写作灵感和建议',
        action: () async {
          await _provideInspiration();
        },
      ),
      AIAction(
        icon: Icons.checklist,
        label: '检查',
        description: '检查语法和逻辑错误',
        action: () async {
          await _checkContent();
        },
      ),
    ];
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 写作助手'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 功能选择
            Text(
              '选择 AI 功能:',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _actions.map((action) {
                final isSelected = _currentAction == action.label;
                return ChoiceChip(
                  label: Row(
                    children: [
                      Icon(
                        action.icon,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Text(action.label),
                    ],
                  ),
                  selected: isSelected,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() {
                        _currentAction = action.label;
                      });
                    }
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            
            // 功能说明
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _getActionDescription(),
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 提示输入
            TextField(
              controller: _promptController,
              decoration: InputDecoration(
                labelText: '输入提示（可选）',
                border: OutlineInputBorder(),
                hintText: '例如：继续上一章的内容，或者修改第一段...',
                prefixIcon: Icon(Icons.chat),
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 16),
            
            // 执行按钮
            Center(
              child: ElevatedButton.icon(
                onPressed: _executeAction,
                icon: Icon(Icons.auto_awesome),
                label: Text('执行 ${_currentAction}'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(200, 50),
                ),
              ),
            ),
            const SizedBox(height: 24),
            
            // 使用说明
            const Text(
              '使用说明:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '续写',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text('根据当前章节内容，AI 自动生成后续内容'),
                    const SizedBox(height: 8),
                    Divider(),
                    Text(
                      '润色',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text('优化语言表达，使文字更加优美流畅'),
                    const SizedBox(height: 8),
                    Divider(),
                    Text(
                      '重写',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text('重新生成段落或章节，提供新的表达方式'),
                    const SizedBox(height: 8),
                    Divider(),
                    Text(
                      '灵感',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text('提供写作灵感、情节建议和角色发展建议'),
                    const SizedBox(height: 8),
                    Divider(),
                    Text(
                      '检查',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text('检查语法错误、逻辑问题和拼写错误'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  String _getActionDescription() {
    switch (_currentAction) {
      case '续写':
        return '根据当前章节内容，AI 自动生成后续内容，帮助快速推进剧情。';
      case '润色':
        return '优化语言表达，使文字更加优美流畅，提升文章质量。';
      case '重写':
        return '重新生成段落或章节，提供新的表达方式和视角。';
      case '灵感':
        return '提供写作灵感、情节建议和角色发展建议，解决写作瓶颈。';
      case '检查':
        return '检查语法错误、逻辑问题和拼写错误，提升文章质量。';
      default:
        return '选择 AI 功能后，输入提示并点击执行按钮。';
    }
  }
  
  // TODO: 实现具体的 AI 功能
  Future<void> _continueWriting() async {
    // TODO: 调用 AI API 续写
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('续写功能待实现')),
    );
  }

  Future<void> _polish() async {
    // TODO: 调用 AI API 润色
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('润色功能待实现')),
    );
  }

  Future<void> _rewrite() async {
    // TODO: 调用 AI API 重写
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('重写功能待实现')),
    );
  }

  Future<void> _provideInspiration() async {
    // TODO: 调用 AI API 提供灵感
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('灵感功能待实现')),
    );
  }

  Future<void> _checkContent() async {
    // TODO: 调用 AI API 检查内容
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('检查功能待实现')),
    );
  }

  void _executeAction() {
    if (_promptController.text.isNotEmpty) {
      _promptController.clear();
    }
    
    // 执行对应的功能
    switch (_currentAction) {
      case '续写':
        _continueWriting();
        break;
      case '润色':
        _polish();
        break;
      case '重写':
        _rewrite();
        break;
      case '灵感':
        _provideInspiration();
        break;
      case '检查':
        _checkContent();
        break;
    }
  }
}
