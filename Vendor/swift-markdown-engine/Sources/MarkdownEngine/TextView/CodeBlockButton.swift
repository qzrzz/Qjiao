//
//  CodeBlockButton.swift
//  MarkdownEngine
//
//  Created by Luca Chen on 15.12.25
//  Purpose: Shows a small copy button overlay for each code block.
//

import AppKit

/// Position and content of a single fenced code block currently visible in
/// the editor.
///
/// Delivered to embedders through
/// ``NativeTextViewWrapper/onCodeBlockSelectionChange`` so they can overlay
/// a copy button (see ``CodeBlockButton``) at the right place.
public struct CodeBlockSelection: Identifiable, Sendable {
    /// Index of the source token, stable for as long as the block exists.
    public let id: Int
    /// Frame of the rendered code block in the text view's coordinate space.
    public let rect: CGRect
    /// Language tag declared after the opening fence (`` ```swift ``).
    public let language: String?
    /// Plain text content of the block, suitable for putting on the
    /// pasteboard.
    public let code: String

    public init(id: Int, rect: CGRect, language: String?, code: String) {
        self.id = id
        self.rect = rect
        self.language = language
        self.code = code
    }
}

/// Copy control an AppKit embedder can position at a code block's trailing edge.
public final class CodeBlockButton: NSButton {
    private let onCopy: () -> Void

    public init(selection: CodeBlockSelection, onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
        super.init(frame: .zero)
        title = selection.language?.uppercased() ?? ""
        image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        imagePosition = title.isEmpty ? .imageOnly : .imageTrailing
        controlSize = .small
        bezelStyle = .rounded
        target = self
        action = #selector(copyBlock)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func copyBlock() { onCopy() }
}
