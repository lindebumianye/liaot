import 'package:flutter/material.dart';

// 侧栏项数据类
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

// 大纲侧栏菜单项
List<SidebarItem> getOutlineMenuItems() {
  return [
    SidebarItem(
      icon: 'outlines',
      label: '大纲管理',
      iconData: Icons.menu_book,
      onTap: () {},
    ),
    SidebarItem(
      icon: 'add_outline',
      label: '新建大纲',
      iconData: Icons.add_circle,
      onTap: () {},
    ),
  ];
}

// 章节侧栏菜单项
List<SidebarItem> getChapterMenuItems() {
  return [
    SidebarItem(
      icon: 'chapters',
      label: '章节列表',
      iconData: Icons.edit_note,
      onTap: () {},
    ),
    SidebarItem(
      icon: 'add_chapter',
      label: '新建章节',
      iconData: Icons.add,
      onTap: () {},
    ),
  ];
}

// 设置侧栏菜单项
List<SidebarItem> getSettingMenuItems() {
  return [
    SidebarItem(
      icon: 'settings',
      label: '设置',
      iconData: Icons.settings,
      onTap: () {},
    ),
  ];
}
