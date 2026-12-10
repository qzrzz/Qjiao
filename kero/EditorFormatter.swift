import Foundation

nonisolated enum EditorFormatter: Identifiable, Sendable {
    case oxfmt(URL)
    case prettier(URL)

    var title: String { switch self { case .oxfmt: "oxc"; case .prettier: "prettier" } }
    var id: String { switch self { case .oxfmt: "oxfmt"; case .prettier: "prettier" } }
    /// 两种格式化器使用同一格式化语义图标，名称负责区分实际工具。
    var systemImage: String { "text.word.spacing" }
    private var executable: URL { switch self { case .oxfmt(let url), .prettier(let url): url } }

    static func detectAll(for path: String) -> [EditorFormatter] {
        let manager = FileManager.default
        var directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        var oxfmt: URL?
        var prettier: URL?
        for _ in 0..<8 {
            let bin = directory.appendingPathComponent("node_modules/.bin")
            let localOxfmt = bin.appendingPathComponent("oxfmt")
            if oxfmt == nil, manager.isExecutableFile(atPath: localOxfmt.path) { oxfmt = localOxfmt }
            let localPrettier = bin.appendingPathComponent("prettier")
            if prettier == nil, manager.isExecutableFile(atPath: localPrettier.path) { prettier = localPrettier }
            let parent = directory.deletingLastPathComponent()
            guard parent != directory else { break }
            directory = parent
        }
        oxfmt = oxfmt ?? executable(named: "oxfmt")
        prettier = prettier ?? executable(named: "prettier")
        return [oxfmt.map(EditorFormatter.oxfmt), prettier.map(EditorFormatter.prettier)].compactMap { $0 }
    }

    /// 在项目本地依赖之外，继续检测用户 PATH 中全局安装的格式化工具。
    private static func executable(named name: String) -> URL? {
        if let path = LocalAIExecutableLocator.findExecutable(name: name) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// 在目标文件所在目录运行工具，让格式化器按项目上下文解析配置、插件与忽略文件。
    func format(_ path: String) -> FormatterResult {
        let run = SubprocessRunner.run(
            SubprocessRunner.Config(
                executable: executable.path,
                arguments: [path, "--write"],
                workingDirectory: (path as NSString).deletingLastPathComponent,
                environment: Self.formatterEnvironment(),
                timeout: 60
            )
        )
        guard run.launched else {
            return .failure(run.launchError ?? "\(title) failed to launch.")
        }
        guard !run.timedOut, run.exitCode == 0 else {
            let combined = [String(data: run.stdout, encoding: .utf8) ?? "",
                            String(data: run.stderr, encoding: .utf8) ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            let outputText = combined.isEmpty ? nil : combined
            return .failure(
                outputText?.isEmpty == false ? outputText! : "\(title) exited with code \(run.exitCode)."
            )
        }
        return .success
    }

    /// GUI 应用从 Finder 启动时通常没有终端 PATH；本地 npm 二进制的 shebang
    /// 会通过 `/usr/bin/env node` 启动，因此需要补入用户交互式 shell / 包管理器中的 Node 目录与增强 PATH。
    private static func formatterEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = LocalAIExecutableLocator.augmentedPATH(environment["PATH"])
        return environment
    }
}

/// 单文件格式化的执行结果；失败信息会通过状态栏提示，避免静默失败。
nonisolated enum FormatterResult: Sendable {
    case success
    case failure(String)

    var succeeded: Bool {
        if case .success = self { return true }
        return false
    }

    var errorMessage: String {
        if case .failure(let message) = self { return message }
        return ""
    }
}

