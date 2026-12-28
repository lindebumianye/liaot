import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'outline_store.dart';
import 'outline_editor_page.dart';
import 'ui_components.dart';
import 'work.dart';
import 'work_store.dart';

/// 大纲管理页面
class OutlinePage extends StatefulWidget {
  final Work? work;
  
  const OutlinePage({
    super.key,
    this.work,
  });

  @override
  State<OutlinePage> createState() => _OutlinePageState();
}

class _OutlinePageState extends State<OutlinePage> {
  final OutlineStore _store = OutlineStore();
  final WorkStore _workStore = WorkStore();
  List<Outline> _filteredOutlines = [];
  String _searchText = '';
  
  @override
  void initState() {
    super.initState();
    _loadOutlines();
  }

  Future<void> _loadOutlines() async {
    await _workStore.init();
    await _store.refresh();
    if (!mounted) return;
    setState(() {
      _filteredOutlines = _store.outlines;
    });
  }
  
  void _filterOutlines() {
    if (_searchText.isEmpty) {
      setState(() {
        _filteredOutlines = _store.outlines;
      });
      return;
    }
    
    final lowerText = _searchText.toLowerCase();
    setState(() {
      _filteredOutlines = _store.outlines.where((outline) {
        return outline.title.toLowerCase().contains(lowerText) ||
               outline.sections.any((section) => 
                 section.title.toLowerCase().contains(lowerText));
      }).toList();
    });
  }

  Future<void> _deleteOutline(Outline outline) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除"${outline.title}"吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    
    if (confirmed == true) {
      await _store.deleteOutlineById(outline.id);
      if (!mounted) return;
      await _loadOutlines();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('大纲已删除'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('大纲管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const OutlineEditorPage(),
                ),
              );
              if (mounted) _loadOutlines();
            },
            tooltip: '新建大纲',
          ),
        ],
      ),
      body: Column(
        children: [
          // 搜索框
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              onChanged: (value) {
                _searchText = value;
                _filterOutlines();
              },
              decoration: InputDecoration(
                hintText: '搜索大纲...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          
          // 大纲列表
          Expanded(
            child: _filteredOutlines.isEmpty
                ? _buildEmptyState()
                : _buildOutlineList(),
          ),
        ],
      ),
    );
  }
  
  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.book_outlined,
            size: 80,
            color: Colors.grey[300],
          ),
          const SizedBox(height: 16),
          Text(
            '暂无大纲',
            style: TextStyle(fontSize: 18, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const OutlineEditorPage(),
                ),
              );
              if (mounted) _loadOutlines();
            },
            child: const Text('创建第一个大纲'),
          ),
        ],
      ),
    );
  }
  
  Widget _buildOutlineList() {
    return ListView.builder(
      itemCount: _filteredOutlines.length,
      itemBuilder: (context, index) {
        final outline = _filteredOutlines[index];
        
        return OutlineListItem(
          outline: outline,
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => OutlineDetailPage(outline: outline),
              ),
            );
            if (mounted) _loadOutlines();
          },
          onEdit: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => OutlineEditorPage(outline: outline),
              ),
            );
            if (mounted) _loadOutlines();
          },
          onDelete: () => _deleteOutline(outline),
        );
      },
    );
  }
}

/// 大纲详情页面
class OutlineDetailPage extends StatefulWidget {
  final Outline outline;
  final Work? work;

  const OutlineDetailPage({
    super.key,
    required this.outline,
    this.work,
  });

  @override
  State<OutlineDetailPage> createState() => _OutlineDetailPageState();
}

class _OutlineDetailPageState extends State<OutlineDetailPage> {
  final OutlineStore _store = OutlineStore();

  @override
  void initState() {
    super.initState();
    _store.setCurrentOutline(widget.outline);
  }

  Future<void> _saveOutline() async {
    await _store.updateCurrentOutline(
      title: widget.outline.title,
      sections: widget.outline.sections,
      totalWordCount: widget.outline.totalWordCount,
      userNotes: widget.outline.userNotes,
    );
    
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('大纲已更新'), backgroundColor: Colors.green),
    );
    
    // 保存为 TXT 文件（真正写盘）
    try {
      final filePath = await _store.saveAsTxt();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('大纲已保存为：$filePath'),
          backgroundColor: Colors.blue,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('保存失败：$e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _deleteOutline() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除"${widget.outline.title}"吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    
    if (confirmed == true) {
      await _store.deleteOutlineById(widget.outline.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('大纲已删除'), backgroundColor: Colors.red),
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    String appBarTitle = widget.work != null ? '${widget.work!.title} - ${widget.outline.title}' : widget.outline.title;
    
    return Scaffold(
      appBar: AppBar(
        title: Text(appBarTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            onPressed: _saveOutline,
            tooltip: '保存',
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: _deleteOutline,
            tooltip: '删除',
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 基本信息
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '基本信息',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('标题：${widget.outline.title}'),
                    Text('总字数：${widget.outline.totalWordCount}字'),
                    Text('章节数：${widget.outline.sections.length}'),
                    Text('状态：${_getStatusText(widget.outline.status)}'),
                    if (widget.outline.userNotes.isNotEmpty)
                      Text('备注：${widget.outline.userNotes}'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 章节列表
            Text(
              '章节列表',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            
            if (widget.outline.sections.isEmpty)
              const Center(
                child: Text(
                  '暂无章节',
                  style: TextStyle(color: Colors.grey),
                ),
              )
            else
              ...widget.outline.sections.asMap().entries.map((entry) {
                final index = entry.key;
                final section = entry.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: _getSectionColor(section.status),
                      child: Icon(
                        Icons.book,
                        color: Colors.white,
                      ),
                    ),
                    title: Text('${index + 1}. ${section.title}'),
                    subtitle: Text('字数：${section.wordCount}字'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'edit') {
                          // TODO: 实现章节编辑
                        }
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
                  ),
                );
              }),
            
            const SizedBox(height: 16),
            
            // 大纲预览
            Text(
              '大纲预览',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.outline.title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('总字数：${widget.outline.totalWordCount}字'),
                    const SizedBox(height: 8),
                    ...widget.outline.sections.map((section) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('  - ${section.title} (${section.wordCount}字)'),
                    )),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  String _getStatusText(String status) {
    switch (status) {
      case 'draft':
        return '草稿';
      case 'in_progress':
        return '进行中';
      case 'completed':
        return '已完成';
      default:
        return status;
    }
  }
  
  Color _getSectionColor(String status) {
    switch (status) {
      case 'pending':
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
