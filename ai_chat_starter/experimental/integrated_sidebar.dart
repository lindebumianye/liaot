import 'package:flutter/material.dart';
import 'package:ai_chat_starter/work.dart';
import 'package:ai_chat_starter/work_selector.dart';
import 'package:ai_chat_starter/outline_page.dart';
import 'package:ai_chat_starter/chapter_page.dart';
import 'package:ai_chat_starter/work_store.dart';
import 'package:ai_chat_starter/ui_components.dart';

/// 集成作品选择器的侧边栏
class IntegratedSidebar extends StatefulWidget {
  final Function(Work)? onWorkSelected;
  
  const IntegratedSidebar({
    super.key,
    this.onWorkSelected,
  });

  @override
  State<IntegratedSidebar> createState() => _IntegratedSidebarState();
}

class _IntegratedSidebarState extends State<IntegratedSidebar> {
  final WorkStore _store = WorkStore();
  Work? _currentWork;
  String _selectedMode = 'outline';  // 'outline' or 'chapter'
  
  @override
  void initState() {
    super.initState();
    _loadCurrentWork();
  }
  
  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }
  
  Future<void> _loadCurrentWork() async {
    await _store.init();
    setState(() {
      _currentWork = _store.currentWork;
    });
  }
  
  void _selectWork(Work work) {
    _store.setCurrentWork(work);
    widget.onWorkSelected?.call(work);
    
    // 重新加载侧边栏
    setState(() {});
    
    // 显示切换通知
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已切换到：${work.title}'),
          backgroundColor: Colors.blue,
        ),
      );
    }
  }
  
  void _switchToOutlineMode() {
    setState(() {
      _selectedMode = 'outline';
    });
  }
  
  void _switchToChapterMode() {
    setState(() {
      _selectedMode = 'chapter';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 280,
      color: Colors.blue[50],
      child: Column(
        children: [
          // 作品选择器
          WorkSelector(
            onWorkSelected: _selectWork,
          ),
          
          const SizedBox(height: 16),
          
          // 模式切换
          _buildModeSwitch(),
          
          const SizedBox(height: 16),
          
          // 大纲管理
          _buildSection(
            title: '大纲管理',
            icon: Icons.menu_book,
            onTap: _switchToOutlineMode,
            isActive: _selectedMode == 'outline',
          ),
          
          const SizedBox(height: 8),
          
          // 章节管理
          _buildSection(
            title: '章节管理',
            icon: Icons.title,
            onTap: _switchToChapterMode,
            isActive: _selectedMode == 'chapter',
          ),
          
          const SizedBox(height: 16),
          
          // 底部按钮
          _buildFooterButtons(),
        ],
      ),
    );
  }
  
  Widget _buildModeSwitch() {
    return Row(
      children: [
        TextButton.icon(
          onPressed: _switchToOutlineMode,
          icon: const Icon(Icons.menu_book),
          label: const Text('大纲'),
        ),
        const SizedBox(width: 8),
        TextButton.icon(
          onPressed: _switchToChapterMode,
          icon: const Icon(Icons.title),
          label: const Text('章节'),
        ),
      ],
    );
  }
  
  Widget _buildSection({
    required String title,
    required IconData icon,
    required VoidCallback onTap,
    required bool isActive,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(
        title,
        style: const TextStyle(fontSize: 14),
      ),
      trailing: isActive
          ? Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: Colors.blue,
                shape: BoxShape.circle,
              ),
            )
          : null,
      onTap: onTap,
    );
  }
  
  Widget _buildFooterButtons() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              ElevatedButton.icon(
                onPressed: () {
                  // TODO: 新建章节
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('新建章节功能待实现')),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('新建章节'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 40),
                ),
              ),
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: () {
                  // TODO: AI 分析
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('AI 分析功能待实现')),
                  );
                },
                icon: const Icon(Icons.auto_awesome),
                label: const Text('AI 分析'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 40),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 主内容区
class MainContentArea extends StatelessWidget {
  final Function(Work)? onWorkSelected;
  
  const MainContentArea({
    super.key,
    this.onWorkSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: const Center(
        child: Text('主内容区域'),
      ),
    );
  }
}
