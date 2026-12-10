# AppKit 迁移

目标是完整移除应用及其界面依赖中的 SwiftUI 使用，用 AppKit 保留现有功能、快捷键、多窗口、语言切换和 macOS 27 液态玻璃设计。迁移期间允许旧界面通过临时适配层继续运行；存在适配层时不算完成。

## 当前状态

- 诊断窗口已改为 `NSWindowController` 和原生 AppKit 控件，入口直接打开原生窗口，不再创建 SwiftUI Scene。
- 工具栏使用 `NSGlassEffectView`，macOS 27 启用交互响应；表格复用可见行，数字使用等宽数字字体。
- 本地化核心 `L10n.swift` 不再依赖 SwiftUI；`L10nSwiftUI.swift` 已删除。
- 诊断报告的数据模型通过明确的更新回调刷新原生控件；关闭窗口停止采样任务。
- 分屏几何、分隔条鼠标拖动、pane 移动/缩放、焦点框与落点高亮已由 `PaneWorkspaceView` 管理；调整分屏只改变 AppKit frame，松手才发布一次布局模型。
- `TerminalHostView`、`TerminalFindBar`、`TerminalHelpBar` 和终端停车区本体已移除 SwiftUI；查找结果不重建终端 pane，隐藏 pane 停止 Vi 帮助栏轮询。
- 所有文件类型直接挂载 AppKit 窗格，主窗口直接持有 `PaneWorkspaceView`，文件宿主和分屏的 SwiftUI 适配已删除。
- 浏览器 pane 已使用原生 AppKit 导航、地址栏、进度与错误页，直接挂载长期保留的 `WKWebView`；本地 WebKit 回归验证页面加载、编辑地址时不被后台导航覆盖、语言切换和重挂载保留同一 WebView。顶栏和切换器直接读取浏览器 favicon。
- Debug 运行时已验证双栏终端、查找匹配计数、Esc 关闭后继续输入；明暗切换、嵌套分屏、跨 Tab 拖动和性能对比仍需验证。
- 查找栏长文本已改为单行滚动并通过编译；该修正及原生浏览器工具栏仍待最终视觉复核。最近完整 Debug 验证产物位于 `/tmp/qjiao-appkit-validation-products/Qjiao.app`，未覆盖工作区原 Debug 应用。
- 命令面板的输入、复用表格、行高亮、指针选择和键盘操作已改为 AppKit；结果由独立模型缓存，方向键不再重新筛选文件，现有 38 个命令 ID 完整保留。主窗口直接挂载面板并提供设置窗口动作和焦点恢复。
- 命令面板回归已验证键盘导航不重复筛选、先关闭再执行、Esc 清空/关闭、真实 Git 忽略与前 50 个结果、匹配高亮和停止刷新；最终外观及主窗口焦点联动尚待应用内验证。
- 笔记面板已由 `NoteEditorView` 管理，保留自动保存、输入法、撤销和本地查找；侧栏只持有笔记模型，不观察逐字输入。切换项目清空旧撤销栈，并丢弃模型已切换后到达的旧编辑事件。由原生右侧栏直接挂载。
- 任务面板已使用 `NSCollectionView` 双列网格复用卡片，运行状态、端口入口、菜单与折叠均为 AppKit；运行模式与状态、任务分组配置已拆出界面文件，脚本引擎移除未使用的 SwiftUI 导入。由原生右侧栏直接挂载。菜单独立捕获原动作，项目或任务目录已变化时不执行旧动作。
- 系统面板已使用 AppKit 指标行、原生绘制曲线/圆环、复用站点表格和站点编辑 sheet；实时采样只由系统面板的绑定层和原生面板接收。模型惰性持有且不向父侧栏转发逐字/采样更新；普通采样不重建正在展开的间隔菜单。由原生右侧栏直接挂载。
- 系统回归在真实窗口验证 200 个站点只保留 11 个可用行视图、滚动、自适应 IP 换行、关闭检测隐藏列表、菜单复用目标、复制和编辑草稿/提交/取消；未替代完整应用中的外观与真实网络采样检查。
- Info 面板已改为原生标题区和 `NSTableView`，任务每行复用两张 `NativeTaskCardView`；Agent、工具、进程和端口共用同一滚动区。工具按钮使用 `NSGlassEffectView`，进程和工具菜单捕获原目标，切换会话后丢弃旧的终止 / 运行动作。父侧栏只接收端口变化以更新任务绑定，不观察全部采样。
- Info、Files/CWD 与 Project 均已不再经过旧 SwiftUI 宿主；共享进程/端口行（`InfoPanelLegacyRows`）、旧图标包装（`ProjectIconLegacyPreviews`）与 `RightSidebarLegacyContent` 已删除。
- Project 面板（`NativeProjectPanelView`、`NativeProjectHeaderView`、`NativeProjectPackageView`、`NativeProjectLaunchers`）已全部转为 AppKit，直接复用原生项目图标选择器、液态玻璃工具按钮、`NativeTaskCardView` 双列网格及 `SessionInfoProcessView`/`SessionInfoPortView`，保留项目名/描述与版本号内联编辑、SemVer 递增与 Git Tag、Launchers 拖拽重排及 5 类内联编辑。
- 文件与前台应用图标已由 `NativeIconViews` 中的 `NSImageView` 管理。Material / Terminal 图标目录、图像缩放及旧桥接 `MaterialFileIconView.swift` / `TerminalAppIconView.swift` 已完成清理。
- 最新 Info 窗口回归已通过，200 个任务、1000 个进程和 200 个端口只保留 13 个可见行，覆盖双列、采样保留实例、折叠恢复、菜单目标、语言、隐藏轮询及 Project 共享行高度；截图已复查标题、PID 与路径完整显示。原生图标回归也已通过，覆盖缓存、深色资源、模板着色、低对比图标轮廓及缺失资源回退。
- 十六进制 pane 的查找 / 替换工具条、单行输入、编辑器宿主、保存状态与冲突提示均改为持久 AppKit 视图。主工作区通过 `FilePaneSurface` 直接创建原生 pane。旧文件宿主的十六进制桥接已删除。
- `FileTab`、`EditorState`、查找动作及十六进制搜索类型已从 SwiftUI 文件拆出。搜索按查询、模式、大小写和数据版本校验结果；共享搜索任务不会被过期调用方取消。输入使用独立 `NSTextView`，支持组合输入和局部快捷键；隐藏或换宿主时释放回调。
- 修正变长十六进制替换的撤销范围，批量替换保持一个撤销组，确认期间数据或搜索条件变化时丢弃旧替换。模型回归验证实际保存、撤销 / 重做、搜索取消与数据竞态；真实窗口回归验证滚动 / 选区恢复、输入法、快捷键、窄栏菜单、宿主交接及原生路由。
- 此前 UI 自动审批限制已恢复，相关测试已实际执行。原生源码、十六进制、文件占位页与模型依赖清理后的整应用 Debug 已构建通过，产物位于 `/tmp/qjiao-appkit-validation-products/Qjiao.app`。
- 无法读取或过大的文件直接挂载原生占位页，不再创建文件内容的 NSHostingView；语言切换更新同一标签。三个 AI 任务状态模型和 Sparkle 更新模型移除 SwiftUI 依赖，更新菜单暂留应用入口。
- 普通源码文件通过 `FilePaneSurface` 直接创建 `TextFilePaneView`，编辑器、提示与状态栏均为 AppKit。`SourceEditorHostView` 持久持有 STTextView 和滚动视图，独占当前文件的重载 / 跳转 / Markdown 同步回调；隐藏时提交组合输入并释放回调，旧宿主的晚到编辑与卸载不能影响新宿主。
- 旧 `SourceTextEditor` SwiftUI 适配已删除。`EditorFormatter` 与 `MarkdownSourceLine` 已拆为独立模型；原生底栏保留保存、自动保存、换行、脚本运行 / 停止和格式化，窄栏操作收进菜单。格式化期间的新编辑保留为冲突，不由完成回调覆盖。
- 本地 STTextView 的原生产品不再包含 SwiftUI 封装，后者改为单独的可选产品；Debug 应用的链接清单中已没有 `STTextViewSwiftUI`、`STTextViewSwiftUIAppKit` 或 `STTextViewSwiftUICommon`。源码改动与打包差异记录在 `Vendor/STTextView/KERO_PATCHES.md`。
- SVG 文件直接使用 `TextFilePaneView` 和原生预览画布。分栏拖动只更新 frame，松手保存旧偏好键。预览按文本变更更新，隐藏时暂停解码，语法暂时无效时继续显示最近一次有效图像。工具栏使用 `NSGlassEffectView`。
- Git Diff 的工具栏、加载骨架、冲突提示和空状态由 `DiffPaneView` 管理。已选中且有差异时才创建渲染宿主。切换标签保留 WebKit，回到标签时读取当前磁盘内容。Pierre 直接挂载原生 WKWebView，保留 1.5.0 的渲染脚本与编辑桥接。原生工作区直接创建 Diff 容器。离开标签时隐藏原 tile，留在当前窗口。关闭标签时回收视图。
- Markdown 预览使用原生 `NativeMarkdownPreviewView`。预览监听文本版本、路径和语言，隐藏时暂停文本渲染，恢复时更新到最新版本。主题与 HTML 分开更新，滚动同步只由当前宿主接收。Markdown 编辑、源码预览、分栏和模式切换均由 AppKit 挂载。所见即所得编辑器直接使用 MarkdownEngine 的 AppKit API，引擎核心不再导入 SwiftUI。隐藏状态栏时，模式和预览按钮移入原生玻璃控件。
- 图片查看器的单图、双图分割裁切和棋盘背景由 `NativeImageCanvas` 在固定视口内绘制。像素标尺和从标尺创建参考线的输入由 AppKit 处理，鼠标指示线单独移动。已有参考线、拖动预览和坐标气泡由 AppKit 绘制。拖动只在松手时发布列表变化，保留吸附、锁定和拖出删除。缩放、平移、双击复位与右键菜单使用本地 AppKit 事件，移除该查看器的全局滚轮监听。双图分界、文件选择、拖放和剪贴板导入也由 AppKit 处理，两侧信息及导入占位采用原生液态玻璃。原生工具栏复用右键菜单动作，窄窗格用更多菜单保留全部入口。`ImageFilePaneView` 直接管理布局、输入与文件更新。鼠标移动只更新标尺指示和参考线。改名或外部覆盖时复用窗格及其缩放、对比和标尺状态。Image Build 从图片查看器与文件树打开同一套原生 AppKit 工作表，使用原生液态玻璃标题区和异步缩略图。编码、压缩与导出沿用原有批处理接口。
- Ctrl-Tab 的预览面板、卡片、滚动和输入切换使用 AppKit。原生液态玻璃面板对窗口其他区域透明且不截获点击。滚动只复用可见卡片，终端快照按可见范围读取，惰性终端保持未启动。主窗口直接挂载该切换器。
- 应用启动、主窗口创建与恢复、设置窗口和菜单栏由 AppKit 管理。每个主窗口只创建一个 `TerminalManager`，原生命令按当前按键窗口校验和路由。窗口红绿灯布局和设置窗关闭前的编辑清理由 AppKit 生命周期触发。
- 设置窗口内容（`NativeSettingsView`、`NativeSettingsForm`、`NativeSettingsGeneralPages`、`NativeSettingsToolPages`、`NativeCustomThemeSheet`）已全部迁移为原生 AppKit：保留全部 8 个分类页、等宽数字滑块与步进器、条件视觉效果与自动保存延迟行、自定义主题实时预览与取消回滚、`kero.apiKey.noAutofill` 自动填充防护、Sparkle 更新按钮、悬浮工具提示及语言实时切换；`SettingsView.swift`、`CustomThemeViews.swift` 与 `WindowDragArea` 已删除，`QjiaoWindowContent.swift` 不再导入 SwiftUI。
- `NativeMainWorkspaceView` 直接管理窗格、终端停车区、Ctrl-Tab、命令面板与空状态的布局和生命周期。侧栏宽度连续拖动只更新 AppKit frame，松手才写原有偏好键，失焦可回退。顶栏和侧栏使用独立的原生提示面板，避免被各自宿主裁切。
- 页面顶栏直接挂载 `NativeMainHeaderView`。标签选中使用原生液态玻璃，横向滚动、弹性压缩和换行视口只挂载可见项。AppKit 处理标签重排、拖入窗格、行内重命名、关闭和上下文菜单。标签总览由原生弹出面板和复用表格管理，只为可见终端读取详细信息。
- 左侧项目栏由 `NativeProjectSidebar` 管理。滚动复用可见行，由侧栏统一更新可见行的 Agent 和任务状态。项目与分组选中态使用 AppKit 液态玻璃，键盘及菜单入口沿用现有项目模型。保留归档搜索、行内编辑项目、拖动排序与跨分组分配。分组改名使用原生工作表。
- 左侧项目栏与右侧 Project 图标入口共用 `NativeProjectIconPicker` 工作表。标题区使用原生液态玻璃，预置和 SF Symbols 网格复用可见单元格，图标预览共用 AppKit 缩略图。文件选择、投放、粘贴及裁剪先写临时草稿，应用时才替换托管文件，取消会清除草稿。
- 右侧栏的顶部标签、上下分栏、底部标签和面板生命周期改由 AppKit 管理。顶部标签共用一层原生液态玻璃，分栏拖动只调整 frame，松手才保存比例。Project、Info、Files / CWD、Git 与底部系统、任务、笔记均已直接挂载原生 AppKit 视图，旧右侧栏宿主桥接已删除。文件树打开 Image Build 直接呈现 AppKit 工作表。
- Files / CWD 面板（`NativeFileTreePanelView`）已移除 SwiftUI，标题栏、筛选栏、排序菜单、搜索/Tree 切换、⌘F 三态路由（按窗口隔离）、首字母定位、Space Quick Look 触发、缩略图预览跟随及行内输入法/Esc 取消竞态修复均由 AppKit 管理；`NativeFileTreeTable` 支持标准 Edit 菜单全选/复制/粘贴路由。
- Files 的项目搜索由 `NativeFilesFindView` 管理。搜索/替换字段和匹配操作使用 AppKit，`NSTableView` 复用可见行，增量结果合并刷新且保留滚动位置。现有 Files 标题栏和 ⌘F 路由仍通过 FileTreePanel 接入。
- Git 历史提交的编辑入口直接呈现 AppKit 工作表。标题区使用原生液态玻璃，消息正文与提交输入框共用原生文本编辑器。保存前核对仓库、分支与 HEAD，编辑 HEAD 消息或作者时保留暂存区。
- Git 变更、冲突、提交历史与历史文件改由 `NativeGitListView` 复用表格统一滚动。保持独立暂存/未暂存行、组折叠、筛选、右键操作与历史分页。状态变化时保留滚动锚点，列表以外的状态更新无需重建列表数据。
- Git 标签直接挂载 `NativeGitPanelView`。分支和远程菜单、提交区、操作日志、筛选、失效状态和丢弃确认使用原生控件。仓库切换重置草稿及撤销上下文。丢弃确认继续使用分支、HEAD、文件身份和修改时间快照校验。
- Batch 4 清理完成：`VisualEffectView.swift`、`SidebarChrome.swift` 与 `L10nSwiftUI.swift`、`MaterialFileIconView.swift`、`TerminalAppIconView.swift` 已删除；`MacTooltip.swift`、`FileTreeFont.swift`、`SidebarTypography.swift`、`Theme.swift`、`TerminalManager.swift` 移除所有 `import SwiftUI` 与 SwiftUI 桥接代码。
- 本地 Vendor 链接依赖已清理：`STTextView` 移除 `STCompletionViewController.swift` 中未使用的 `import SwiftUI`（记录于 `Vendor/STTextView/KERO_PATCHES.md`）；`Vendor/libghostty-spm` 将 SwiftUI 封装拆分到可选 `GhosttyTerminalSwiftUI` 产品并移除未使用的 `MSDisplayLink` 依赖（记录于 `Vendor/libghostty-spm/QJIAO_PATCHES.md`）。`kero/` 与应用链接的本地 Vendor 目标均已零 `SwiftUI` 导入。
- Release 构建产物经 `otool -L` 与 `nm -u` 检查，确认零 `SwiftUI.framework` 动态链接且零 SwiftUI 符号；完整应用运行期 `heap` 验证零应用创建的 `NSHostingView` / `NSHostingController`（仅系统 macOS 27 AppKit 内部 `_NSCoreHostingView`）。
- 视觉与交互一致化打磨完成：修正左右侧栏选中页签/分组前景色与圆角胶囊数字角标（`NativeSidebarButton`、`NativeRightSidebarChrome`、`NativeProjectSidebar`）、编辑器/AI 工具按钮文字垂直居中与细分割线（`SidebarToolsView`）、Package 包名截断与版本步进器对齐（`NativeProjectPackageView`）、Project 面板单列透明脚本行（`NativeTaskCardView`、`NativeProjectPanelView`）、System 圆环左缘裁切及折线滚动条重叠（`SystemPanelView`、`SystemPanelCharts`、`SystemPanelRows`）、空状态页液态玻璃主按钮（`NativeWorkspaceEmptyView`）、Files 顶级目录 Material 图标误用 `folder-root` 问题（`NativeFileTreeCell`）及 Git `"变更 263"` 分组标题截断问题（`GitListCell`）。
- 批次 5 整应用验收、液态玻璃/辅助功能核查及同负载前后性能对照（`12169d0` 基线 Release vs 迁移后 AppKit Release）全部完成，结果见文末对照表。

