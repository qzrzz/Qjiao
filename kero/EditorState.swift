import AppKit

/// Scroll offset and cursor position of a file tab's editor, kept on the
/// `FileTab` so it survives tab switches, and in the session snapshot so it
/// survives relaunches. Every field is optional so decoding tolerates
/// snapshots written by earlier editor stacks.
struct EditorState: Codable, Equatable {
    var selectionLocation: Int?
    var selectionLength: Int?
    var scrollX: Double?
    var scrollY: Double?
}

/// Editor colors resolved from the selected Ghostty theme. Selection color is
/// not included: STTextView always uses the system selection color.
struct EditorPalette: Equatable {
    var text: NSColor
    var background: NSColor
    var insertionPoint: NSColor
    var lineHighlight: NSColor
    var gutterText: NSColor

    @MainActor
    static func theme(themeName: String, dark: Bool) -> EditorPalette {
        let resolved = Theme.editorTerminal(themeName, dark: dark)
        let colors = resolved.colors
        let opacity = AppSettings.shared.terminalBackgroundOpacity
        let bg = colors.background.withAlphaComponent(opacity)
        return EditorPalette(
            text: colors.foreground,
            background: bg,
            insertionPoint: colors.cursor,
            lineHighlight: bg.blended(
                withFraction: resolved.isDark ? 0.10 : 0.08,
                of: colors.foreground
            ) ?? bg,
            gutterText: colors.foreground.blended(
                withFraction: resolved.isDark ? 0.45 : 0.55,
                of: bg
            ) ?? colors.foreground
        )
    }

    /// Kept as a compatibility spelling for callers outside the current app.
    @MainActor
    static func github(dark: Bool) -> EditorPalette {
        theme(themeName: "", dark: dark)
    }
}
