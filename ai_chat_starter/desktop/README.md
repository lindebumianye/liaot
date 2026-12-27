# 桌面端「解压即用」说明

## 这个包是什么

Flutter Windows **Release** 产物本身就是绿色免安装的：一个 `ai_chat_starter.exe` + `flutter_windows.dll` + `data/` 目录。不用安装、不写注册表、不往系统目录拷文件，整个文件夹拷到 U 盘也能跑。

```
AIChat_Portable/
├── ai_chat_starter.exe     双击它，或双击 Run.bat
├── flutter_windows.dll
├── data/                   引擎资源
├── Run.bat                 双击启动（带错误提示）
└── README.md
```

## 首次使用

1. 解压 `AIChat_Portable.zip` 到任意目录（路径建议不含空格和中文）。
2. 双击 `Run.bat`（或直接双击 exe）。
3. 左侧「接入点」→ 添加你自己的 OpenAI 兼容服务 → 拉取模型列表 → 测试连接。
4. 回「聊天」发消息；也可以直接说「把侧栏调到 60%」「换蓝色主题」「删掉第二个会话」。

如果提示缺少 `MSVCP140.dll` 等，装一次 [Microsoft Visual C++ 2015-2022 运行库（x64）](https://learn.microsoft.com/cpp/windows/latest-supported-vc-redist) 即可，之后仍然免安装。

## 配置存哪

界面配置、接入点、API Key、会话记录都通过 `shared_preferences` 存在当前 Windows 用户的本地配置目录，跟着用户走而不是跟着文件夹走。想彻底重置：在「开发者模式」点「恢复默认」并保存，或删掉本机配置目录里对应的 `shared_preferences` 数据。

## 怎么生成这个包（在装了 Flutter SDK 的 Windows 机器上）

在本 `desktop/` 目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\build_portable.ps1
```

脚本做五件事：`flutter pub get` → 确保 windows runner 存在 → `flutter build windows --release` → 把 Release 目录拷进 `dist/AIChat_Portable` 并附上 `Run.bat` → 压成 `AIChat_Portable.zip`。生成的 zip 就是可以直接发给别人的解压即用版。

前提：Flutter SDK（Windows 桌面支持已开启：`flutter config --enable-windows-desktop`）+ Visual Studio 2022 的「使用 C++ 的桌面开发」工作负载。

> 当前交付的源码包里不含已编译 exe：构建环境需要 Windows + Flutter SDK，无法在 Linux 沙盒里交叉编译出 Windows 可执行文件。脚本是补齐这一步的最短路径，产物是真正绿色免安装的桌面程序。

## macOS / Linux 桌面端

同一套代码也能出桌面包，但绿色分发形态不同，需另行打包：

```bash
flutter build macos --release     # 产物 build/macos/Build/Products/Release/*.app
flutter build linux --release     # 产物 build/linux/x64/release/bundle/
```