## 剩余迁移范围

| 范围 | 状态 |
| --- | --- |
| 窗口内容 | 已完成（主工作区、左右侧栏、设置窗口、诊断窗口） |
| 主工作区 | 已完成（分屏缩放、标签条、终端/浏览器/源码/Markdown/十六进制/图片/Diff 窗格与实机液态玻璃） |
| 右侧栏 | 已完成（Project、Info、Files / CWD、Git、System、Tasks、Note） |
| 共享状态 | 已完成（全 `kero/` 零 SwiftUI 导入及宿主封装） |
| Vendor | 已完成（`GhosttyTerminal` 与 `STTextView` 剥离 SwiftUI 封装及 `MSDisplayLink`；Release 二进制零 `SwiftUI.framework`） |

## 完成验证

- 应用源码（`kero/`）、参与构建的 Vendor 目标和实际运行视图树中无应用创建的 SwiftUI 视图、`NSHosting` 容器及临时适配层；AppKit 系统控件内部 `_NSCoreHostingView` 按系统实现记录。
- Debug 与 Release（Xcode beta SDK `MacOSX27.0.sdk`）构建通过，独立组件回归全部 `PASS`，完整应用实机截图与浅色设置窗口复核通过。
- 在同台机器（Apple M3 Pro，36 GB，macOS 27.2.1）完成 `12169d0` Release 基线与当前 AppKit Release 的冷启动、内存足迹、空载 CPU、交互负载、运行期 `heap` 及大目录文件树/Git/分屏拖动对比实测，未修改已安装 `/Applications/Qjiao.app` 内容与签名。

