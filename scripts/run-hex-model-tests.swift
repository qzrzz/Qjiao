import AppKit
import Combine

/// 只验证真实文件模型与搜索算法；不创建窗口，不调用确认对话框。
@main
struct HexModelTests {
    @MainActor
    static func main() async throws {
        L10n.shared.setLanguage(.english)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-hex-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("fixture.bin")
        let original = Data([0x41, 0x61, 0x42, 0x41, 0x61])
        try original.write(to: path)
        let file = FileTab(path: path.path, hexEditor: true)
        precondition(file.isHexMode && file.hexData == original)
        file.hexFindQuery = "A"
        await file.performHexSearchAsync()
        precondition(file.hexMatches == [0..<1, 3..<4])
        file.hexFindIgnoreCase = true
        precondition(file.hexMatches.isEmpty)
        await file.performHexSearchAsync()
        precondition(file.hexMatches == [0..<1, 1..<2, 3..<4, 4..<5])
        file.hexFindMode = .hex
        file.hexFindQuery = "0x41, ??"
        await file.performHexSearchAsync()
        precondition(file.hexMatches == [0..<2, 3..<5])
        file.setHexByte(at: 0, to: 0x43)
        precondition(file.hexMatches.isEmpty)
        file.setHexByte(at: 0, to: 0x41)
        file.hexFindQuery = "4Z"
        await file.performHexSearchAsync()
        precondition(file.hexMatches.isEmpty && file.hexSearchError != nil)
        file.hexFindMode = .text
        file.hexFindIgnoreCase = false
        file.hexFindQuery = "A"
        file.hexReplaceQuery = "xy"
        await file.performHexSearchAsync()
        file.hexReplaceCurrentMatch()
        precondition(file.hexData == Data("xyaBAa".utf8) && file.hexUndoManager.canUndo)
        file.hexUndoManager.undo()
        precondition(file.hexData == original && !file.isDirty)
        file.hexUndoManager.redo()
        precondition(file.hexData == Data("xyaBAa".utf8))
        file.hexUndoManager.undo()
        await file.performHexSearchAsync()
        let confirmedRequest = file.hexSearchRequest
        precondition(file.applyConfirmedHexReplaceAll(replacement: Data("zz".utf8), request: confirmedRequest))
        precondition(file.hexData == Data("zzaBzza".utf8))
        file.hexUndoManager.undo()
        precondition(file.hexData == original)
        precondition(!file.applyConfirmedHexReplaceAll(replacement: Data([0]), request: confirmedRequest))
        file.replaceHexRange(0..<1, with: Data(), undoManager: file.hexUndoManager)
        precondition(file.hexData == original.dropFirst())
        file.hexUndoManager.undo()
        precondition(file.hexData == original)
        file.setHexByte(at: 0, to: 0x43, undoManager: file.hexUndoManager)
        precondition(file.isDirty)
        file.save()
        let savedData = try Data(contentsOf: path)
        precondition(!file.isDirty && savedData == file.hexData)
        // dirty 已经为 true 时，只发字节通知，避免每次键入发布整个文件对象。
        file.setHexByte(at: 0, to: 0x44)
        var byteChanges = 0
        var objectChanges = 0
        let bytes = file.hexDataDidChange.sink { byteChanges += 1 }
        let object = file.objectWillChange.sink { objectChanges += 1 }
        file.setHexByte(at: 1, to: 0x45)
        precondition(byteChanges == 1 && objectChanges == 0)
        file.updateHexSelection(offset: 1, length: 0)
        objectChanges = 0
        file.updateHexSelection(offset: 1, length: 0)
        precondition(objectChanges == 0)
        bytes.cancel()
        object.cancel()

        // 相同查询在大小写切换和字节重载后，旧的后台结果都不能写回来。
        file.hexData = Data(repeating: 0x61, count: 4_000_000)
        file.hexFindQuery = "A"
        file.hexFindIgnoreCase = true
        let oldCase = Task { @MainActor in await file.performHexSearchAsync() }
        try await Task.sleep(for: .milliseconds(10))
        file.hexFindIgnoreCase = false
        await file.performHexSearchAsync()
        await oldCase.value
        precondition(file.hexMatches.isEmpty)
        file.hexData = Data(repeating: 0x41, count: 4_000_000)
        let oldData = Task { @MainActor in await file.performHexSearchAsync() }
        try await Task.sleep(for: .milliseconds(10))
        file.hexData = Data([0x42])
        await file.performHexSearchAsync()
        await oldData.value
        precondition(file.hexMatches.isEmpty)
        var sharedData = Data(repeating: 0x42, count: 4_000_000)
        sharedData.append(contentsOf: [0x41, 0x42])
        file.hexData = sharedData
        file.hexFindQuery = "AB"
        let firstWaiter = Task { @MainActor in await file.performHexSearchAsync() }
        try await Task.sleep(for: .milliseconds(5))
        let secondWaiter = Task { @MainActor in await file.performHexSearchAsync() }
        try await Task.sleep(for: .milliseconds(5))
        firstWaiter.cancel()
        await firstWaiter.value
        await secondWaiter.value
        precondition(file.hexMatches == [4_000_000..<4_000_002])
        file.hexMatches = [0..<1]
        let cancelled = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(10))
            await file.performHexSearchAsync()
        }
        cancelled.cancel()
        await cancelled.value
        precondition(file.hexMatches == [0..<1])
        file.hexFindQuery = ""
        await file.performHexSearchAsync()
        precondition(file.hexMatches.isEmpty && file.hexSearchError == nil)
        print("PASS: actual FileTab hex search, wildcard/error, case/data stale results, cancellation, single/all replacement undo/redo, save and byte-only notifications")
    }
}
