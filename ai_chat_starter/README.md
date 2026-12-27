# 手机 + 桌面大模型聊天助手：自定义 OpenAI 接入版

**零内置**：应用不预置任何厂商地址、模型名或 API Key。所有接入点由使用者在「接入点管理」里自行添加，支持任意 **OpenAI Chat Completions 兼容** 的服务：云厂商兼容模式、自建聚合网关、本地推理服务都行。

**不是只有手机端**：一套 Flutter 代码出 Android / iOS / Windows / macOS / Linux，布局规则在所有平台一致。Windows 提供**解压即用的绿色桌面版**（构建脚本见 `desktop/`）。

带**半屏双栏侧边栏**（收起为小方块快速切换会话 / 展开后左切页右切会话、两栏独立滚动）、**开发者模式**（占比、按钮尺寸位置、文案、主题配色随意调，保存立即生效 / 取消回滚）、**AI 直接控制**（自然语言删会话、调界面、换配色）、**多会话本地持久化**、**从 `GET /models` 拉取模型列表下拉选择**、流式打字输出、多轮上下文、停止生成、多接入点切换、连通性测试、Markdown 渲染。

## 一、使用者要填什么

| 字段 | 说明 |
| --- | --- |
| 名称 | 自己起，仅用于界面区分 |
| 服务地址 * | 填到 `/v1` 那一层，或直接填完整 `/chat/completions` |
| API Key | 可留空（本地服务常不需要） |
| Bearer 鉴权 | 默认开 → `Authorization: Bearer <key>`；关掉后用自定义请求头自己配 |
| 模型名 * | 必须与服务端模型列表完全一致；编辑页可点「拉取模型列表」从下拉直接选，也可手填 |
| 温度 | 0 ~ 2 |
| 自定义请求头 | 选填，JSON 对象，覆盖默认头，用于非标准鉴权 |

地址不会被自动改写、也不会自作主张补 `/v1`：代码先「去掉尾斜杠 → 去掉 `/chat/completions` 后缀」得到根地址，再分别拼 `/chat/completions` 与 `/models`，避免把 `/compatible-mode/v1` 之类的非标准路径改坏。

## 二、常见接入形态示例（都是使用者自己填，代码里没有）

```
云厂商 OpenAI 兼容模式   https://<你的空间>/compatible-mode/v1
自建 one-api / new-api   https://<网关域名>/v1
本地 Ollama              http://127.0.0.1:11434/v1        （Key 可留空）
LM Studio                http://127.0.0.1:1234/v1
vLLM / 自建推理服务       http://<host>:8000/v1
```

- 本地服务通常不需要 Key：把 **Bearer 鉴权关掉** 即可。
- 若网关要求 `api-key` / `x-api-key` 这类非标准头：关掉 Bearer，在自定义请求头填 `{"api-key":"你的密钥"}`。
- 手机访问电脑上的本地服务：桌面端可直接用 `127.0.0.1`；Android 模拟器用 `10.0.2.2`，真机用局域网 IP，且电脑需监听 `0.0.0.0` 并放行防火墙。

## 三、跑起来

```bash
flutter pub get
# 首次需生成各平台工程目录（骨架只含 lib/ 与配置文件）
flutter create --platforms=android,ios,windows,macos,linux .
flutter run                  # 选手机或桌面设备
flutter build apk
flutter build windows
```

桌面端需 Visual Studio（Windows）或 Xcode（macOS）。

**Windows 解压即用版**（绿色、免安装，见 `desktop/README.md`）：

```powershell
cd desktop
powershell -ExecutionPolicy Bypass -File .\build_portable.ps1
```

脚本自动完成 release 构建并把产物压成 `desktop/AIChat_Portable.zip`；解压后双击 `Run.bat` 即可用。当前源码包不含已编译 exe（沙盒无 Windows + Flutter SDK，无法交叉编译），脚本是补齐这一步的最短路径。

**Android 用 http:// 明文地址**（本地 Ollama / LM Studio 常见）：在 `android/app/src/main/AndroidManifest.xml` 的 `<application>` 上加 `android:usesCleartextTraffic="true"`；iOS 的 ATS 同理需配置例外，或干脆给本地服务配 HTTPS。

启动后：左侧「接入点」→ 添加 → 填表 → 点「拉取模型列表」选模型 → 保存 → 点「测试连接」验证 → 回「聊天」页发消息。建议先测连接再聊天，测试会把服务端返回的错误原文展示出来。

## 三·补、侧边栏布局（手机桌面一致）