## 诊断窗口回归检查

在仓库根目录编译实际生产代码和测试入口：

```sh
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
xcrun swiftc -D DEBUG -parse-as-library \
  -module-cache-path /tmp/qjiao-appkit-module-cache \
  kero/DiagnosticsView.swift kero/RuntimeDiagnostics.swift \
  kero/SubprocessRunner.swift kero/L10n/L10n.swift \
  kero/L10n/zh-Hans.swift kero/L10n/ja.swift \
  scripts/run-appkit-diagnostics-tests.swift \
  -o /tmp/qjiao-appkit-diagnostics-tests
/tmp/qjiao-appkit-diagnostics-tests
```

测试使用临时诊断目录，覆盖报告新增/删除后的选择、读取失败、原生控件、语言切换、报告生成、刷新生命周期和窗口复用。玻璃外观及实际交互仍需运行时视觉检查。

## 原生分屏回归检查

```sh
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
xcrun swiftc -parse-as-library \
  -module-cache-path /tmp/qjiao-appkit-module-cache \
  kero/Panes.swift kero/PaneWorkspaceView.swift \
  kero/TabSplitDragController.swift kero/L10n/L10n.swift \
  kero/L10n/zh-Hans.swift kero/L10n/ja.swift \
  scripts/test-fixtures/PaneWorkspaceModels.swift \
  scripts/run-appkit-workspace-tests.swift \
  -o /tmp/qjiao-appkit-workspace-tests
/tmp/qjiao-appkit-workspace-tests
```

