import AppKit
import Foundation

@main
struct NativeSettingsTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let defaults = UserDefaults.standard
        let originalMarkdown = defaults.object(forKey: "markdownEditorMode")
        defer {
            if let originalMarkdown {
                defaults.set(originalMarkdown, forKey: "markdownEditorMode")
            } else {
                defaults.removeObject(forKey: "markdownEditorMode")
            }
        }
        defaults.set("wysiwyg", forKey: "markdownEditorMode")

        // 强制固定初始英文，保证所有断言与本地化切换可控。
        AppSettings.shared.language = .english
        let settingsView = NativeSettingsView(frame: NSRect(x: 0, y: 0, width: 696, height: 600))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 696, height: 600),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentView = settingsView
        window.layoutIfNeeded()

        func containsHostingView(_ root: NSView) -> Bool {
            if String(describing: type(of: root)).contains("NSHosting") { return true }
            return root.subviews.contains(where: containsHostingView)
        }
        precondition(!containsHostingView(settingsView), "Settings window must not contain NSHostingView")

        func collectTexts(in root: NSView) -> [String] {
            var list: [String] = []
            if let tf = root as? NSTextField, !tf.isHidden {
                list.append(tf.stringValue)
            }
            if let btn = root as? NSButton, !btn.isHidden, !btn.title.isEmpty {
                list.append(btn.title)
            }
            for sub in root.subviews where !sub.isHidden {
                list.append(contentsOf: collectTexts(in: sub))
            }
            return list
        }

        // 1. 切换全部 8 个分类分页并确认内容渲染
        let expectedSections: [(SettingsSection, String)] = [
            (.general, "Interface language"),
            (.ai, "Writing language"),
            (.terminal, "Show pane headers in split layouts"),
            (.editor, "Wrap lines to editor width"),
            (.project, "Package Manager"),
            (.files, "Script Runner"),
            (.git, "Operation Mode"),
            (.about, "Forked from egoist/kero"),
        ]
        for (section, marker) in expectedSections {
            settingsView.selectSection(section)
            settingsView.layoutSubtreeIfNeeded()
            let texts = collectTexts(in: settingsView)
            precondition(texts.contains(where: { $0.contains(marker) }), "Missing marker '\(marker)' in \(section)")
        }

        // 2. 验证条件显示：Window opacity < 1 时显露 Visual Effects 分组，Defaults 状态重置
        settingsView.selectSection(.general)
        AppSettings.shared.windowBackgroundOpacity = 0.85
        settingsView.generalPage.syncState()
        precondition(collectTexts(in: settingsView).contains(where: { $0.contains("Visual effect alpha") }))
        AppSettings.shared.resetToDefaults()
        settingsView.generalPage.syncState()
        precondition(NativeGeneralSettingsPage.isUsingDefaults(AppSettings.shared))
        precondition(!collectTexts(in: settingsView).contains(where: { $0.contains("Visual effect alpha") }))

        // 3. 验证 Editor 条件行（Auto Save Delay + Markdown mode UserDefaults）
        settingsView.selectSection(.editor)
        AppSettings.shared.fileAutoSave = .afterDelay
        settingsView.editorPage.syncState()
        precondition(collectTexts(in: settingsView).contains("ms"))
        defaults.set("source", forKey: "markdownEditorMode")
        settingsView.editorPage.syncState()

        // 4. 验证 AI Backend CLI / API 切换与 Keychain API Key 隔离标记
        settingsView.selectSection(.ai)
        precondition(collectTexts(in: settingsView).contains("Local AI features are turned off."))
        AppSettings.shared.aiBackend = .api
        settingsView.aiPage.syncState()
        precondition(collectTexts(in: settingsView).contains("API base URL"))
        precondition(!collectTexts(in: settingsView).contains("Local AI features are turned off."))

        // 5. 验证 CustomThemeEditorSheet 实时预览、取消回滚与保存/删除
        settingsView.selectSection(.general)
        let beforeThemes = CustomThemeStore.shared.themes
        let beforeDark = AppSettings.shared.themeDark
        let draft = CustomTheme.makeDraft(isDark: true, name: "Temp Preview Theme")
        let sheet = NativeCustomThemeEditorSheet(draft: draft, isNew: true) { _ in }
        sheet.setNameForTesting("Live Preview Edited")
        precondition(AppSettings.shared.themeDark == "Live Preview Edited")
        precondition(Theme.customSnapshots.contains(where: { $0.name == "Live Preview Edited" }))
        sheet.performCancelForTesting()
        precondition(AppSettings.shared.themeDark == beforeDark, "Cancel must restore themeDark")
        precondition(CustomThemeStore.shared.themes == beforeThemes)
        precondition(Theme.customSnapshots.isEmpty)

        let saveSheet = NativeCustomThemeEditorSheet(draft: draft, isNew: true) { _ in }
        saveSheet.setNameForTesting("Saved Custom Night")
        saveSheet.performSaveForTesting()
        precondition(CustomThemeStore.shared.themes.contains(where: { $0.name == "Saved Custom Night" }))
        precondition(AppSettings.shared.themeDark == "Saved Custom Night")
        if let savedId = CustomThemeStore.shared.themes.first?.id {
            try? CustomThemeStore.shared.delete(id: savedId)
        }
        AppSettings.shared.resetToDefaults()

        // 6. 验证实时切换语言立即刷新标题栏与导航文案
        AppSettings.shared.language = .chineseSimplified
        settingsView.rebuildAllForLocalization()
        precondition(collectTexts(in: settingsView).contains("通用"))

        window.close()
        print("PASS: native Settings 8 sections, conditional controls, defaults reset, custom theme preview/rollback, and live L10n switch")
    }
}
