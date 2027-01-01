#!/bin/bash
# Builds Leftovers with Apple's Command Line Tools. Xcode is not needed.
#
#   ./build.sh          build/Leftovers.app for this Mac
#   ./build.sh test     checks the rules
#   ./build.sh dmg      build/Leftovers.dmg for Apple silicon and Intel
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

flags=(-O -module-cache-path build/modules)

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

# make_app <folder> <architecture>...
make_app() {
  local app="$1/Leftovers.app" slices=() arch
  shift
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp Info.plist "$app/Contents/Info.plist"
  cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
  for arch in "$@"; do
    swiftc "${flags[@]}" -target "$arch-apple-macosx14.0" Sources/Core/*.swift Sources/App/*.swift -o "build/Leftovers-$arch"
    slices+=("build/Leftovers-$arch")
  done
  lipo -create "${slices[@]}" -output "$app/Contents/MacOS/Leftovers"
  rm -f "${slices[@]}"
  codesign --force --sign - "$app"
}

case "${1:-}" in
  test)
    swiftc "${flags[@]}" -target "$(uname -m)-apple-macosx14.0" Sources/Core/*.swift Tests/main.swift -o build/tests
    exec build/tests
    ;;
  dmg)
    dmg=build/Leftovers.dmg # No version in the name, so links to the latest download keep working.
    rm -rf build/dmg "$dmg"
    mkdir -p build/dmg
    make_app build/dmg arm64 x86_64
    ln -s /Applications build/dmg/Applications
    hdiutil create -quiet -volname Leftovers -srcfolder build/dmg -fs HFS+ -format UDZO "$dmg"
    rm -rf build/dmg
    echo "Built $PWD/$dmg"
    shasum -a 256 "$dmg"
    ;;
  "")
    make_app build "$(uname -m)"
    echo "Built $PWD/build/Leftovers.app"
    ;;
  *)
    echo "usage: ./build.sh [test|dmg]" >&2
    exit 1
    ;;
esac