测试使用生产分屏树、几何和 AppKit 控件，用可计数视图隔离终端/文件后端。覆盖真实分隔条鼠标事件、拖动期间零模型发布、松手单次提交、视图复用、缩放、pane 移动/替换/删除、全局落点坐标和取消拖动。该测试不证明 Ghostty 渲染性能或完整文件/浏览器交互。

## 原生浏览器回归检查

```sh
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
xcrun swiftc -D WORKSPACE_BROWSER_TEST -parse-as-library \
  -module-cache-path /tmp/qjiao-appkit-module-cache \
  kero/Panes.swift kero/PaneWorkspaceView.swift \
  kero/TabSplitDragController.swift \
  kero/BrowserView.swift kero/BrowserPaneView.swift \
  kero/L10n/L10n.swift kero/L10n/zh-Hans.swift \
  kero/L10n/ja.swift \
  scripts/test-fixtures/PaneWorkspaceModels.swift \
  scripts/run-appkit-browser-tests.swift \
  -o /tmp/qjiao-appkit-browser-tests
/tmp/qjiao-appkit-browser-tests
```

WebKit 需要系统 WebContent/GPU 服务，受限沙盒中运行可能失败。测试使用非持久网站数据和内存 HTML，不访问外网；它不覆盖真实站点兼容性、所有键盘焦点时序和玻璃外观视觉检查。

## 命令面板与笔记回归

- `scripts/run-appkit-palette-tests.swift` 使用真实筛选模型、原生控件及 Git 子进程，隔离主题依赖；依赖项目锁定版本的 FuzzyMatch，模块和测试需使用同一 macOS SDK 编译。
- `scripts/run-appkit-note-tests.swift` 使用真实笔记模型、存储与 NSTextView，项目目录隔离到临时路径，覆盖光标与编辑器身份、项目切换时的晚到事件、输入法/撤销隔离、较短外部文本、收起保存和焦点范围内的快捷键。
- 这两组测试不代替完整应用内的外观、多窗口和焦点时序验证。

- `scripts/run-appkit-tasks-tests.swift` 使用原生卡片与集合视图，验证运行/停止/运行模式、复用后菜单绑定原任务、双列可见卡片、折叠后任务恢复时展开、缺少工具警告和空项目状态。脚本执行回调用记录器隔离，不实际启动工程任务。可见项和滚动检查需要 WindowServer；受限沙盒可能把测试窗口限制为零高度，不能据此判断真实布局。已在实际窗口中验证两列位置、滚动文档高度、折叠后文档收缩和可见项数量（200 个任务创建 12 个可见卡片）。

## 原生系统面板回归

`scripts/run-appkit-system-tests.swift` 使用生产快照、格式化、图形、表格、站点菜单和编辑 sheet，配合 `scripts/test-fixtures/SystemDependencies.swift` 隔离主题与设置。将 `SystemSnapshot`、`SystemReachabilityTypes`、`SystemPanelData`、`SystemPanelActions`、`SystemPanelCharts`、`SystemPanelRows`、`SystemSiteRowView`、`SystemSiteEditor`、`SystemReachabilityHeaderView`、`SystemPanelView` 及三份 L10n 文件一同用 `swiftc -parse-as-library` 编译；SDK 显式选择 Xcode beta 的 macOS 27.0，模块缓存使用 `/tmp/qjiao-appkit-module-cache`。真实窗口尺寸、可见行和 sheet 检查需要 WindowServer；测试入口运行 `NSApplication.run()` 事件循环，须确认打印末尾的 `PASS`，不能只依赖进程退出码。

测试动作均由记录器接收，不修改真实站点配置、剪贴板或访问网络；测试面板截图写入 `/tmp/qjiao-system-panel.png`，供紧凑布局检查。该截图不证明完整侧栏容器的玻璃外观，也不证明整应用性能收益。

