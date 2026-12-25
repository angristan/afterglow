#!/bin/bash
set -euo pipefail

# SwiftPM builds the executable, but doesn't package the Shortcuts action catalog.
app="$(cd "$1" && pwd)"
bin="$(swift build -c release --show-bin-path)"
triple="$(uname -m)-apple-macosx15.0"
printf '%s\n' "$PWD"/Sources/Afterglow/*.swift > .build/actions.sources
printf '%s\n' '["AppIntent"]' > .build/actions.protocols
printf '%s\n' "$PWD/.build/actions.swiftconstvalues" > .build/actions.constlist
swiftc -typecheck -whole-module-optimization -parse-as-library -swift-version 6 \
    -module-name Afterglow -target "$triple" -I "$bin" -I "$bin/Modules" \
    -Xfrontend -const-gather-protocols-file -Xfrontend .build/actions.protocols \
    -emit-const-values-path .build/actions.swiftconstvalues "$PWD"/Sources/Afterglow/*.swift

options=()
help="$(xcrun appintentsmetadataprocessor --help 2>&1 || true)"
if [[ "$help" == *--binary-file* ]]; then
    options+=(--binary-file "$app/Contents/MacOS/Afterglow")
fi
if [[ "$help" == *--compile-time-extraction* ]]; then
    options+=(--compile-time-extraction)
fi
xcrun appintentsmetadataprocessor --module-name Afterglow \
    --output "$app/Contents/Resources" --platform-family macOS \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" \
    --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
    --target-triple "$triple" --deployment-target 15.0 \
    --source-file-list .build/actions.sources --swift-const-vals-list .build/actions.constlist \
    ${options[@]+"${options[@]}"}
test -s "$app/Contents/Resources/Metadata.appintents/extract.actionsdata"
