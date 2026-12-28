import 'chinese_text_menu.dart';
import 'package:flutter/material.dart';
import 'writing_store.dart';
import 'ui_components.dart';

/// 章节管理页面
class ChapterPage extends StatefulWidget {
  const ChapterPage({super.key});

  @override
  State<ChapterPage> createState() => _ChapterPageState();
}

class _ChapterPageState extends State<ChapterPage> {
  final WritingStore _store = WritingStore();
  List<ChapterContent> _filteredContents = [];
  String _searchText = '';
  
  @override
  void initState() {
    super.initState();
    _loadContents();
  }

  Future<void> _loadContents() async {
    await _store.refresh();
    if (!mounted) return;
    setState(() {
      _filteredContents = _store.contents;
      _applySearch();
    });
  }

  /// 按当前搜索词过滤（不改 state，供 _loadContents / 搜索框复用）
  void _applySearch() {
    if (_searchText.isEmpty) {
      _filteredContents = _store.contents;
      return;
    }
    final lowerText = _searchText.toLowerCase();
    _filteredContents = _store.contents.where((content) {
      return content.title.toLowerCase().contains(lowerText) ||
          content.sectionTitle.toLowerCase().contains(lowerText);
    }).toList();
  }
  
  void _filterContents() {
    setState(() {
      _applySearch();
    });
  }

  Future<void> _deleteContent(ChapterContent content) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除"${content.title}"吗？'),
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
      // deleteCurrentContent 依赖 currentContent，先选中目标章节
      _store.selectContent(content);
      await _store.deleteCurrentContent();
      if (!mounted) return;
      await _loadContents();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('章节已删除'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('章节管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () {
              _showAddChapterDialog();
            },
            tooltip: '新建章节',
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
                _filterContents();
              },
              decoration: InputDecoration(
                hintText: '搜索章节...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          
          // 章节列表
          Expanded(
            child: _filteredContents.isEmpty
                ? _buildEmptyState()
                : _buildChapterList(),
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
            Icons.edit_note_outlined,
            size: 80,
            color: Colors.grey[300],
          ),
          const SizedBox(height: 16),
          Text(
            '暂无章节',
            style: TextStyle(fontSize: 18, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              _showAddChapterDialog();
            },
            child: const Text('创建第一个章节'),
          ),
        ],
      ),
    );
  }
  
  Widget _buildChapterList() {
    return ListView.builder(
      itemCount: _filteredContents.length,
      itemBuilder: (context, index) {
        final content = _filteredContents[index];
        
        return ChapterListItem(
          content: content,
          onTap: () => _openEditor(content),
          onEdit: () => _openEditor(content),
          onDelete: () => _deleteContent(content),
        );
      },
    );
  }
  
  void _showAddChapterDialog() {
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
                title: const Text('新建章节'),
                onTap: () {
                  Navigator.pop(context);
                  _showNewChapterDialog();
                },
              ),
              Divider(),
              ListTile(
                title: const Text('从大纲导入'),
                onTap: () {
                  Navigator.pop(context);
                  // TODO: 实现从大纲导入
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('从大纲导入功能待实现')),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
  
  void _showNewChapterDialog() {
    final sectionTitle = TextEditingController();
    
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('新建章节'),
          content: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
            controller: sectionTitle,
            decoration: const InputDecoration(
              labelText: '章节标题',
              border: OutlineInputBorder(),
              hintText: '例如：第一章 - 序章',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                if (sectionTitle.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('请输入章节标题')),
                  );
                  return;
                }
                
                Navigator.pop(context);
                _createChapter(sectionTitle.text.trim());
              },
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }
  
  Future<void> _createChapter(String sectionTitle) async {
    await _store.createContent(
      sectionTitle: sectionTitle,
      targetWordCount: 500,
    );
    if (!mounted) return;
    await _loadContents();
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('章节已创建：$sectionTitle'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> _openEditor(ChapterContent content) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChapterEditorPage(content: content),
      ),
    );
    if (mounted) _loadContents();
  }
}