## 原生 Info 与图标验证

`scripts/run-appkit-info-tests.swift` 使用真实表格、标题区、双列任务、工具玻璃按钮、进程 / 端口行、菜单和可见性轮询器，依赖 `scripts/test-fixtures/InfoDependencies.swift` 隔离设置与主题。编译时包含 `SidebarProbeTypes`、`AgentKind`、`AgentStatus`、`ProjectScriptRunState`、`TasksPanelTypes`、`NativeTaskCardView`、`SidebarVisiblePoller`、`SessionInfoTypes`、`NativeMenuAction`、`SessionInfoProcessView`、`SessionInfoPortView`、`SessionInfoHeaderView`、`SidebarToolsView`、`SessionInfoPanelView` 与三份 L10n 文件；可加入 `InfoPanelLegacyRows` 检查共享行适配的编译。

测试中的终止、复制、打开工具和端口网页都使用记录器，不实际执行这些动作。真实窗口检查需要 WindowServer，测试应运行至最后一行 `PASS`。截图写入 `/tmp/qjiao-info-panel.png`，标题与路径已复查，Project 共享行高度已由实际 NSHostingView 测量验证。完整应用中的明暗玻璃外观和真实会话切换仍需检查。

图标目录、原生视图与旧边界适配可以独立类型检查，不启动 UI：

```sh
qjiao_dev=/Applications/Xcode-beta.app/Contents/Developer
qjiao_platform=$qjiao_dev/Platforms/MacOSX.platform
qjiao_sdk=$qjiao_platform/Developer/SDKs/MacOSX27.0.sdk
export DEVELOPER_DIR=$qjiao_dev
xcrun swiftc -typecheck -sdk "$qjiao_sdk" \
  -module-cache-path /tmp/qjiao-appkit-module-cache \
  kero/ImageResizing.swift kero/MaterialFileIcon.swift \
  kero/TerminalAppIcon.swift kero/NativeIconViews.swift \
  kero/MaterialFileIconView.swift \
  kero/TerminalAppIconView.swift \
  scripts/test-fixtures/IconDependencies.swift
```

该类型检查与 `scripts/run-appkit-icon-tests.swift` 的原生图标回归均已通过；文件树和顶部标签条在完整应用里的尺寸与可访问性仍需检查。


## 原生十六进制回归

- `scripts/run-hex-model-tests.swift` 编译真实 `FileTab`、`EditorState`、`FindAction`、`HexSearchTypes` 与 L10n，使用 `scripts/test-fixtures/HexDependencies.swift` 隔离设置与主题。临时文件验证搜索语法、大小写、数据版本竞态、共享任务取消、变长单次与批量替换撤销 / 重做、过期确认拒绝、保存和独立字节通知。
- `scripts/run-appkit-hex-tests.swift` 在上述文件外加入 `HexEditor`、`PreferredScrollerScrollView`、`HexEditorHostView`、`HexSingleLineInput`、`HexEditorToolbar`、`NativeMenuAction`、`NativeFileStatusBars`、`HexFilePaneView`、`FilePaneSurface`，以及原生源码 pane 的依赖，使用实际 AppKit 窗口与事件循环验证。当前统一编译入口是 `scripts/build-appkit-file-tests.sh`，传入测试文件与输出路径可编译十六进制入口。SDK 显式选择 Xcode beta 的 macOS 27.0，并使用 `-default-isolation MainActor` 对齐项目设置。
- 两组回归均已运行至 `PASS`。窗口回归覆盖选区 / 滚动恢复、编辑器实例保留、查找替换焦点、组合输入、Command-G / Shift-Command-G / Option-Command-F / Command-E、窄栏菜单、过期宿主输入隔离、隐藏恢复及工作区直接原生路由，并检查文件读取失败的本地化占位页、实例复用、点击焦点及普通文本的旧路径保留。截图写入 `/tmp/qjiao-hex-pane.png`。
- 这些检查不替代完整应用的外部文件监视、冲突对话框、多窗口、明暗玻璃与性能对比。


## 原生源码回归

先按上面的 Debug 构建产出原生 STTextView 模块，再运行：

```sh
zsh scripts/build-appkit-file-tests.sh
/tmp/qjiao-appkit-source-tests
```

编译脚本默认复用 `/tmp/qjiao-appkit-validation-products` 中的原生 STTextView 对象，可用 `QJIAO_TEST_PRODUCTS` 指定其它构建产品目录。不会链接编辑器的 SwiftUI 包装目标。

`scripts/run-appkit-source-tests.swift` 使用真实 STTextView、文件模型、查找、滚动宿主与底栏，临时目录中实际执行格式化脚本。`SourceDependencies` 隔离主题、语法高亮后端与脚本终端启动；因此该窗口测试不证明 tree-sitter token 渲染和实际脚本终端集成，这些仍须在完整应用中验证。

已验证原生工作区路由、编辑 / 撤销 / 重做、系统查找条、选区和首次滚动恢复、较短文本重载、旧撤销清理、换行、运行 / 停止动作、格式化与并发编辑冲突、窄栏菜单、隐藏恢复和宿主回调交接。输入法组合文本在隐藏时仅提交一次、原生格式化快捷键、旧边界快捷键传播及重命名后的过期菜单隔离也已验证。最终源码窗口回归及十六进制整合回归均运行至 `PASS`，整应用 Debug 构建与临时应用签名验证通过。截图写入 `/tmp/qjiao-source-pane.png`；该测试不代替完整应用的玻璃外观和性能测量。


## 原生 SVG 回归

```sh
zsh scripts/build-appkit-file-tests.sh \
  scripts/run-appkit-svg-tests.swift /tmp/qjiao-appkit-svg-tests
/tmp/qjiao-appkit-svg-tests
```

测试使用真实 AppKit 窗口和临时 SVG，覆盖直接原生路由、玻璃工具栏、解析失败保留图像、隐藏期间暂停更新及恢复时读取最新文本、分栏拖动与双击复位、画布焦点、滚轮缩放、平移、原始尺寸与背景偏好。窗口截图位于 `/tmp/qjiao-svg-pane.png`。

## 原生 Diff 容器回归