```
┌──────────── 屏幕宽 50% ────────────┬──────── 屏幕宽 50% ────────────┐
│  侧栏左半        │   侧栏右半         │                              │
│  切页按钮        │   会话标题按钮      │        会话界面               │
│  聊天            │   会话 1           │        （或接入点 / 帮助页）    │
│  接入点          │   会话 2           │                              │
│  使用帮助        │   会话 3 …         │                              │
│  [独立滚动]      │   [独立滚动]        │                              │
└──────────────────┴────────────────────┴──────────────────────────────┘
```

- **展开**：侧栏占屏幕一半，另一半留给会话界面；侧栏内部再左右对半，左边是切页按钮，右边是会话标题按钮，点一下即切换会话。
- **对齐但分开滑动**：两栏 header 同为 56px、按钮行同为 48px、从同一高度起排，视觉对齐；但各自持有独立的 `ScrollController`，滑动会话栏时切页栏完全不动。
- **标题过长**：单行省略（悬停 / 长按显示全称），列表本身可滚动，会话多了不会挤爆布局。
- **收起**：侧栏变成 60px 宽的一列小正方形（40×40）——上方三个切页方块，下方每个会话一个编号方块，**直接点就能快速切换会话**，不用先展开；底部 `+` 方块新建会话。
- 窄屏（手机）默认收起、宽屏（桌面）默认展开，可随时手动切换。桌面端支持鼠标滚轮 / 拖拽滚动两栏。
- 面板切换用 `IndexedStack` 保留各页状态；切会话靠不同 key 重建聊天页，消息按会话 id 存本机，来回切不丢记录；换接入点或改配置时才清空旧上下文。
- 会话管理：右侧栏顶部 `+` 新建；标题默认取第一条消息前 14 字；长按会话按钮（含收起态方块）可重命名、删除。

## 三·补二、开发者模式与 AI 直接控制

### 开发者模式

侧栏第四项进入编辑态，**左侧栏本身就是实时预览**：

| 能调什么 | 怎么调 |
| --- | --- |
| 界面占比 | 滑块调侧栏占屏幕宽、侧栏内左栏占比、收起宽度；也可直接拖拽两条分隔线 |
| 按钮大小 | 行高、小方块、标题栏高、图标、字号、圆角，六个滑块 |
| 按钮位置 | 点侧栏上任意元素选中（或下拉选），调 X / Y 偏移，可一键归零 |
| 显示文字 | 所有界面文案逐条编辑，key 对应界面位置 |
| 主题配色 | 8 个预设主色 + 明暗模式（跟随系统 / 浅色 / 深色） |
| AI 控制开关 | 是否允许模型直接改界面与会话 |

- **保存并生效**：写盘 + 立即应用到全局配置（主题也即时刷新），并回到聊天页
- **取消** / 切走页面：草稿作废，回滚到上一次保存的配置
- **恢复默认**：只重置草稿，还需点保存才生效

### AI 直接调整

开启「允许 AI 直接调整」后，每次请求会在 `messages` 首位注入一条 system prompt，列出可用命令、当前界面状态和会话序号表。模型在回复里输出一个 ` ```ai-cmd ` JSON 数组代码块，App 在流式结束后解析、剥离代码块、执行命令，并把结果摘要追加到气泡里。

```
用户：把侧栏调到 60%，换成蓝色主题，删掉第二个会话
模型：```ai-cmd
      [{"action":"set_sidebar_ratio","value":0.6},
       {"action":"set_theme_color","color":"蓝"},
       {"action":"delete_session","index":2}]
      ```
      已调整。
App：剥离代码块 → 依次执行 → 界面立即变成 60% 侧栏 + 蓝色主题 → 显示三条 ✓ 结果
```

可用命令覆盖：会话增删改切、全部尺寸/占比/偏移/文案参数、主题主色与明暗模式、展开收起、页面跳转、开发者模式开关。

**为什么不依赖 function calling**：自定义接入点可能是本地 Ollama / 自建网关，`tools` 支持参差不齐。用「prompt 约定 + 代码块解析」不挑服务端，任何 OpenAI Chat Completions 兼容端点都能用；代价是每次请求多带一段 system prompt（可在开发者模式关掉）。

**安全边界**：命令白名单执行，未知 action 直接丢弃；数值统一 clamp 到合法区间；用户没明确指定序号或标题时 prompt 明确禁止删除会话；删除不弹确认但会在气泡里列出被删标题。命令改动与开发者模式共用同一份 `UiConfig`，写盘后下次启动保持。

## 四、架构

```
main.dart            入口 / ValueNotifier<UiConfig> 全局配置 / 主题即时刷新
shell.dart           半屏双栏侧边栏（独立滚动）、收起小方块、IndexedStack、帮助页、AI 命令执行引擎
dev_editor.dart      开发者模式编辑面板（占比/尺寸/位置/文案/主题/AI 开关，草稿预览）
dev_config.dart      UiConfig 模型 + 持久化 + DevSelectable 可选中元素包装
ai_commands.dart     AI 控制协议：命令表、system prompt 生成、代码块解析、颜色解析
chat_page.dart       聊天界面 / 流式拼接 / 命令块剥离与执行 / 按会话读写消息
chat_store.dart      多会话持久化（会话列表、消息、标题、当前选中）
providers_page.dart  接入点列表、增删改、设为当前、测试连接、编辑表单（含模型列表拉取）
provider_store.dart  SharedPreferences 本地持久化（接入点列表 + 当前选中）
llm_client.dart      地址规范化、/models 拉取、请求头组装、SSE 解析、错误分类
desktop/             Windows 解压即用版一键构建脚本与说明
        ↓ POST <自定义地址>/chat/completions  (stream: true)
        ↓ GET  <自定义地址>/models           (拉取模型列表)
