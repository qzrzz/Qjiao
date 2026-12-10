import AppKit

/// 主工作区、两侧栏与设置窗口全部使用原生 AppKit 容器。
enum QjiaoWindowContent {
    static func main(manager: TerminalManager) -> NSView {
        let drag = TabSplitDragController()
        return NativeMainWorkspaceView(
            manager: manager, splitDrag: drag,
            header: NativeMainHeaderView(manager: manager, splitDrag: drag),
            rightSidebar: NativeRightSidebarView(manager: manager)
        ) {
            let sidebar = NativeProjectSidebar(manager: manager)
            sidebar.openIconPicker = NativeProjectIconPicker.present
            return sidebar
        }
    }

    static func settings() -> NSView {
        NativeSettingsView()
    }
}