先构建 Debug 应用，再运行：

```sh
zsh scripts/build-appkit-diff-tests.sh
/tmp/qjiao-appkit-validation-products/qjiao-appkit-diff-tests \
  -diffView.mode review
```

测试在临时 Git 仓库与实际 AppKit 窗口中验证延迟创建 WebKit、
首帧就绪回调、切换标签时保持挂载及滚动容器偏移、关闭后回收，重新选中时读取磁盘更新，以及真实 WebKit 消息处理器的编辑回调与保存。
测试窗口中的 WebKit 可能暂停虚拟行绘制，滚动检查在同一容器中加入固定高度的测试内容。完整应用的 Diff 虚拟列表仍需实机视觉验证。


## 原生 Markdown 预览回归

```sh
zsh scripts/build-appkit-file-tests.sh \
  scripts/run-appkit-markdown-preview-tests.swift \
  /tmp/qjiao-appkit-markdown-preview-tests
/tmp/qjiao-appkit-markdown-preview-tests
```

真实 WebKit 窗口覆盖连续编辑、主题更新、隐藏与恢复、移动文件后的相对图片、语言切换和滚动回调交接。


## 原生 Markdown 编辑器回归

先构建 Debug 应用并复用 MarkdownEngine 构建产物：

```sh
p=/tmp/qjiao-appkit-validation-products
zsh scripts/build-appkit-file-tests.sh \
  scripts/run-appkit-markdown-editor-tests.swift \
  "$p/qjiao-appkit-markdown-editor-tests"
"$p/qjiao-appkit-markdown-editor-tests"
```

测试用真实 TextKit 2 编辑器验证焦点归属、滚动恢复、编辑后立即隐藏时的文本提交、磁盘保存与重载，以及旧宿主无法覆盖新宿主的数据。


## 原生 Markdown 窗格回归

```sh
p=/tmp/qjiao-appkit-validation-products
zsh scripts/build-appkit-file-tests.sh \
  scripts/run-appkit-markdown-pane-tests.swift \
  "$p/qjiao-appkit-markdown-pane-tests"
"$p/qjiao-appkit-markdown-pane-tests"
```

真实窗口覆盖 Markdown 文件直接路由、编辑模式交接、预览实例复用、原生分隔条拖动与双击复位、窄窗格尺寸，以及隐藏状态栏时的原生液态玻璃控件。


## 原生图片画布回归

用 Xcode beta 的 Swift 编译 `NativeImageCanvas`、`NativeImageRuler`、`NativeImageGuides`、`ImageViewportTransform`、`ImageMetadata`、
`ImageBackgroundMode`、`ImageComparisonDropView`、`NativeImageComparisonView`、`NativeImageToolbar`、`NativeMenuAction`、L10n 和 `scripts/run-appkit-image-canvas-tests.swift`。
测试在实际 AppKit 窗口截图中检查四色图案的旋转和翻转方向、双图裁切、
平移、棋盘背景、图片路径改变时更新倍率元数据，以及原生标尺主刻度、鼠标指示线和双击 / 拖动坐标。参考线检查覆盖空白区命中、锁定、吸附、拖出删除及松手单次写回。原生输入检查覆盖拖动、双击、滚轮锚点、Cmd / Shift 平移、缩放范围及菜单路由。捏合通过原生 magnify 接入，仍需使用实际触控板验证。

双图对比检查覆盖本地文件 URL、文本路径、剪贴板图像、无效数据、分界拖动与两侧区域命中。工具栏检查覆盖原生玻璃、元数据宽度变化，以及窄窗格中的动作、禁用状态和子菜单。

原生文件窗格入口回归可用 `zsh scripts/build-appkit-file-tests.sh scripts/run-appkit-image-pane-tests.swift /tmp/qjiao-appkit-image-pane-tests` 编译。窗口测试覆盖原生路由、焦点与浏览器菜单、标尺鼠标指示、背景偏好、尺寸变化、改名与外部覆盖后复用窗格，以及测试工作表的打开、隐藏关闭和重新打开。Image Build 表单的独立窗口回归如下。

## 原生 Image Build 工作表回归

`scripts/run-appkit-image-build-tests.swift` 在真实 AppKit 工作表中打开批量表单，检查玻璃标题区、布局、缩略图切换、文件名预览、覆盖确认和禁止重复提交。测试使用临时目录和原有编码器执行两张 PNG 导出，并验证跨源文件命名冲突会拦截未确认的覆盖。另用图片查看器工作表工厂验证原生内容及取消操作。完整应用中的侧栏打开路径和其它编码格式仍需独立验证。

## 原生 Ctrl-Tab 切换器回归

`scripts/run-appkit-tab-switcher-tests.swift` 使用实际 AppKit 窗口与测试模型，覆盖 Ctrl-Tab 正反向预选、Control 松开提交、Esc 和窗口失焦取消、鼠标移动后才允许预选、MRU、辅助功能点击、96 个标签的可见卡片复用及仅访问可见的已初始化终端。主应用中的全局键盘事件链和实际 Ghostty 输出仍需端到端复验。

## AppKit 启动和菜单回归

`scripts/run-appkit-entry-tests.swift` 使用原生窗口、菜单、Finder 服务和测试模型，覆盖恢复窗口、窗口布局、两窗口之间的菜单路由、可用性校验、Ctrl 数字键、设置窗复用与关闭，以及重新打开主窗口。测试环境未获得系统前台焦点，菜单路由以测试运行时提供的按键窗口验证。完整 Debug 应用的 `--help` 在创建窗口前正常结束。真实项目恢复和系统窗口焦点仍需端到端复验。

## 原生主窗口内容回归

`scripts/run-native-main-workspace-tests.swift` 在 AppKit 窗口中用生产分屏树和原生根布局测试侧栏拖动、延迟持久化、双击还原、失焦取消、换行顶栏与跨标签落点坐标。测试模型还覆盖终端停车与切回、命令面板挂载和退场、空状态动作及关闭窗口释放。完整应用内跨宿主手势、实际 Ghostty 内容和液态玻璃合成仍需端到端验证。

## 原生顶栏标签回归

