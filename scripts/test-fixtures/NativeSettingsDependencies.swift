import AppKit
import Combine
import Foundation

// MARK: - Minimal GhosttyTheme & App Stubs for Native Settings Regression Tests

struct GhosttyThemeDefinition: Sendable {
    var name: String
    var background: String = "0d1117"
    var foreground: String = "e6edf3"
    var cursorColor: String = "2f81f7"
    var cursorText: String = "0d1117"
    var selectionBackground: String = "2f81f7"
    var selectionForeground: String = "e6edf3"
    var palette: [Int: String] = [4: "2f81f7"]
    var isDark: Bool { background == "0d1117" || background == "1e1e1e" }
}

enum GhosttyThemeCatalog {
    static func theme(named name: String) -> GhosttyThemeDefinition? {
        name == "Builtin Ghostty" ? GhosttyThemeDefinition(name: name) : nil
    }
}

enum MacTooltipPosition { case bottom, top, leading, trailing }
enum MacTooltipAlignment { case leading, center, trailing }
enum MacTooltipPresenter {
    static func scheduleShow(text: String, shortcut: String?, anchor: NSView, position: MacTooltipPosition, alignment: MacTooltipAlignment, delay: TimeInterval) {}
    static func hide(for anchor: NSView? = nil) {}
}

class WindowDragNSView: NSView {
    var includeTabsLayoutMenu = false
}

enum QjiaoWindowCoordinator {
    static let settingsSize = NSSize(width: 696, height: 600)
}

extension NSImage {
    func resizedHighQuality(to targetSize: NSSize) -> NSImage { self }
}

// MARK: - L10n

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case japanese = "ja"

    var id: String { rawValue }
    var nativeDisplayName: String {
        switch self {
        case .system: return L10n.t("System Default")
        case .english: return "English"
        case .chineseSimplified: return "简体中文"
        case .japanese: return "日本語"
        }
    }
}

@MainActor
final class L10n: ObservableObject {
    static let shared = L10n()
    @Published private(set) var language: AppLanguage = .english

    static func t(_ key: String) -> String {
        switch shared.language {
        case .chineseSimplified:
            switch key {
            case "General": return "通用"
            case "AI": return "AI"
            case "Terminal": return "终端"
            case "Editor": return "编辑器"
            case "Project": return "项目"
            case "Files": return "文件"
            case "Git": return "Git"
            case "About": return "关于"
            case "System Default": return "跟随系统"
            default: return key
            }
        default:
            return key
        }
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }

    func setLanguage(_ lang: AppLanguage) {
        language = lang
    }
}

// MARK: - Enums

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L10n.t("System")
        case .light: return L10n.t("Light")
        case .dark: return L10n.t("Dark")
        }
    }
}

enum TabsLayoutMode: String, CaseIterable, Identifiable {
    case scroll, elastic, wrap
    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }
}

enum FileAutoSaveMode: String, CaseIterable, Identifiable {
    case off, afterDelay, onFocusChange
    var id: String { rawValue }
    var displayName: String { rawValue }
}

enum ZshIdleTitleStyle: String, CaseIterable, Identifiable {
    case minimal, full
    var id: String { rawValue }
    var displayName: String { rawValue }
}

enum GitOperationMode: String, CaseIterable, Identifiable {
    case simple, traditional
    var id: String { rawValue }
    var displayName: String { rawValue }
}

enum PackageManagerCommand: String, CaseIterable, Identifiable {
    case auto, npm, bun
    var id: String { rawValue }
    var displayName: String { rawValue }
}

enum MarkdownEditorMode: String, CaseIterable, Identifiable {
    case wysiwyg, source
    var id: String { rawValue }
    var title: String { rawValue }
}

enum AIBackend: String, CaseIterable, Identifiable {
    case cli, api
    var id: String { rawValue }
    var displayName: String { rawValue.uppercased() }
}

enum AIAPIProviderID: String, CaseIterable, Identifiable {
    case openAI, anthropic
    var id: String { rawValue }
    var displayName: String { rawValue }
    var defaultModel: String { "gpt-test" }
    var defaultBaseURL: String { "https://api.example.com" }
}

enum AIReasoningEffort: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var displayName: String { rawValue }
}

enum AIWritingLanguage: String, CaseIterable, Identifiable {
    case english, chinese
    var id: String { rawValue }
    var nativeDisplayName: String { rawValue }
}

