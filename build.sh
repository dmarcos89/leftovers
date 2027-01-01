#!/bin/bash
# Builds Leftovers.app with Apple's Command Line Tools. Xcode is not needed.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

flags=(-O -target "$(uname -m)-apple-macosx14.0" -module-cache-path build/modules)

# Some Command Line Tools updates leave an old module.modulemap next to its replacement, and Swift
# then refuses to build. Hide the old file for this build only. Nothing on the system changes.
swift_headers="$(xcode-select -p)/usr/include/swift"
if [[ -f "$swift_headers/module.modulemap" && -f "$swift_headers/bridging.modulemap" ]]; then
  : > build/empty.modulemap
  cat > build/overlay.yaml <<YAML
{"version":0,"case-sensitive":"false","roots":[{"name":"$swift_headers","type":"directory","contents":[
{"name":"module.modulemap","type":"file","external-contents":"$PWD/build/empty.modulemap"}]}]}
YAML
  flags+=(-vfsoverlay build/overlay.yaml -Xcc -ivfsoverlay -Xcc "$PWD/build/overlay.yaml")
fi

if [[ "${1:-}" == test ]]; then
  swiftc "${flags[@]}" Sources/Core/*.swift Tests/main.swift -o build/tests
  exec build/tests
fi

app=build/Leftovers.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
swiftc "${flags[@]}" Sources/Core/*.swift Sources/App/*.swift -o "$app/Contents/MacOS/Leftovers"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
