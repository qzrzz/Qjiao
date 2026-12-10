#!/bin/zsh
set -euo pipefail

# 复用应用构建的原生 STTextView 模块；不链接它的 SwiftUI 封装。
cd "${0:A:h:h}"
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
qjiao_products=${QJIAO_TEST_PRODUCTS:-/tmp/qjiao-appkit-validation-products}
qjiao_sdk=$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.0.sdk
qjiao_entry=${1:-scripts/run-appkit-source-tests.swift}
qjiao_output=${2:-/tmp/qjiao-appkit-source-tests}
if (( $# > 0 )); then shift; fi
if (( $# > 0 )); then shift; fi
xcrun swiftc -parse-as-library -default-isolation MainActor \
  -sdk "$qjiao_sdk" -module-cache-path /tmp/qjiao-appkit-module-cache \
  -I "$qjiao_products" -I Vendor/STTextView/Sources/STObjCLandShim/include \
  kero/FindAction.swift kero/EditorState.swift kero/FileTab.swift \
  kero/EditorFind.swift kero/EditorFormatter.swift \
  kero/MarkdownSourceLine.swift kero/MarkdownImageInsert.swift \
  kero/MarkdownHTML.swift kero/NativeMarkdownPreviewView.swift \
  kero/SourceEditorHostView.swift kero/MarkdownFilePaneView.swift \
  kero/MarkdownWysiwygEditor.swift \
  kero/NativeTextStatusBar.swift kero/TextFilePaneView.swift \
  kero/ImageBackgroundMode.swift kero/SVGPreviewPaneView.swift \
  kero/ImageFilePaneView.swift kero/ImageMetadata.swift kero/ImageViewportTransform.swift \
  kero/NativeImageCanvas.swift kero/NativeImageRuler.swift kero/NativeImageGuides.swift \
  kero/ImageComparisonDropView.swift kero/NativeImageComparisonView.swift kero/NativeImageToolbar.swift \
  kero/FilePreviewSplitHandle.swift \
  kero/HexSearchTypes.swift kero/HexEditor.swift \
  kero/PreferredScrollerScrollView.swift kero/HexEditorHostView.swift \
  kero/HexSingleLineInput.swift kero/HexEditorToolbar.swift \
  kero/NativeMenuAction.swift kero/NativeFileStatusBars.swift \
  kero/HexFilePaneView.swift kero/FilePaneSurface.swift \
  kero/RuntimeDiagnostics.swift kero/SubprocessRunner.swift \
  kero/L10n/L10n.swift kero/L10n/zh-Hans.swift kero/L10n/ja.swift \
  scripts/test-fixtures/SourceDependencies.swift "$qjiao_entry" \
  "$qjiao_products/STTextView.o" "$qjiao_products/STTextViewAppKit.o" \
  "$qjiao_products/STTextViewCommon.o" "$qjiao_products/STTextKitPlus.o" \
  "$qjiao_products/CoreTextSwift.o" "$qjiao_products/STObjCLandShim.o" \
  "$qjiao_products"/{MarkdownEngine,MarkdownEngineCodeBlocks,Highlighter}.o \
  "$@" -o "$qjiao_output"
