import AppKit
import Combine

/// Tab 条拖拽时与内容区分屏落点的共享状态：排序仍走 Tab 条自身逻辑，
/// 指针进入内容区时在此更新落点，由 `PaneWorkspaceView` 画半屏高亮。
@MainActor
final class TabSplitDragController: ObservableObject {
    /// 正在拖拽的源 Tab；nil 表示未在拖。
    @Published private(set) var sourceTabID: UUID?
    /// 内容区可落点（目标 pane + 边）；nil 表示当前无合法分屏预览。
    @Published private(set) var dropTarget: DropTarget?
    /// 当前选中 Tab 内各 pane 的全局 frame，由布局写入，供 Tab 拖拽命中测试（不发布，避免每帧整树刷新）。
    var paneFrames: [UUID: CGRect] = [:]

    struct DropTarget: Equatable {
        let paneID: UUID
        let edge: PaneDropEdge
    }

    func begin(sourceTabID: UUID) {
        if self.sourceTabID != sourceTabID {
            self.sourceTabID = sourceTabID
            dropTarget = nil
        }
    }

    func setDropTarget(paneID: UUID?, edge: PaneDropEdge?) {
        let next: DropTarget?
        if let paneID, let edge {
            next = DropTarget(paneID: paneID, edge: edge)
        } else {
            next = nil
        }
        if dropTarget != next {
            dropTarget = next
        }
    }

    func end() {
        sourceTabID = nil
        dropTarget = nil
    }
}

