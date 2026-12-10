#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
products=${QJIAO_TEST_PRODUCTS:-/tmp/qjiao-appkit-validation-products}
sdk=$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.0.sdk
# 测试程序与 Pierre 的 SwiftPM 资源 bundle 放在同一构建目录。
xcrun swiftc -D WORKSPACE_DIFF_TEST -parse-as-library -default-isolation MainActor \
  -sdk "$sdk" -module-cache-path /tmp/qjiao-appkit-module-cache \
  -I "$products" "$products/PierreDiffsSwift.o" \
  kero/DiffTab.swift kero/DiffControlsNSView.swift \
  kero/DiffPaneView.swift kero/DiffWebHostView.swift \
  kero/Panes.swift kero/PaneWorkspaceView.swift kero/TabSplitDragController.swift \
  kero/SubprocessRunner.swift kero/RuntimeDiagnostics.swift \
  kero/L10n/{L10n,zh-Hans,ja}.swift \
  scripts/test-fixtures/DiffDependencies.swift \
  scripts/test-fixtures/PaneWorkspaceModels.swift \
  scripts/run-appkit-diff-tests.swift \
  -o "$products/qjiao-appkit-diff-tests"
