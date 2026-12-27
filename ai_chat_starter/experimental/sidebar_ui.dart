import 'package:flutter/material.dart';
import 'package:ai_chat_starter/sidebar_item.dart';

/// 侧栏组件
class WritingSidebar extends StatelessWidget {
  final bool isWritingMode;
  
  const WritingSidebar({
    super.key,
    required this.isWritingMode,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 280,
      color: Colors.blue[50],
      child: ListView(
        children: [
          // 模式切换
          _buildModeSwitch(),
          const SizedBox(height: 16),
          
          // 菜单项
          _buildMenuSection(
            iconData: Icons.menu_book,
            title: '大纲管理',
            items: getOutlineMenuItems(),
          ),
          const SizedBox(height: 8),
          
          _buildMenuSection(
            iconData: Icons.edit_note,
            title: '章节管理',
            items: getChapterMenuItems(),
          ),
          const SizedBox(height: 8),
          
          _buildMenuSection(
            iconData: Icons.settings,
            title: '设置',
            items: getSettingMenuItems(),
          ),
        ],
      ),
    );
  }
  
  Widget _buildModeSwitch() {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              isWritingMode ? '✍️ 写作模式' : '🗨️ 聊天模式',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (isWritingMode)
            TextButton(
              onPressed: () {},
              child: const Text('返回'),
            ),
        ],
      ),
    );
  }
  
  Widget _buildMenuSection({
    required IconData iconData,
    required String title,
    required List<SidebarItem> items,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(iconData, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        ...items.map((item) => _buildMenuItem(item)).toList(),
      ],
    );
  }
  
  Widget _buildMenuItem(SidebarItem item) {
    return ListTile(
      leading: Icon(
        item.iconData,
        size: 20,
      ),
      title: Text(
        item.label,
        style: const TextStyle(fontSize: 14),
      ),
      onTap: item.onTap,
    );
  }
}