enum LocalAIProviderID: String, CaseIterable, Identifiable {
    case disabled, claude
    var id: String { rawValue }
    var isAIProvider: Bool { self != .disabled }
    var displayName: String { rawValue }
    var commandHint: String {
        self == .disabled ? L10n.t("Local AI features are turned off.") : "claude --print"
    }
}

struct LocalAIProviderStatus: Identifiable {
    let provider: LocalAIProviderID
    let isAvailable: Bool
    var id: LocalAIProviderID { provider }
    var pickerLabel: String { provider.displayName }
}

enum ScriptRunnerJSSetting: String, CaseIterable, Identifiable { case auto, bun; var id: String { rawValue }; var displayName: String { rawValue } }
enum ScriptRunnerPythonSetting: String, CaseIterable, Identifiable { case auto, python3; var id: String { rawValue }; var displayName: String { rawValue } }
enum ScriptRunnerGoSetting: String, CaseIterable, Identifiable { case auto, go; var id: String { rawValue }; var displayName: String { rawValue } }
enum ScriptRunnerRustSetting: String, CaseIterable, Identifiable { case auto, cargo; var id: String { rawValue }; var displayName: String { rawValue } }
enum ReachabilityInterval: String { case `default` = "30s" }

// MARK: - Themes & Store

struct CustomTheme: Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var isDark: Bool
    var background: String
    var foreground: String
    var accent: String
    var ghosttyTheme: String
    var followBackground: Bool = false

    var windowDefinition: GhosttyThemeDefinition { GhosttyThemeDefinition(name: name, background: background, foreground: foreground, cursorColor: accent) }
    var backgroundNSColor: NSColor { .black }
    var foregroundNSColor: NSColor { .white }
    var accentNSColor: NSColor { .systemBlue }

    static func hex(from color: NSColor) -> String { "2f81f7" }
    static func normalizeHex(_ s: String) -> String { s }
    static func makeDraft(isDark: Bool, name: String = "") -> CustomTheme {
        CustomTheme(name: name.isEmpty ? (isDark ? "Custom Dark" : "Custom Light") : name, isDark: isDark, background: isDark ? "0d1117" : "ffffff", foreground: isDark ? "e6edf3" : "1f2328", accent: "2f81f7", ghosttyTheme: isDark ? Theme.defaultDarkThemeName : Theme.defaultLightThemeName)
    }
}

enum CustomThemeError: LocalizedError {
    case duplicateName(String)
    var errorDescription: String? { "Duplicate theme" }
}

@MainActor
final class CustomThemeStore: ObservableObject {
    static let shared = CustomThemeStore()
    @Published private(set) var themes: [CustomTheme] = []
    @discardableResult
    func save(_ theme: CustomTheme) throws -> CustomTheme {
        if let idx = themes.firstIndex(where: { $0.id == theme.id }) { themes[idx] = theme } else { themes.append(theme) }
        Theme.reloadCustomThemes(themes)
        Theme.changes.objectWillChange.send()
        return theme
    }
    func delete(id: UUID) throws {
        themes.removeAll { $0.id == id }
        Theme.reloadCustomThemes(themes)
        Theme.changes.objectWillChange.send()
    }
}

struct KeroTerminalTheme {
    let background: NSColor
    let foreground: NSColor
    let cursor: NSColor
}

struct ProjectThemeOverrideSummary {
    let projectName: String?
    let darkOverride: String?
    let lightOverride: String?
}

@MainActor
enum Theme {
    static let defaultDarkThemeName = "Default Dark"
    static let defaultLightThemeName = "Default Light"
    static let changes = Signal()
    final class Signal: ObservableObject {}
    static var customSnapshots: [CustomTheme] = []
    static var reloadSelectionCount = 0
    static var projectThemeOverrideSummary: ProjectThemeOverrideSummary?
    static let cursor = NSColor.systemBlue
    static let secondaryForeground = NSColor.secondaryLabelColor

