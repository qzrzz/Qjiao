import Foundation

/// 仅为没有发布事件的可见内容轮询；切换面板后丢弃已经排队的旧回调。
@MainActor
final class SidebarVisiblePoller {
    var onTick: () -> Void = {}
    private let interval: TimeInterval
    private var timer: Timer?
    private var generation = UUID()
    init(interval: TimeInterval) { self.interval = interval }
    func setActive(_ active: Bool) {
        if !active {
            generation = UUID()
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let expected = generation
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.timer != nil, self.generation == expected else { return }
                self.onTick()
            }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
    deinit { timer?.invalidate() }
}
