import AppKit

@main
enum QjiaoMain {
    static func main() {
        // 同一二进制用于本地 CLI，先处理命令行请求再创建窗口。
        if CommandLine.arguments.count > 1,
           QjiaoCLIService.handleCommandLine(arguments: CommandLine.arguments) { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        _ = QjiaoCLIService.shared
        SubprocessRunner.boostFileDescriptorLimit()
        SubprocessRunner.startFDMonitor()
        DisplayCycleLayoutProtection.install()
        FileTreeModel.installDragEndMonitor()
        TerminalFont.registerBundledFonts()
        TerminalNotificationService.shared.configure()
        _ = AppSettings.shared
        _ = AIToolRegistry.shared

        let delegate = QjiaoApplicationDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
