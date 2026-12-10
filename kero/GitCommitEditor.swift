//
//  GitCommitEditor.swift
//  kero
//

import Foundation

/// Git 提交历史的读取及编辑命令。
public enum GitCommitEditor {
    static func isCurrent(repoRoot: String, branch: String?, headOID: String?) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let headOID, GitScanner.resolveRepositoryRoot(in: repoRoot) == repoRoot,
                  let live = GitScanner.readBranchSnapshot(in: repoRoot, includeUpstream: false) else { return false }
            return live.headOID == headOID && live.branch == branch
        }.value
    }

    /// 提交详细信息结构体
    public struct CommitDetails: Sendable, Equatable {
        /// 完整 Commit Hash
        public let hash: String
        /// 短 Commit Hash
        public let shortHash: String
        /// 作者姓名
        public let authorName: String
        /// 作者邮箱
        public let authorEmail: String
        /// 提交日期文本
        public let dateString: String
        /// 提交标题 (Subject)
        public let subject: String
        /// 提交正文 (Body)
        public let body: String

        /// 完整的提交信息 (Subject + Body)
        public var fullMessage: String {
            body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? subject
                : "\(subject)\n\n\(body)"
        }
    }

    /// Git 命令操作结果结构体
    public struct EditResult: Sendable {
        /// 是否成功
        public let success: Bool
        /// Git 命令完整输出日志
        public let output: String
        /// 失败时的错误原因
        public let errorMessage: String?
    }

    // MARK: - Core Operations

    /**
     获取指定提交的完整详细信息 (包括 Subject, Body, Author, Email 等)。
     - Parameters:
       - repoRoot: 仓库根目录路径
       - commitHash: 目标提交 Hash
     - Returns: `CommitDetails` 结构体，获取失败返回 `nil`
     */
    public static func getCommitDetails(
        in repoRoot: String,
        commitHash: String
    ) async -> CommitDetails? {
        let args = [
            "log", "-1",
            "--pretty=format:%H%x00%h%x00%an%x00%ae%x00%ad%x00%s%x00%b",
            commitHash, "--"
        ]
        let res = await runGitAsync(args, in: repoRoot)
        guard res.status == 0 else { return nil }

        let fields = res.stdout.split(separator: "\0", maxSplits: 6, omittingEmptySubsequences: false)
        guard fields.count >= 7 else { return nil }

        return CommitDetails(
            hash: String(fields[0]),
            shortHash: String(fields[1]),
            authorName: String(fields[2]),
            authorEmail: String(fields[3]),
            dateString: String(fields[4]),
            subject: String(fields[5]),
            body: String(fields[6])
        )
    }

    /**
     修改指定提交的 Commit Message (Reword)。
     对于 HEAD 提交直接使用 `git commit --amend`；对于历史提交使用 `git commit-tree` + `git rebase --onto` 无缝重放。
     - Parameters:
       - repoRoot: 仓库根路径
       - commitHash: 目标提交 Hash
       - newMessage: 新的提交信息
       - isHead: 是否为 HEAD 提交
     - Returns: `EditResult` 操作结果
     */
    public static func rewordCommit(
        in repoRoot: String,
        commitHash: String,
        newMessage: String,
        isHead: Bool
    ) async -> EditResult {
        let cleanMessage = newMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMessage.isEmpty else {
            return EditResult(success: false, output: "", errorMessage: "Commit message cannot be empty")
        }

        if isHead {
            let res = await runGitAsync(["commit", "--amend", "--only", "-m", cleanMessage], in: repoRoot)
            return makeResult(from: res, label: "Reword HEAD commit")
        }

        // 历史提交：1. 获取该提交的 tree 和 parent
        let treeRes = await runGitAsync(["rev-parse", "\(commitHash)^{tree}"], in: repoRoot)
        guard treeRes.status == 0 else {
            return EditResult(success: false, output: treeRes.stderr, errorMessage: "Failed to resolve commit tree")
        }
        let treeHash = treeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let parentRes = await runGitAsync(["rev-parse", "--verify", "\(commitHash)^"], in: repoRoot)
        let parentHash = parentRes.status == 0 ? parentRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil

        // 获取原 commit 的 author / committer 信息保持一致
        let envLog = await runGitAsync(["log", "-1", "--pretty=format:%an%x1f%ae%x1f%ad%x1f%cn%x1f%ce%x1f%cd", commitHash], in: repoRoot)
        var env: [String: String] = [:]
        if envLog.status == 0 {
            let parts = envLog.stdout.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            if parts.count >= 6 {
                env["GIT_AUTHOR_NAME"] = parts[0]
                env["GIT_AUTHOR_EMAIL"] = parts[1]
                env["GIT_AUTHOR_DATE"] = parts[2]
                env["GIT_COMMITTER_NAME"] = parts[3]
                env["GIT_COMMITTER_EMAIL"] = parts[4]
                env["GIT_COMMITTER_DATE"] = parts[5]
            }
        }

        // 2. 创建新 commit-tree
        var commitTreeArgs = ["commit-tree", treeHash]
        if let parentHash {
            commitTreeArgs += ["-p", parentHash]
        }
        commitTreeArgs += ["-m", cleanMessage]

        let newCommitRes = await runGitAsync(commitTreeArgs, in: repoRoot, environment: env)
        guard newCommitRes.status == 0 else {
            return EditResult(success: false, output: newCommitRes.stderr, errorMessage: "Failed to create reworded commit tree")
        }
        let newCommitHash = newCommitRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // 3. 将后续提交 rebase 到新 commit 上
        let rebaseRes = await runGitAsync(["rebase", "--onto", newCommitHash, commitHash], in: repoRoot)
        return makeResult(from: rebaseRes, label: "Reword historical commit \(commitHash.prefix(7))")
    }

    /**
     修改指定提交的作者信息 (Author Name & Email)。
     - Parameters:
       - repoRoot: 仓库根路径
       - commitHash: 目标提交 Hash
       - authorName: 新的作者姓名
       - authorEmail: 新的作者邮箱
       - isHead: 是否为 HEAD 提交
     - Returns: `EditResult` 操作结果
     */
    public static func updateAuthor(
        in repoRoot: String,
        commitHash: String,
        authorName: String,
        authorEmail: String,
        isHead: Bool
    ) async -> EditResult {
        let name = authorName.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = authorEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !email.isEmpty else {
            return EditResult(success: false, output: "", errorMessage: "Author name and email cannot be empty")
        }

        let authorSpec = "\(name) <\(email)>"

        if isHead {
            let res = await runGitAsync(["commit", "--amend", "--only", "--author=\(authorSpec)", "--no-edit"], in: repoRoot)
            return makeResult(from: res, label: "Update HEAD author")
        }

        // 历史提交：获取原有 message、tree、parent
        let msgRes = await runGitAsync(["log", "-1", "--format=%B", commitHash], in: repoRoot)
        guard msgRes.status == 0 else {
            return EditResult(success: false, output: msgRes.stderr, errorMessage: "Failed to get commit message")
        }
        let message = msgRes.stdout

        let treeRes = await runGitAsync(["rev-parse", "\(commitHash)^{tree}"], in: repoRoot)
        guard treeRes.status == 0 else {
            return EditResult(success: false, output: treeRes.stderr, errorMessage: "Failed to resolve commit tree")
        }
        let treeHash = treeRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let parentRes = await runGitAsync(["rev-parse", "--verify", "\(commitHash)^"], in: repoRoot)
        let parentHash = parentRes.status == 0 ? parentRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil

        var env: [String: String] = [
            "GIT_AUTHOR_NAME": name,
            "GIT_AUTHOR_EMAIL": email,
        ]

        let dateRes = await runGitAsync(["log", "-1", "--format=%ad", commitHash], in: repoRoot)
        if dateRes.status == 0 {
            let d = dateRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            env["GIT_AUTHOR_DATE"] = d
            env["GIT_COMMITTER_DATE"] = d
        }

        var commitTreeArgs = ["commit-tree", treeHash]
        if let parentHash {
            commitTreeArgs += ["-p", parentHash]
        }
        commitTreeArgs += ["-m", message]

        let newCommitRes = await runGitAsync(commitTreeArgs, in: repoRoot, environment: env)
        guard newCommitRes.status == 0 else {
            return EditResult(success: false, output: newCommitRes.stderr, errorMessage: "Failed to create commit tree with new author")
        }
        let newCommitHash = newCommitRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        let rebaseRes = await runGitAsync(["rebase", "--onto", newCommitHash, commitHash], in: repoRoot)
        return makeResult(from: rebaseRes, label: "Update author for commit \(commitHash.prefix(7))")
    }

    /**
     将当前暂存区的改动修补合并到指定提交 (Fixup / Amend into commit)。
     - Parameters:
       - repoRoot: 仓库根路径
       - commitHash: 目标提交 Hash
       - isHead: 是否为 HEAD 提交
     - Returns: `EditResult` 操作结果
     */
    public static func amendIntoCommit(
        in repoRoot: String,
        commitHash: String,
        isHead: Bool
    ) async -> EditResult {
        if isHead {
            let res = await runGitAsync(["commit", "--amend", "--no-edit"], in: repoRoot)
            return makeResult(from: res, label: "Amend staged changes into HEAD")
        }

        // 步骤 1：先为当前暂存区生成一个 fixup commit
        let fixupRes = await runGitAsync(["commit", "--fixup", commitHash], in: repoRoot)
        guard fixupRes.status == 0 else {
            return EditResult(success: false, output: fixupRes.stderr, errorMessage: "Failed to create fixup commit. Ensure changes are staged.")
        }

        // 步骤 2：使用非交互式 autosquash rebase
        let env = ["GIT_SEQUENCE_EDITOR": "true"]
        let rebaseRes = await runGitAsync(["rebase", "-i", "--autosquash", "\(commitHash)^"], in: repoRoot, environment: env)
        return makeResult(from: rebaseRes, label: "Amend changes into commit \(commitHash.prefix(7))")
    }

    /**
     从 Git 历史中丢弃/删除指定的提交。
     - Parameters:
       - repoRoot: 仓库根路径
       - commitHash: 目标提交 Hash
       - isHead: 是否为 HEAD 提交
     - Returns: `EditResult` 操作结果
     */
    public static func dropCommit(
        in repoRoot: String,
        commitHash: String,
        isHead: Bool
    ) async -> EditResult {
        if isHead {
            let res = await runGitAsync(["reset", "--hard", "HEAD^"], in: repoRoot)
            return makeResult(from: res, label: "Drop HEAD commit")
        }

        let rebaseRes = await runGitAsync(["rebase", "--onto", "\(commitHash)^", commitHash, "HEAD"], in: repoRoot)
        return makeResult(from: rebaseRes, label: "Drop commit \(commitHash.prefix(7))")
    }

    // MARK: - Private Process Helpers

    private static func makeResult(from res: (status: Int32, stdout: String, stderr: String), label: String) -> EditResult {
        let combined = [res.stdout, res.stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if res.status == 0 {
            return EditResult(success: true, output: combined.isEmpty ? L10n.format("%@ succeeded.", label) : combined, errorMessage: nil)
        } else {
            let err = combined.isEmpty ? L10n.format("%@ failed with exit code %d", label, res.status) : combined
            return EditResult(success: false, output: combined, errorMessage: err)
        }
    }

    private static func runGitAsync(
        _ args: [String],
        in directory: String,
        environment: [String: String]? = nil
    ) async -> (status: Int32, stdout: String, stderr: String) {
        await Task.detached(priority: .userInitiated) {
            let res = SubprocessRunner.run(
                SubprocessRunner.Config(
                    executable: "/usr/bin/git",
                    arguments: args,
                    workingDirectory: directory,
                    environment: environment ?? [:]
                )
            )
            let stdout = String(data: res.stdout, encoding: .utf8) ?? ""
            let stderr = res.launched
                ? (String(data: res.stderr, encoding: .utf8) ?? "")
                : (res.launchError ?? "")
            return (res.launched ? res.exitCode : -1, stdout, stderr)
        }.value
    }
}
