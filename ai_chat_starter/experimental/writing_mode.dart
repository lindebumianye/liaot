import 'package:flutter/material.dart';
import 'package:ai_chat_starter/outline_page.dart';
import 'package:ai_chat_starter/outline_editor_page.dart';
import 'package:ai_chat_starter/chapter_page.dart';
import 'package:ai_chat_starter/sidebar_ui.dart';
import 'package:ai_chat_starter/ui_components.dart';

/// 写作模式主界面
class WritingMode extends StatefulWidget {
  const WritingMode({super.key});

  @override
  State<WritingMode> createState() => _WritingModeState();
}

class _WritingModeState extends State<WritingMode> {
  int _currentSection = 0;
  String _currentMode = 'outline'; // 'outline' or 'chapter'
  
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('✍️ 写作模式'),
        actions: [
          IconButton(
            icon: const Icon(Icons.chat),
            onPressed: () {
              // TODO: 切换到聊天模式
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('聊天模式待实现')),
              );
            },
            tooltip: '聊天模式',
          ),
        ],
      ),
      body: Row(
        children: [
          // 侧栏
          WritingSidebar(isWritingMode: true),
          
          // 主内容区
          Expanded(
            child: _currentMode == 'outline'
                ? _buildOutlineContent()
                : _buildChapterContent(),
          ),
        ],
      ),
    );
  }
  
  Widget _buildOutlineContent() {
    return OutlinePage();
  }
  
  Widget _buildChapterContent() {
    return ChapterPage();
  }
}

/// 大纲和章节切换页面
class OutlineAndChapterPage extends StatefulWidget {
  const OutlineAndChapterPage({super.key});

  @override
  State<OutlineAndChapterPage> createState() => _OutlineAndChapterPageState();
}

class _OutlineAndChapterPageState extends State<OutlineAndChapterPage> {
  bool _showOutline = true;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _showOutline ? '大纲管理' : '章节管理',
        ),
        actions: [
          IconButton(
            icon: Icon(_showOutline ? Icons.book_outlined : Icons.book),
            onPressed: () {
              setState(() {
                _showOutline = !_showOutline;
              });
            },
          ),
        ],
      ),
      body: _showOutline
          ? const OutlinePage()
          : const ChapterPage(),
    );
  }
}
