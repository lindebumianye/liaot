import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'work.dart';
import 'work_store.dart';
import 'work_list_item.dart';

/// 作品列表页面
class WorkListPage extends StatefulWidget {
  const WorkListPage({super.key});

  @override
  State<WorkListPage> createState() => _WorkListPageState();
}

class _WorkListPageState extends State<WorkListPage> {
  final WorkStore _store = WorkStore();
  List<Work> _works = [];
  String _filterType = 'all';  // all, draft, in_progress, completed
  WorkType _selectedType = WorkType.novel; // 新建作品弹窗里选中的类型
  
  @override
  void initState() {
    super.initState();
    _loadWorks();
  }
  
  Future<void> _loadWorks() async {
    await _store.init();
    if (!mounted) return;
    _works = _store.works;
    _filterWorks();
  }
  
  void _filterWorks() {
    switch (_filterType) {
      case 'all':
        setState(() {
          _works = _store.works;
        });
        break;
      case 'draft':
        setState(() {
          _works = _store.getDraftWorks();
        });
        break;
      case 'in_progress':
        setState(() {
          _works = _store.getInProgressWorks();
        });
        break;
      case 'completed':
        setState(() {
          _works = _store.getCompletedWorks();
        });
        break;
    }
  }
  
  Future<void> _createNewWork() async {
    final title = TextEditingController();
    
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
    _selectedType = WorkType.novel;
    showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('新建作品'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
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
                        selected: _selectedType == type,
                        onSelected: (selected) {
                          if (selected) {
                            setDialogState(() => _selectedType = type);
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
                    _createWork(titleController.text.trim(), _selectedType);
                  },
                  child: const Text('创建'),
                ),
              ],
            );
          },
        );
      },
    );
  }
  
  Future<void> _createWork(String title, WorkType type) async {
    await _store.createWork(
      title: title,
      type: type,
      status: WorkStatus.draft,
    );
    if (!mounted) return;
    _works = _store.works;
    _filterWorks();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('作品已创建：$title'),
        backgroundColor: Colors.green,
      ),
    );
  }
  
  Future<void> _deleteWork(Work work) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除"${work.title}"吗？'),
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
      await _store.deleteWork(work.id);
      if (!mounted) return;
      _works = _store.works;
      _filterWorks();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('作品已删除'), backgroundColor: Colors.red),
      );
    }
  }
  
  void _showWorkDetail(Work work) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${work.title} (${work.totalWordCount}字)',
                  style: const TextStyle(
                    fontSize: 20,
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
                        Row(
                          children: [
                            Icon(
                              _getWorkIcon(work),
                              color: _getWorkColor(work),
                              size: 24,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${work.type} - ${work.status}',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(Icons.calendar_today, size: 16),
                            const SizedBox(width: 4),
                            Text('${work.createdAt.day}/${work.createdAt.month}/${work.createdAt.year}'),
                          ],
                        ),
                        Row(
                          children: [
                            const Icon(Icons.edit, size: 16),
                            const SizedBox(width: 4),
                            Text('章节数：${work.chapterCount}'),
                          ],
                        ),
                        if (work.statistics.totalWordCount > 0)
                          Row(
                            children: [
                              const Icon(Icons.text_fields, size: 16),
                              const SizedBox(width: 4),
                              Text('总字数：${work.statistics.totalWordCount}字'),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                
                const SizedBox(height: 16),
                
                Text(
                  '章节进度',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                
                if (work.chapters.isEmpty)
                  const Center(
                    child: Text('暂无章节', style: TextStyle(color: Colors.grey)),
                  )
                else
                  ...work.chapters.map((chapter) {
                    final progress = chapter.wordCount / chapter.targetWordCount;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 4),
                      child: ListTile(
                        title: Text(chapter.title),
                        subtitle: Text('${chapter.wordCount}/${chapter.targetWordCount}字'),
                        trailing: LinearProgressIndicator(
                          value: progress.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: Colors.grey[200],
                          valueColor: AlwaysStoppedAnimation<Color>(
                            progress >= 1 ? Colors.green : Colors.orange,
                          ),
                        ),
                      ),
                    );
                  }),
                
                const SizedBox(height: 16),
                
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        // TODO: 编辑作品
                      },
                      icon: const Icon(Icons.edit),
                      label: const Text('编辑'),
                    ),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        _deleteWork(work);
                      },
                      icon: const Icon(Icons.delete, color: Colors.red),
                      label: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的作品'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _createNewWork,
            tooltip: '新建作品',
          ),
        ],
      ),
      body: Column(
        children: [
          // 筛选按钮
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                _buildFilterButton('全部', 'all', _filterType == 'all'),
                const SizedBox(width: 8),
                _buildFilterButton('草稿', 'draft', _filterType == 'draft'),
                const SizedBox(width: 8),
                _buildFilterButton('进行中', 'in_progress', _filterType == 'in_progress'),
                const SizedBox(width: 8),
                _buildFilterButton('已完成', 'completed', _filterType == 'completed'),
              ],
            ),
          ),
          
          // 作品列表
          Expanded(
            child: _works.isEmpty
                ? _buildEmptyState()
                : _buildWorkList(),
          ),
        ],
      ),
    );
  }
  
  Widget _buildFilterButton(String label, String value, bool isSelected) {
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _filterType = value;
          });
          _filterWorks();
        }
      },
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
            '暂无作品',
            style: TextStyle(fontSize: 18, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            onPressed: _createNewWork,
            icon: const Icon(Icons.add),
            label: const Text('创建第一个作品'),
          ),
        ],
      ),
    );
  }
  
  Widget _buildWorkList() {
    return ListView.builder(
      itemCount: _works.length,
      itemBuilder: (context, index) {
        final work = _works[index];
        
        return WorkListItem(
          work: work,
          onTap: () {
            _showWorkDetail(work);
          },
          onChanged: _loadWorks,
        );
      },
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
}
