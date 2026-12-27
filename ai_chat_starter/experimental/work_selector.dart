import 'package:flutter/material.dart';
import 'package:ai_chat_starter/work.dart';
import 'package:ai_chat_starter/work_store.dart';
import 'package:ai_chat_starter/ui_components.dart';

/// 作品选择器组件
class WorkSelector extends StatefulWidget {
  final Function(Work)? onWorkSelected;
  
  const WorkSelector({
    super.key,
    this.onWorkSelected,
  });

  @override
  State<WorkSelector> createState() => _WorkSelectorState();
}

class _WorkSelectorState extends State<WorkSelector> {
  final WorkStore _store = WorkStore();
  List<Work> _works = [];
  Work? _currentWork;
  
  @override
  void initState() {
    super.initState();
    _loadWorks();
  }
  
  Future<void> _loadWorks() async {
    await _store.init();
    if (!mounted) return;
    setState(() {
      _works = _store.works;
      _currentWork = _store.currentWork;
    });
  }
  
  void _selectWork(Work work) {
    _store.setCurrentWork(work);
    widget.onWorkSelected?.call(work);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已切换到：${work.title}')),
      );
    }
  }
  
  void _showCreateWorkDialog() {
    final title = TextEditingController();
    final workType = TextEditingController();
    
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('新建作品'),
                onTap: () {
                  Navigator.pop(context);
                  _showNewWorkDialog(title);
                },
              ),
              Divider(),
              ListTile(
                title: const Text('从草稿创建'),
                onTap: () {
                  Navigator.pop(context);
                  // TODO: 实现从草稿创建
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('从草稿创建功能待实现')),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
  
  void _showNewWorkDialog(TextEditingController titleController) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('新建作品'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: titleController,
                decoration: const InputDecoration(
                  labelText: '作品标题',
                  border: OutlineInputBorder(),
                  hintText: '例如：我的第一部小说',
                ),
              ),
              const SizedBox(height: 16),
              const Text('作品类型:'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: WorkType.values.map((type) {
                  return ChoiceChip(
                    label: Text(type.displayName),
                    selected: true,
                    onSelected: (selected) {
                      if (!selected) {
                        Navigator.pop(context);
                        titleController.text = '';
                      }
                    },
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                if (titleController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('请输入作品标题')),
                  );
                  return;
                }
                
                Navigator.pop(context);
                _createWork(titleController.text.trim());
              },
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
  }
  
  Future<void> _createWork(String title) async {
    final work = await _store.createWork(
      title: title,
      type: WorkType.novel,
      status: WorkStatus.draft,
    );
    
    setState(() {
      _currentWork = work;
    });
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('作品已创建：$title'),
        backgroundColor: Colors.green,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<Work>(
      itemBuilder: (context) {
        return _works.map((work) {
          return PopupMenuItem(
            value: work,
            child: Row(
              children: [
                Icon(
                  _getWorkIcon(work),
                  color: _getWorkColor(work),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${work.title} (${work.totalWordCount}字)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _getStatusColor(work.status),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    work.status,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          );
        }).toList();
      },
      onSelected: (work) {
        _selectWork(work);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.blue),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _currentWork != null ? Icons.book : Icons.add_circle_outline,
              color: _currentWork != null ? Colors.blue : Colors.grey,
              size: 18,
            ),
            const SizedBox(width: 4),
            Text(
              _currentWork != null 
                  ? '${_currentWork!.title} (${_currentWork!.totalWordCount}字)'
                  : '选择作品',
              style: TextStyle(
                fontSize: 14,
                color: _currentWork != null ? Colors.blue : Colors.grey,
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  IconData _getWorkIcon(Work work) {
    switch (work.type) {
      case 'novel':
        return Icons.book_outlined;
      case 'thesis':
        return Icons.article_outlined;
      case 'report':
        return Icons.description_outlined;
      case 'script':
        return Icons.movie_outlined;
      case 'blog':
        return Icons.edit_outlined;
      default:
        return Icons.book_outlined;
    }
  }
  
  Color _getWorkColor(Work work) {
    switch (work.status) {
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
  
  String _getStatusTone(String status) {
    switch (status) {
      case 'draft':
        return 'muted';
      case 'in_progress':
        return 'info';
      case 'completed':
        return 'success';
      default:
        return 'neutral';
    }
  }
}
