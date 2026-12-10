//
//  TerminalColorScheme+SwiftUI.swift
//  libghostty-spm
//
//  Created by Lakr233 on 2026/3/17.
//

#if canImport(SwiftUI)
    import GhosttyTerminal
    import SwiftUI

    public extension TerminalColorScheme {
        init(_ colorScheme: ColorScheme) {
            switch colorScheme {
            case .dark:
                self = .dark
            default:
                self = .light
            }
        }
    }

    public extension TerminalViewState {
        func adopt(colorScheme: ColorScheme) {
            adopt(terminalColorScheme: TerminalColorScheme(colorScheme))
        }
    }
#endif