`scripts/run-appkit-main-header-tests.swift` 使用 80 个测试标签和原生 AppKit 窗口，验证首帧选中玻璃、弹性视图复用、横向重排、拖入分屏的目标边、换行滚动、上下文菜单及行内重命名。截图覆盖浅色与深色换行视口。完整应用里仍需用真实 Ghostty 和浏览器标签验证前台图标、总览详情及窗口级跨标签拖拽。

## 原生左侧项目栏回归

使用生产侧栏视图、测试项目模型和原生 AppKit 窗口。在 420 点高的测试窗口中，80 个打开的项目在初始视口只挂载 8 个项目行。已验证滚轮滚动、行复用、字号设置、点击后即时显示选中玻璃、行内编辑、拖动排序、分组投放及归档描述搜索。实际应用中的 Finder 文件夹投放、图标选择器、主题菜单和液态玻璃明暗外观仍待联调。

后续已将左栏搜索框从仅在归档分组可见调整为常驻左栏顶部的全局项目搜索框（`kero/NativeProjectSidebar.swift`、`kero/NativeProjectSidebarRow.swift`）：支持跨分组与已归档项目按名称/描述/路径实时过滤（非归档结果优先），搜索态行尾显示所属分组或橙色「已归档」胶囊标签，点击或按 `Return` 自动定位分组或取消归档并切换项目，`Esc` 清空搜索条件；实机 Debug 窗口与 AX 交互验证通过（未构造独立跨分组自动取消归档脚本）。

## 原生项目图标回归

`scripts/run-appkit-project-icon-picker-tests.swift` 使用生产工作表、测试目录与隔离的项目模型。1,200 个预置条目初始可见 42 个，验证滚动、搜索、网格应用、Emoji、手填 SF Symbol、原生文件选择面板和关闭工作表。实际 PNG 验证粘贴、透明边缘裁剪、草稿取消清理、同扩展名替换和导入失败保留旧文件。完整应用中的真实 AI 供应商、Finder 投放和玻璃明暗外观仍待验证。

## 原生右侧栏回归

`scripts/run-native-right-sidebar-tests.swift` 在 AppKit 窗口中使用生产侧栏及测试模型，覆盖单层玻璃标签、Files/CWD 宿主复用、顶部选中即时反馈与延迟切换、快捷键覆盖待提交切换、分栏松手保存 / 双击还原 / 失焦取消、笔记落盘触发、项目与任务绑定及显隐时的 Git 生命周期。真实 Ghostty、Git、文件树视图和主窗口玻璃合成仍待整应用回归。

## 原生 Files / CWD 面板回归

`scripts/run-native-file-tree-tests.swift` 在真实 AppKit 窗口中编译生产 `FileTreeModel`、`NativeFileTreeTable`、`NativeFileTreeCell`、`NativeFileTreeMenus`、`FilePreviewPopoverManager`、`NativeFileTreePanelView` 和 `NativeFilesFindView`，使用 `scripts/test-fixtures/NativeFileTreeDependencies.swift` 隔离终端/Git 宿主。1,200+ 文件目录初始视口仅复用 15 行，验证单选/Shift 范围多选、目录展开、行内改名输入法组合态保护、Esc 取消防失焦二次提交、右键菜单、拖拽验证、切换目录与切回滚动位置恢复、可见行缩略图预览触发、Space Quick Look 回调、⌘F 三态路由与双窗口按键隔离。完整应用中的系统 Quick Look 面板绘制与实时 Git 装饰刷新仍待整应用回归。

## 原生 Project 面板回归

`scripts/run-native-project-panel-tests.swift` 在真实 AppKit 窗口中编译生产 `NativeProjectPanelView`、`NativeProjectHeaderView`、`NativeProjectPackageView`、`NativeProjectLaunchers`、`TasksPanelContent`、`NativeTaskCardView`、`SidebarToolsView`、`SessionInfoProcessView` 和 `SessionInfoPortView`，验证项目名内联改名、图标选择器触发、AI 工具菜单 `CLI` 分组头、package.json 版本号递增写入磁盘、Launchers 运行/展开编辑/拖拽重排、任务卡片执行、进程/端口行展示、切换项目原地重绑定及实时中文切换。

## 原生项目搜索回归

`scripts/run-native-files-find-tests.swift` 使用生产搜索模型、引擎和原生窗口。650 个磁盘匹配全部返回，初始视口挂载 15 行。回归覆盖搜索框焦点、UTF-16 跳转位置、结果展开和收起、切换根目录或清空后丢弃旧结果、拒绝使用过期结果替换，以及 CRLF 换行保留。整应用中的 ⌘F 三态路由仍待联调。

## 原生 Git 历史提交编辑回归

`scripts/run-native-git-edit-tests.swift` 在 AppKit 工作表和临时 Git 仓库中验证加载目标、用 ⌘↩ 保存多行消息、作者编辑、暂存区与提交树保留、切换分支后拒绝保存、取消关闭及线性历史重放后维持原分支。回归使用真实 Git 命令和测试仓库探针。完整应用的历史行菜单和明暗玻璃外观仍待联调。

## 原生 Git 列表回归

`scripts/run-native-git-list-tests.swift` 在原生 AppKit 窗口为 4,000 条测试变更初始挂载 20 行。覆盖同一路径在暂存/未暂存两组的行标识、状态更新时复用单元格、插入后滚动锚点保留、仓库切换作废旧菜单、历史分页与键盘打开文件。该回归使用测试模型，完整应用里的 Git 操作入口和视觉合成仍待联调。

## 原生 Git 面板回归

`scripts/run-native-git-panel-tests.swift` 使用生产 AppKit 面板、测试 Git 模型和临时文件检查 ⌘↩、提交完成及仓库切换清理草稿、筛选、拒绝过期分支菜单、丢弃确认中的磁盘文件变更校验以及卸载时取消确认。右侧栏测试覆盖 Git 标签直接挂载及更换项目时更新同一原生实例。完整应用的远程操作、AI 提交和明暗视觉仍待联调。

## 原生设置窗口与自定义主题回归

