# L-Grid

<img src="Resources/AppIcon.png" width="120" align="right" alt="L-Grid 图标">

macOS 26 移除启动台（Launchpad）后的全屏应用网格替代品。启动即显示全屏面板，支持搜索、拖拽排序、文件夹、分页、全局快捷键和旧 Launchpad 布局导入。

纯 SwiftPM 项目，不依赖 Xcode，只需要 Command Line Tools（Swift 6）。

## 功能

- 全屏应用网格：列 × 行可调（3–12 列、3–8 行），图标随屏幕自动缩放。
- 搜索：中文全拼、拼音首字母、英文缩写和去空格变体；防抖延迟可配置。
- 拖拽排序、建文件夹、拖到 Dock；拖到屏幕左右边缘自动翻页。
- 全局快捷键呼出（Carbon 注册，默认关闭）与开机自启动。
- 导入旧启动台 sqlite 布局，支持布局导出 / 导入备份。
- 右键打开、在访达中显示、隐藏、移到废纸篓、重命名、解散文件夹。
- 布局变更立即原子落盘；新装 / 卸载应用自动同步到网格。

## 构建与运行

要求 macOS 14+、Swift 6（Command Line Tools 即可）：

```bash
./build-app.sh          # 构建 + 打包 L-Grid.app
./build-app.sh source   # 生成 GPL 源码包
make run                # 打包并启动
make build              # 仅编译
```

单元测试（纯逻辑层）：

```bash
make test   # 自动探测 Testing 插件，CLT 和 Xcode 都能用
```

> 只装了 Command Line Tools（没有 Xcode）时，SwiftPM 加载不了 `TestingMacros` 插件，
> `swift test` 要附加 `-load-plugin-library` 参数；`make test` 会自动处理。

> 同理，CLT 工具链不含 `SwiftUIMacros` 插件，**`@State` 不可用**（`@StateObject` / `@FocusState` /
> `@ObservedObject` 正常）。本项目里所有局部状态都用 `@StateObject` + `ObservableObject` 承载。

## 使用

| 操作 | 说明 |
|---|---|
| 启动应用 | 直接显示面板 |
| 点击 Dock 图标 | 切换面板显示；图标可拖到 Dock 原火箭位 |
| `⌥ Space`（默认，设置里开启） | 全局快捷键呼出/关闭；Carbon 注册，不需要辅助功能权限 |
| `Esc` | 有搜索词先清空，无词关闭面板 |
| 回车 | 打开首个搜索结果 |
| `←` `→` / `PageUp` `PageDown` / 滚轮 | 翻页（滚轮带阈值，避免一格一格翻） |
| 拖动图标 | 排序；拖到屏幕左右边缘自动翻页 |
| 拖到另一个图标上 | 建文件夹；拖到文件夹上加入该文件夹 |
| 拖到 Dock | 剪贴板里带 .app 文件 URL，程序坞可直接接收 |
| 右键图标/文件夹 | 打开、在访达中显示、在布局中显示、隐藏、移到废纸篓、重命名、解散文件夹 |
| `⌘ ,` / 面板右上角齿轮 | 打开设置；打开前会先收起全屏面板 |
| 面板内捏合 | 关闭面板；需先在 系统设置 → 触控板 → 更多手势 关闭系统「App」手势 |

### 设置项

- **搜索**：防抖延迟 0–500ms（默认 120ms）；排序方式（手动 / 最近使用 / 使用频率，只有手动排序支持拖拽整理）。
- **网格**：列数 3–12、行数 3–8，页容量 = 列 × 行；图标大小随屏幕自动缩放，改完立即重排布局。
- **快捷键**：全局呼出快捷键默认关闭；开启后点按钮录制新组合键（需带 ⌘/⌥/⌃/⇧，Esc 取消）。
- **启动**：开机自动启动开关（`SMAppService` 登录项）；启动应用后是否自动关闭面板。系统要求批准时，到 系统设置 → 通用 → 登录项 允许。
- **外观**：是否覆盖菜单栏（覆盖菜单栏会连带覆盖程序坞，这是系统限制）。
- **布局**：导出/导入布局备份、导入旧启动台数据库、恢复默认排列。
- **已隐藏的应用**：恢复显示被隐藏的 app。

## 架构