使用者自己的服务
```

**模型列表拉取**：把服务地址规范化成根地址后拼 `/models`，取 `data[].id` 去重排序；用同一套 Bearer / 自定义请求头鉴权，编辑页无需先保存即可拉取，选中后自动填入模型名输入框。仍保留手填，兼容不提供 `/models` 的服务。

**会话持久化**：`chat_sessions_v1` 存会话 JSON 数组（id / title / messages / createdAt），`active_session_id` 存当前选中。发送结束与页面销毁时各写一次盘，标题从第一条用户消息自动生成。数据量大后可换 drift / sqflite。

**多轮上下文**：每次请求把完整 `messages` 历史数组再发一遍，没有额外状态。
**流式输出**：请求带 `stream: true`，按行读 SSE 的 `data:`，取 `choices[0].delta.content` 追加到界面，遇 `[DONE]` 结束；同时兼容少数网关返回 `message.content`、以及 `content` 为多模态分片数组的情况。
**停止生成**：`CancelToken.cancel()`，避免后台继续产生 Token。

## 五、自定义接入专属踩坑清单

- `401`：Bearer 开关没对、Key 错，或该用自定义头却用了默认鉴权。
- `404 model not found`：模型名与服务端不一致；也可能是地址少填了 `/v1` 那一层。
- 响应结构不像 OpenAI 兼容接口：确认服务端走的是 Chat Completions 协议，而不是 `/responses` 或私有协议。
- 拉取模型列表失败：服务端不一定实现 `GET /models`（尤其自建网关未开模型列表），此时手填模型名即可；也可能是该端点要求与 `/chat/completions` 不同的鉴权，检查自定义请求头。
- 流式「卡住不吐字」：`Accept: text/event-stream` 没被服务端接受、或中间 Nginx 开了 `proxy_buffering`；自建网关要关掉缓冲。
- 中文乱码 / JSON 解析失败：TCP 分片会切断字符和行，必须用 `utf8.decoder` + `LineSplitter`（骨架已处理），不要对每个 chunk 直接 `utf8.decode`。
- 超时：SSE 是长连接，`receiveTimeout` 给到分钟级。
- 推理模型只在 `reasoning_content` 里输出思考过程、`content` 为空：骨架只渲染 `content`，需要展示思维链时自行扩展解析。
- 计费：输入 / 输出 Token 分别计价，长会话把全部历史带上会越来越贵。

## 六、密钥边界（重要）

本骨架是**自用 / 练手**形态：Key 只存本机，App 直连使用者自己的服务。适合个人设备使用。若要对外分发给其他使用者、且由你统一提供模型额度，则需要加一层你自己的后端代理，把额度 Key 放后端，客户端只连你的服务——同时获得限流、用量审计、模型降级能力。

## 七、进阶路线

1. 会话数据量大后把 SharedPreferences 换成 drift / sqflite，加会话搜索与置顶。
2. 拉取模型时顺带展示 `owned_by` / 上下文长度等元信息，或缓存列表避免每次点拉取。
3. 每个接入点单独配置 system prompt、上下文条数上限、`max_tokens`。
4. `stream_options: {include_usage: true}` 统计每次 Token 消耗。
5. 加代码高亮、公式渲染、一键复制代码块。
6. 后端代理层 → 再考虑知识库问答（RAG、向量库）、工具调用、联网搜索。
7. 超宽屏（>1600px）可给侧栏加最大宽度上限，或改成可拖拽调节比例。

## 八、备选技术栈

- **Tauri 2 + React/TypeScript**：桌面包体小、内存省，也能出移动端。
- **React Native / Expo + Electron**：JS 生态最丰富，但移动与桌面是两套代码。
- **纯 Web（Next.js）**：最快验证想法；浏览器直连自定义端点需注意 CORS，浏览器 `EventSource` 也不支持自定义 Header，通常要用 `fetch` 手动解析流。

> 骨架未做真机编译验证，首次 `flutter pub get` 后若提示版本差异按提示微调即可。