    static func definition(named name: String) -> GhosttyThemeDefinition? {
        if let custom = customSnapshots.first(where: { $0.name == name }) { return custom.windowDefinition }
        return GhosttyThemeDefinition(name: name)
    }
    static func builtinOrGhosttyDefinition(named name: String) -> GhosttyThemeDefinition? { GhosttyThemeDefinition(name: name) }
    static func builtinOrGhosttyIsDark(named name: String) -> Bool? { GhosttyThemeDefinition(name: name).isDark }
    static func globalDefinition(dark: Bool) -> GhosttyThemeDefinition { GhosttyThemeDefinition(name: dark ? defaultDarkThemeName : defaultLightThemeName) }
    static func reloadCustomThemes(_ themes: [CustomTheme]) { customSnapshots = themes }
    static func reloadSelection(light: String, dark: String) { reloadSelectionCount += 1 }
    static func setAppThemePreference(_ theme: AppTheme) {}
    static func globalTerminal(dark: Bool) -> KeroTerminalTheme {
        KeroTerminalTheme(background: dark ? .black : .white, foreground: dark ? .white : .black, cursor: .systemBlue)
    }
    static func globalSidebarFill(dark: Bool) -> NSColor { dark ? .darkGray : .lightGray }
}

enum ThemeMenuCatalog {
    static func custom(dark: Bool) -> [String] { Theme.customSnapshots.filter { $0.isDark == dark }.map(\.name) }
    static func primary(dark: Bool) -> [String] { [dark ? Theme.defaultDarkThemeName : Theme.defaultLightThemeName] }
    static func cool(dark: Bool) -> [String] { ["Nord"] }
    static func warm(dark: Bool) -> [String] { ["Gruvbox"] }
    static func all(dark: Bool) -> [String] { ["Nord", "Gruvbox"] }
    static func allIncludingCustom(dark: Bool) -> [String] { custom(dark: dark) + all(dark: dark) }
}

enum ThemePreviewImageRenderer {
    static func image(for themes: [GhosttyThemeDefinition]) -> NSImage { NSImage(size: NSSize(width: 14, height: 14)) }
}

enum VSCodeEditorTheme {
    struct Definition { let id: String; let title: String; let dark: Bool }
    static func definition(named id: String) -> Definition? { all(dark: true).first { $0.id == id } ?? all(dark: false).first { $0.id == id } }
    static func all(dark: Bool) -> [Definition] {
        [Definition(id: dark ? "vscode.dark-plus" : "vscode.light-plus", title: dark ? "Dark+" : "Light+", dark: dark)]
    }
}