```
Sources/
├── App/main.swift              # 纯 AppKit 入口（main.swift 顶层代码，不用 @main）
└── GridCore/                   # 逻辑库（可单测）
    ├── AppDelegate.swift       # 组装：面板控制器 + 快捷键 + 后台扫描 + 主菜单
    ├── AppEnvironment.swift    # 全局共享的设置与视图模型
    ├── GridViewModel.swift     # 状态：应用列表、搜索、布局、分页、拖拽落点
    ├── Config/AppSettings.swift       # 持久化设置（防抖、列 × 行、排序、快捷键、外观…）
    ├── Config/HotKeyManager.swift     # 全局快捷键（Carbon RegisterEventHotKey，默认关闭）
    ├── Config/LaunchAtLogin.swift     # 开机自启动（SMAppService 登录项）
    ├── Panel/
    │   ├── GridPanel.swift            # 全屏 NSPanel（压菜单栏、Esc 兜底）
    │   ├── PanelController.swift      # 预建面板；显示/隐藏；透明度淡入；翻页键、滚轮、捏合关闭
    │   └── SettingsWindowController.swift # 设置窗口（普通 NSWindow）
    ├── Apps/
    │   ├── AppInfo.swift              # 应用模型
    │   ├── AppScanner.swift           # 枚举 /Applications 等（后台线程）+ 安装卸载监听
    │   ├── IconCache.swift            # 图标磁盘缓存 + NSCache 内存缓存（统一 160px 渲染）
    │   └── UsageTracker.swift         # 最近使用 / 使用频率统计
    ├── Search/
    │   ├── Pinyin.swift               # CoreFoundation 转写：全拼 + 拼音首字母
    │   └── SearchIndex.swift          # 预生成 token：全名/去空格/缩写/拼音
    ├── Layout/
    │   ├── LayoutModel.swift          # 页 / 文件夹 / 隐藏项模型（兼容 v1 文件）
    │   ├── LayoutStore.swift          # 布局 JSON 持久化（后台队列原子写）+ 导入导出
    │   ├── LayoutMutations.swift      # 纯函数操作：移动/建夹/合并/分页/同步
    │   ├── DragPayload.swift          # 拖拽数据与落点意图
    │   └── LegacyLaunchpadImporter.swift # 导入旧启动台 sqlite 布局库
    └── UI/
        ├── GridRootView.swift         # 毛玻璃背景 + 搜索 + 列 × 行网格 + 页码
        ├── AppCell.swift              # 应用格子 / 文件夹格子 / 3×3 预览
        ├── DragSupport.swift          # AppKit 拖拽源与落点（可拖到程序坞）
        ├── FolderOverlayView.swift    # 文件夹展开层
        └── SettingsView.swift         # 设置页
Tests/GridCoreTests/                   # 搜索 / 布局 / 持久化 / 旧库导入 / 快捷键 / 网格尺寸的单元测试
Resources/
├── Info.plist                   # bundle 元数据（版本、图标名）
├── AppIcon.png                  # 图标源图（1024px）
└── AppIcon.icns                 # 打包进 .app 的图标
Scripts/
└── make-icon.swift              # swift Scripts/make-icon.swift Resources/AppIcon.png
```

> 图标是脚本画出来的：改颜色/形状就改 `Scripts/make-icon.swift`，重新生成 PNG 后用 `sips` + `iconutil`
> 打成 .icns。

## 设计要点

1. **性能**：图标按需加载 + 磁盘/内存双层缓存；扫描全在后台线程；呼出动画只做容器层透明度（不做全屏缩放，避免逐帧重算毛玻璃模糊）；布局写盘不占主线程。
2. **输入**：Enter 一次打开首个结果；Esc 有词先清空、无词关闭；不做全局输入监听（快捷键用 Carbon 注册）；面板内捏合关闭需先关闭系统「App」手势。
3. **持久化**：布局变更立即原子落盘（后台队列）；新装 app 自动追加、卸载自动剔除；支持导出备份。
4. **分发**：不进 App Store；Developer ID + 公证。

## Roadmap

- [x] 骨架：全屏面板 + 网格 + 搜索 + 快捷键 + 布局持久化
- [x] 拖拽排序 / 文件夹 / 分页（滚轮 + 方向键 + 边缘自动翻页）
- [x] 搜索防抖可配置 + 拼音索引（全拼 / 拼音首字母 / 缩写 / 去空格变体）
- [x] 全局快捷键呼出（Carbon 注册，默认关闭）+ 面板内捏合关闭（local monitor）
- [x] 导入旧 Launchpad 布局数据库（一键还原旧分组）
- [x] Core Animation 渲染路径（容器层透明度淡入，不做缩放/逐项动画）
- [x] 右键卸载、隐藏应用、Dock 拖入支持
- [x] 列 × 行网格密度、开机自启动、网格底部避让程序坞
- [x] 呼出性能：预建面板、后台落盘、图标预热与内存同步出图
- [x] 视觉整理：搜索框、页码、图标尺寸、文件夹玻璃层
- [ ] 多 Space / 多显示器同时呼出（当前只覆盖鼠标所在屏幕）
- [ ] Developer ID 签名 + 公证 + 官网分发

## 测试

- 自动化验证跑 `swift build`、`make test` 和 `./build-app.sh`。
- 当前单元测试 38 个，覆盖搜索、布局持久化、布局操作、扫描结果对齐、旧库导入、快捷键和网格尺寸；不包含 UI 测试。
- UI、快捷键、面板内捏合关闭、拖拽、开机自启（系统登录项）需要在真实桌面会话里手动验收。

## 许可证

[GNU General Public License v3.0](LICENSE)，版权 © 2026 Thunder。对外分发二进制时需同时提供对应源码。