`scripts/run-native-settings-tests.swift` 在 AppKit 窗口中编译生产 `NativeSettingsView`、`NativeSettingsForm`、`NativeSettingsGeneralPages`、`NativeSettingsToolPages` 与 `NativeCustomThemeSheet`（搭配 `scripts/test-fixtures/NativeSettingsDependencies.swift`），验证 8 个分类分页切换、零 `NSHostingView` 宿主、`windowBackgroundOpacity < 1` 条件视觉效果卡片、Reset Defaults 与 `isUsingDefaults` 状态一致性、Editor 自动保存延迟与 `markdownEditorMode` `UserDefaults` 同步、AI Local CLI / API 切换、自定义主题编辑实时预览与取消完整回滚、保存/删除及中英文实时切换刷新。`scripts/run-appkit-entry-tests.swift` 复测通过。

## 整应用验收与同负载性能对照（批次 5）

### 构建、零 SwiftUI 与视觉验收

- 工具链：`/Applications/Xcode-beta.app/Contents/Developer`（`MacOSX27.0.sdk`），Debug 与 Release 构建均退出码 0（独立产物目录，已清理 `build/DerivedData` 中残留的 `/tmp` 路径构建记录）。
- 二进制与运行期验证：`otool -L` 确认 Release 无 `SwiftUI.framework`，`nm -u` 确认零 SwiftUI / `NSHosting` 符号；`kero/` 零 `SwiftUI` 导入；实机 Release `heap` 输出仅见系统内部 `_NSCoreHostingView<NSGlassEffectView.RootView>`（8）、`_NSCoreHostingView<ThemeWidgetView>`（3）、`_NSCoreHostingView<AppKitSearchField>`（1）、`_NSCoreHostingView<NSGlassEffectContainerView.RootView>`（1），而基线 `12169d0` 存在 `SwiftUI.AppKitWindowHostingController`、`AppKitWindowHostingView<WindowRootView>`、`ViewGraphFeatureBuffer`、`RootSceneRegions` 与 `HostingViewRegistry`。
- 视觉与辅助功能复查：深色实机截图核验主窗口、左栏项目与分组胶囊角标、右侧栏 `Project` / `Files`（Material 彩色目录图标）/ `Git`（完整 `"变更 263"` 分组头）/ `Info` / `System`（完整 360° 圆环与无滚动条遮挡折线）、空状态中心液态玻璃按钮；独立浅色 `NativeSettingsView` 窗口截图核验浅色模式分组面板与控件对比度；代码中 `SystemPanelCharts`、`NativeProjectSidebarRow` 与 `NativeRightSidebarChrome` 均尊重 `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`（测试环境未改动系统全局辅助功能开关）。
- 成品保护：`codesign --verify --deep --strict /Applications/Qjiao.app` 持续 `VALID`。

### 同负载性能对照（Apple M3 Pro，36 GB，macOS 27.2.1）

以基线提交 `12169d0` 在同工具链构建的 Release 产物与当前全 AppKit Release 产物（均以独立 `NSWorkspace.openApplication(createsNewApplicationInstance: true)` 启动，1 次预热 + 5 轮交替冷启动 / 空载测量 + 3 轮交替交互负载）做同负载对照：

| 指标 | 迁移前（`12169d0` Release） | 迁移后（AppKit Release） | 变化 |
| --- | --- | --- | --- |
| 可执行文件大小 | `66,683,648` B（63.59 MB） | `52,157,264` B（49.74 MB） | `-21.8%` |
| 动态库数量 | 51（含 `SwiftUI.framework`） | 49（零 SwiftUI） | `-2` dylibs |
| 冷启动耗时（中位数，N=5） | `1200.81 ms`（1164.76–1330.57） | `737.89 ms`（687.35–841.58） | `-38.6%` |
| 稳态物理内存（`ri_phys_footprint`，N=5） | `209.77 MB`（196.14–213.44） | `68.89 MB`（65.45–72.53） | `-67.2%` |
| 稳态常驻内存（RSS，N=5） | `243.81 MB` | `150.98 MB` | `-38.1%` |
| 3 秒空载 CPU 均值（N=5） | `12.85%` | `3.48%` | `-72.9%` |
| 交互切换负载 CPU 耗时（N=3） | `1481.65 ms` | `793.82 ms` | `-46.4%` |
| 交互负载后物理内存 / RSS（N=3） | `126.63 MB` / `272.86 MB` | `74.78 MB` / `172.97 MB` | `-40.9%` / `-36.6%` |

大列表滚动与嵌套分屏拖动压测（`-O` 生产视图在 2,831 条 FileTree 与 1,501 条 Git 变更基准仓库中执行 200 步连续滚动/拖动）：

| 压测项 | 挂载/复用行数 | 帧耗时（`p50` / `p95` / `p99` / `max`） | >16.67ms 掉帧 |
| --- | --- | --- | --- |
| FileTree（2,831 项全展开，200 步滚动） | 可见 22 行 | `5.191 / 6.527 / 9.373 / 17.522 ms` | 1 |
| GitList（1,501 条变更，200 步滚动） | 挂载 141.50 ms，可见 23 行 | `2.563 / 3.029 / 3.354 / 6.342 ms` | 0 |
| Split 拖动（4 嵌套窗格，200 步拖动） | 4 表面 100% 复用（拖动中 0 次模型发布） | `0.012 / 0.015 / 0.016 / 0.094 ms` | 0 |

### 实际测量限制说明

- 由于运行中正式版 `/Applications/Qjiao.app` 占用单实例 CLI 转发机制且 Release 构建按 `getpwuid` 读取 `~/.config/qjiao`，命令行传参打开压测仓库目录会转发给正式版进程；因此 2,831 文件树 / 1,501 Git 变更滚动与 4 窗格分屏拖动帧耗时采用生产 AppKit 视图独立 `-O` 基准程序测量，`baseline 12169d0` 无对应独立 AppKit 压测对比。
- 实机交互测试采用 `SIGKILL` 结束临时实例以保护用户配置；全应用测试期间曾观测到 `session.json` 因应用运行状态同步发生变更，最终 `config.toml` 与系统 `/Applications/Qjiao.app` 签名保持完整无损。
- `Reduce Motion` 与 `Increase Contrast` 的行为依据代码路径（`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` 与语义系统色）及独立浅/深外观截图核对，未修改宿主 macOS 全局辅助功能系统设置。
