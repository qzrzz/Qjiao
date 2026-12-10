# Local Patches in Qjiao

## SwiftUI Wrapper Target Split (`GhosttyTerminalSwiftUI`)

- Replaced `import SwiftUI` with `import Combine` in `Sources/GhosttyTerminal/State/TerminalViewState.swift` and `Sources/GhosttyTerminal/State/TerminalViewState+Mutation.swift`.
- Moved SwiftUI-only views and extensions (`TerminalSurfaceView.swift`, `TerminalViewRepresentable*.swift`, `TerminalColorScheme+SwiftUI.swift`, and `TerminalViewState.adopt(colorScheme:)`) into an optional `GhosttyTerminalSwiftUI` library/target in `Package.swift` depending on `GhosttyTerminal`.
- Made `AppTerminalView.onFocusChange`, `UITerminalView.onFocusChange`, and `TerminalSurfaceOptions.isEquivalent(to:)` `public` so `GhosttyTerminalSwiftUI` can build against `GhosttyTerminal` while `Qjiao` only links pure AppKit/Combine `GhosttyTerminal`.

## Dead `MSDisplayLink` Removal

- Removed unused `MSDisplayLink` dependency from `Package.swift` (`GhosttyTerminal` only depended on `DisplayLinkCallbackContext.timestamp` while already scheduling frames on `DispatchQueue.main.async`), replacing `tick(context:)` with `tick(timestamp:)` in `Sources/GhosttyTerminal/Surface/TerminalSurfaceCoordinator.swift`. This also eliminates `MSDisplayLink`'s `DisplayLink+SwiftUI.o` from downstream AppKit binaries.
