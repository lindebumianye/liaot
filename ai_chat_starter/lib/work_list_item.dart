import 'package:flutter/material.dart';
import 'work.dart';
import 'work_store.dart';
import 'ui_components.dart';

/// 作品列表项组件
class WorkListItem extends StatelessWidget {
  final Work work;
  final VoidCallback onTap;
  
  const WorkListItem({
    super.key,
    required this.work,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListTile(
        leading: Icon(
          _getWorkIcon(work),
          color: _getWorkColor(work),
          size: 32,
        ),
        title: Text(
          work.title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${work.totalWordCount}字 - ${work.chapterCount}章',
          style: TextStyle(color: Colors.grey[600]),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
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
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.more_vert),
              onPressed: () {
                showModalBottomSheet(
                  context: context,
                  builder: (context) {
                    return Wrap(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.edit),
                          title: const Text('编辑'),
                          onTap: () => Navigator.pop(context),
                        ),
                        ListTile(
                          leading: const Icon(Icons.delete, color: Colors.red),
                          title: Text('删除', style: const TextStyle(color: Colors.red)),
                          onTap: () {
                            Navigator.pop(context);
                            _deleteWork(context, work);
                          },
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
        onTap: onTap,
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
  
  void _deleteWork(BuildContext context, Work work) async {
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
      await WorkStore().deleteWork(work.id);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('作品已删除'), backgroundColor: Colors.red),
      );
      Navigator.pop(context);
    }
  }
}