// MARK: - Settings & Registries

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let defaultFontSize: Double = 13
    static let defaultSidebarFontSize: Double = 12
    static let defaultAutoSaveDelay: Int = 1000
    static let defaultFilesFontSize: Double = 12
    static let fontSizeRange: ClosedRange<Double> = 10...24
    static let sidebarFontSizeRange: ClosedRange<Double> = 10...18
    static let filesFontSizeRange: ClosedRange<Double> = 10...18
    static let backgroundOpacityRange: ClosedRange<Double> = 0.2...1.0

    @Published var language: AppLanguage = .system { didSet { L10n.shared.setLanguage(language) } }
    @Published var tabsLayoutMode: TabsLayoutMode = .elastic
    @Published var theme: AppTheme = .system
    @Published var themeDark: String = Theme.defaultDarkThemeName
    @Published var themeLight: String = Theme.defaultLightThemeName
    @Published var windowBackgroundOpacity: Double = 1
    @Published var terminalBackgroundOpacity: Double = 1
    @Published var visualEffectMaterial: String = "underWindowBackground"
    @Published var visualEffectBlendingMode: String = "behindWindow"
    @Published var visualEffectState: String = "followsApp"
    @Published var visualEffectAlpha: Double = 1
    @Published var fontFamily: String = ""
    @Published var fontSize: Double = defaultFontSize
    @Published var sidebarFontSize: Double = defaultSidebarFontSize
    @Published var fontThicken: Bool = false
    @Published var macosOptionAsAlt: Bool = false
    @Published var showPaneHeaders: Bool = false
    @Published var tabSwitcherSortByRecency: Bool = false
    @Published var useBundledChineseTerminalFont: Bool = true
    @Published var wrapLines: Bool = false
    @Published var fileAutoSave: FileAutoSaveMode = .off
    @Published var fileAutoSaveDelay: Int = defaultAutoSaveDelay
    @Published var showEditorStatusBar: Bool = true
    @Published var editorThemeLight: String = ""
    @Published var editorThemeDark: String = ""
    @Published var displayFileSize: Bool = true
    @Published var filesGitDecorations: Bool = false
    @Published var displayShortDirPath: Bool = true
    @Published var filesFontFamily: String = ""
    @Published var filesFontSize: Double = defaultFilesFontSize
    @Published var restoreTerminalHistory: Bool = false
    @Published var directClickMovesCursor: Bool = true
    @Published var zshIdleTitleStyle: ZshIdleTitleStyle = .minimal
    @Published var enableTerminalHelpBar: Bool = true
    @Published var packageManagerCommand: PackageManagerCommand = .auto
    @Published var systemReachabilityInterval: ReachabilityInterval = .default
    @Published var soundEffectsEnabled: Bool = true
    @Published var commandSucceededSoundEnabled: Bool = true
    @Published var commandFailedSoundEnabled: Bool = true
    @Published var agentCompletedSoundEnabled: Bool = true
    @Published var agentBlockedSoundEnabled: Bool = true
    @Published var commandSucceededSoundName: String = "macOS/Glass"
    @Published var commandFailedSoundName: String = "macOS/Basso"
    @Published var agentCompletedSoundName: String = "macOS/Tink"
    @Published var agentBlockedSoundName: String = "macOS/Blow"
    @Published var localAIHeadlessProvider: LocalAIProviderID = .disabled
    @Published var aiBackend: AIBackend = .cli
    @Published var aiAPIProvider: AIAPIProviderID = .openAI
    @Published var aiAPIModels: [AIAPIProviderID: String] = [:]
    @Published var aiAPIBaseURLs: [AIAPIProviderID: String] = [:]
    @Published var aiAPIReasoningEfforts: [AIAPIProviderID: AIReasoningEffort] = [:]
    var aiAPIModel: String { get { aiAPIModels[aiAPIProvider] ?? aiAPIProvider.defaultModel } set { aiAPIModels[aiAPIProvider] = newValue } }
    var aiAPIBaseURL: String { get { aiAPIBaseURLs[aiAPIProvider] ?? aiAPIProvider.defaultBaseURL } set { aiAPIBaseURLs[aiAPIProvider] = newValue } }
    var aiAPIReasoningEffort: AIReasoningEffort { get { aiAPIReasoningEfforts[aiAPIProvider] ?? .low } set { aiAPIReasoningEfforts[aiAPIProvider] = newValue } }
    @Published var aiWritingLanguage: AIWritingLanguage = .english
    @Published var gitCommitMessageEmoji: Bool = true
    @Published var gitOperationMode: GitOperationMode = .simple
    @Published var customCodeEditorPaths: [String] = []
    @Published var customCLITools: [String] = []
    @Published var scriptRunnerJS: ScriptRunnerJSSetting = .auto
    @Published var scriptRunnerPython: ScriptRunnerPythonSetting = .auto
    @Published var scriptRunnerGo: ScriptRunnerGoSetting = .auto
    @Published var scriptRunnerRust: ScriptRunnerRustSetting = .auto

    private init() {}

    func resetToDefaults() {
        language = .system
        tabsLayoutMode = .elastic
        theme = .system
        themeDark = Theme.defaultDarkThemeName
        themeLight = Theme.defaultLightThemeName
        windowBackgroundOpacity = 1
        terminalBackgroundOpacity = 1
        visualEffectMaterial = "underWindowBackground"
        visualEffectBlendingMode = "behindWindow"
        visualEffectState = "followsApp"
        visualEffectAlpha = 1
        fontFamily = ""
        fontSize = Self.defaultFontSize
        sidebarFontSize = Self.defaultSidebarFontSize
        fontThicken = false
        macosOptionAsAlt = false
        showPaneHeaders = false
        tabSwitcherSortByRecency = false
        useBundledChineseTerminalFont = true
        wrapLines = false
        fileAutoSave = .off
        fileAutoSaveDelay = Self.defaultAutoSaveDelay
        showEditorStatusBar = true
        editorThemeLight = ""
        editorThemeDark = ""
        displayFileSize = true
        filesGitDecorations = false
        displayShortDirPath = true
        filesFontFamily = ""
        filesFontSize = Self.defaultFilesFontSize
        restoreTerminalHistory = false
        directClickMovesCursor = true
        zshIdleTitleStyle = .minimal
        enableTerminalHelpBar = true
        packageManagerCommand = .auto
        localAIHeadlessProvider = .disabled
        aiBackend = .cli
        aiAPIProvider = .openAI
        aiAPIModels = [:]
        aiAPIBaseURLs = [:]
        aiAPIReasoningEfforts = [:]
        aiWritingLanguage = .english
        gitCommitMessageEmoji = true
        gitOperationMode = .simple
        customCodeEditorPaths = []
        customCLITools = []
        scriptRunnerJS = .auto
        scriptRunnerPython = .auto
        scriptRunnerGo = .auto
        scriptRunnerRust = .auto
        soundEffectsEnabled = true
        commandSucceededSoundEnabled = true
        commandFailedSoundEnabled = true
        agentCompletedSoundEnabled = true
        agentBlockedSoundEnabled = true
        commandSucceededSoundName = "macOS/Glass"
        commandFailedSoundName = "macOS/Basso"
        agentCompletedSoundName = "macOS/Tink"
        agentBlockedSoundName = "macOS/Blow"
    }
}

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    @Published var canCheckForUpdates = true
    @Published var automaticallyChecksForUpdates = true
    func checkForUpdates() {}
}