/// 章节编辑器页面
class ChapterEditorPage extends StatefulWidget {
  final ChapterContent content;

  const ChapterEditorPage({
    super.key,
    required this.content,
  });

  @override
  State<ChapterEditorPage> createState() => _ChapterEditorPageState();
}

class _ChapterEditorPageState extends State<ChapterEditorPage> {
  late TextEditingController _contentController;
  late TextEditingController _sectionTitleController;
  int _targetWordCount = 500;
  
  @override
  void initState() {
    super.initState();
    _contentController = TextEditingController(text: widget.content.content);
    _sectionTitleController = TextEditingController(text: widget.content.title);
    _targetWordCount = widget.content.targetWordCount;
  }
  
  @override
  void dispose() {
    _contentController.dispose();
    _sectionTitleController.dispose();
    super.dispose();
  }
  
  int _calculateWordCount(String text) {
    if (text.isEmpty) return 0;
    return text.length;
  }

  Future<void> _save() async {
    // 共享 WritingStore 单例，并先选中当前章节；否则 updateCurrentContent 会因 currentContent 为空直接返回
    final writingStore = WritingStore();
    writingStore.selectContent(widget.content);
    await writingStore.updateCurrentContent(
      title: _sectionTitleController.text.trim(),
      sectionTitle: widget.content.sectionTitle,
      content: _contentController.text,
      targetWordCount: _targetWordCount,
      status: widget.content.status,
    );
    if (!mounted) return;

    final wordCount = _calculateWordCount(_contentController.text);

    // 导出 TXT（真正写盘）
    try {
      final result = await writingStore.saveAsTxt();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已保存 $wordCount 字，TXT：${result['fullPath']}'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已保存到章节列表（$wordCount 字），但 TXT 导出失败：$e'),
          backgroundColor: Colors.orange,
        ),
      );
    }

    Navigator.pop(context);
  }
  
  Future<void> _continueWriting() async {
    // TODO: 实现 AI 续写功能
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('AI 续写功能待实现')),
    );
  }
  
  Future<void> _polish() async {
    // TODO: 实现 AI 润色功能
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('AI 润色功能待实现')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wordCount = _calculateWordCount(_contentController.text);
    final progress = _targetWordCount > 0 
        ? (wordCount / _targetWordCount).toDouble()
        : 0.0;
    final isComplete = progress >= 1.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.content.sectionTitle} - ${widget.content.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: _save,
            child: Text('保存 ($wordCount字)'),
          ),
        ],
      ),
      body: Column(
        children: [
          // 字数统计
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '当前字数：$wordCount / 目标：$_targetWordCount',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isComplete ? Colors.green : Colors.orange,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 8,
                    backgroundColor: Colors.grey[200],
                    valueColor: AlwaysStoppedAnimation<Color>(
                      isComplete ? Colors.green : Colors.orange,
                    ),
                  ),
                ),
              ],
            ),
          ),
          
          // 文本编辑器
          Expanded(
            child: TextField(contextMenuBuilder: ChineseTextMenu.builder(), 
              controller: _contentController,
              decoration: InputDecoration(
                border: OutlineInputBorder(),
                hintText: '在这里开始写作...',
                hintStyle: TextStyle(color: Colors.grey[400]),
              ),
              maxLines: null,
              autofocus: false,
            ),
          ),
          
          // AI 辅助按钮
          Container(
            padding: const EdgeInsets.all(16),
            color: Colors.blue[50],
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildAIButton('续写', Icons.auto_awesome, () => _continueWriting()),
                _buildAIButton('润色', Icons.format_align_left, () => _polish()),
                _buildAIButton('重写', Icons.refresh, () => _continueWriting()),
              ],
            ),
          ),
        ],
      ),
    );
  }
  
  Widget _buildAIButton(String label, IconData icon, VoidCallback onPressed) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.blue,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
