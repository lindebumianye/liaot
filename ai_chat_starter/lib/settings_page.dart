import 'package:flutter/material.dart';

/// 设置页面
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // 保存路径设置
  String _defaultSavePath = 'D:/文档/写作/';
  
  // 文件格式设置
  String _defaultFormat = '.txt';
  final List<String> _formatOptions = ['.txt', '.md', '.docx'];
  
  // 默认字数设置
  int _defaultTargetWordCount = 1000;
  final List<int> _wordCountOptions = [500, 1000, 1500, 2000, 2500];
  
  // 字体大小设置
  double _fontSize = 16;
  
  // 主题颜色
  Color _themeColor = Colors.blue;
  final List<Color> _themeColors = [Colors.blue, Colors.green, Colors.orange, Colors.purple, Colors.red];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 保存路径设置
            _buildSectionTitle('保存路径'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '默认保存路径:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      decoration: InputDecoration(
                        border: OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.folder),
                      ),
                      onChanged: (value) {
                        _defaultSavePath = value;
                      },
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: () {
                        // TODO: 打开文件选择对话框
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('打开文件选择对话框待实现')),
                        );
                      },
                      child: const Text('选择路径'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 文件格式设置
            _buildSectionTitle('文件格式'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '大纲文件格式:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      value: _defaultFormat,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      items: _formatOptions.map((format) {
                        return DropdownMenuItem<String>(
                          value: format,
                          child: Text('.$format'),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          _defaultFormat = value!;
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '章节文件格式:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<String>(
                      value: _defaultFormat,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      items: _formatOptions.map((format) {
                        return DropdownMenuItem<String>(
                          value: format,
                          child: Text('.$format'),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          _defaultFormat = value!;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 默认字数设置
            _buildSectionTitle('默认字数'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '大纲默认总字数:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Slider(
                          value: _defaultTargetWordCount.toDouble(),
                          min: 1000,
                          max: 5000,
                          divisions: 10,
                          label: '$_defaultTargetWordCount 字',
                          onChanged: (value) {
                            setState(() {
                              _defaultTargetWordCount = value.round();
                            });
                          },
                        ),
                        const SizedBox(width: 16),
                        Text('$_defaultTargetWordCount 字'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '章节默认目标字数:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    DropdownButtonFormField<int>(
                      value: _defaultTargetWordCount,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      items: _wordCountOptions.map((count) {
                        return DropdownMenuItem<int>(
                          value: count,
                          child: Text('$count 字'),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          _defaultTargetWordCount = value!;
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 字体大小设置
            _buildSectionTitle('字体大小'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '正文字体大小:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Slider(
                          value: _fontSize.toDouble(),
                          min: 12,
                          max: 24,
                          divisions: 8,
                          label: '${_fontSize.round()}px',
                          onChanged: (value) {
                            setState(() {
                              _fontSize = value;
                            });
                          },
                        ),
                        const SizedBox(width: 16),
                        Text('${_fontSize.round()}px'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '预览:',
                        style: TextStyle(
                          fontSize: _fontSize,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            
            // 主题颜色设置
            _buildSectionTitle('主题颜色'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '侧栏主题颜色:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _themeColors.map((color) {
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _themeColor = color;
                            });
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _themeColor == color ? Colors.white : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            
            // 保存按钮
            Center(
              child: ElevatedButton.icon(
                onPressed: _saveSettings,
                icon: const Icon(Icons.save),
                label: const Text('保存设置'),
              ),
            ),
            const SizedBox(height: 24),
            
            // 说明
            const Text(
              '说明:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: const Text(
                  '1. 保存路径：设置默认保存位置\n'
                  '2. 文件格式：选择大纲和章节文件的格式\n'
                  '3. 默认字数：设置大纲和章节的默认字数\n'
                  '4. 字体大小：设置正文显示字体大小\n'
                  '5. 主题颜色：设置侧栏主题颜色',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
  
  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
      ),
    );
  }
  
  Future<void> _saveSettings() async {
    // TODO: 保存设置到 SharedPreferences
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('设置已保存'), backgroundColor: Colors.green),
    );
  }
}