enum SoundEffects {
    struct SoundItem: Hashable, Identifiable { let category: String; let name: String; var id: String { "\(category)/\(name)" } }
    struct SoundCategory: Identifiable { let id: String; let title: String; let sounds: [SoundItem] }
    enum Kind { case commandSucceeded, commandFailed, agentCompleted, agentBlocked }
    static let shared = SoundEffectsPlayer()
    static let categories: [SoundCategory] = [
        SoundCategory(id: "macOS", title: "macOS", sounds: [SoundItem(category: "macOS", name: "Glass"), SoundItem(category: "macOS", name: "Basso")])
    ]
    static func displayName(for id: String) -> String { id.split(separator: "/").last.map(String.init) ?? id }
}
@MainActor final class SoundEffectsPlayer { func preview(_ id: String) {} }

enum TerminalFont {
    static let bundledFamily = "Maple Mono"
    static func selectableFamilies() -> [String] { [bundledFamily, "Menlo"] }
    static func resolve(family: String, size: CGFloat, useBundledChineseFallback: Bool, thicken: Bool) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: thicken ? .medium : .regular)
    }
}

enum FileTreeFont {
    static let bundledFamily = "Inter Variable"
    static func selectableFamilies() -> [String] { [bundledFamily, "SF Pro Text"] }
    static var nativeBody: NSFont { .systemFont(ofSize: CGFloat(AppSettings.shared.filesFontSize)) }
}

@MainActor
final class LocalAIRegistry: ObservableObject {
    static let shared = LocalAIRegistry()
    @Published var selectedProvider: LocalAIProviderID = .disabled {
        didSet { AppSettings.shared.localAIHeadlessProvider = selectedProvider }
    }
    var selectedStatus: LocalAIProviderStatus? { allStatusesForPicker.first { $0.provider == selectedProvider } }
    var allStatusesForPicker: [LocalAIProviderStatus] {
        [LocalAIProviderStatus(provider: .disabled, isAvailable: true), LocalAIProviderStatus(provider: .claude, isAvailable: false)]
    }
    func refresh() {}
}

@MainActor
final class AIAPIRegistry: ObservableObject {
    static let shared = AIAPIRegistry()
    @Published private(set) var hasAPIKey = false
    func recordKeyState(_ key: String, for provider: AIAPIProviderID) { hasAPIKey = !key.isEmpty }
    func recordKeychainError(_ err: Error, for provider: AIAPIProviderID) { hasAPIKey = false }
}

enum AIAPIKeyStore {
    static var stored: [AIAPIProviderID: String] = [:]
    static func load(for provider: AIAPIProviderID) throws -> String { stored[provider] ?? "" }
    static func save(_ key: String, for provider: AIAPIProviderID) throws { stored[provider] = key }
    static func delete(for provider: AIAPIProviderID) throws { stored.removeValue(forKey: provider) }
}

enum CodeEditorRegistry { static let shared = StubRegistry() }
enum AIToolRegistry { static let shared = StubRegistry() }
final class StubRegistry { func refresh() {} }

enum TerminalManager {
    static var refreshCount = 0
    static func refreshAllAppearances() { refreshCount += 1 }
}
