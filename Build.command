#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
[[ $# == 0 || ( $# == 1 && "${1:-}" == --build-only ) ]] || { echo "Usage: ./Build.command [--build-only]" >&2; exit 2; }
[[ ! -L dist && ! -L .build ]] || { echo "Refusing linked output directory." >&2; exit 1; }
/usr/bin/python3 -I -B Scripts/generate_catalog.py --check
mkdir -p .build dist
derived="$PWD/.build/Direct"
xcodebuild -project Thoroughly.xcodeproj -scheme Thoroughly -configuration Release \
    ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO \
    -destination 'platform=macOS' -derivedDataPath "$derived" build
binary="$derived/Build/Products/Release/Thoroughly.app/Contents/MacOS/Thoroughly"
sections="$(/usr/bin/otool -arch all -l "$binary")"
if [[ "$sections" != *LC_BUILD_VERSION* || "$sections" == *__llvm_prf* || "$sections" == *__llvm_cov* ]]; then
    echo "Cannot verify a Direct build without profiling instrumentation." >&2
    exit 1
fi
app="$PWD/dist/Thoroughly.app"
stage="$(mktemp -d "$PWD/dist/.build.XXXXXXXX")"
ditto "$derived/Build/Products/Release/Thoroughly.app" "$stage/Thoroughly.app"
codesign --verify --strict "$stage/Thoroughly.app"
catalog="ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/builtin/catalog.json"
cmp "Packages/ThoroughlyCore/Sources/ThoroughlyCore/Plugins/builtin/catalog.json" \
    "$stage/Thoroughly.app/Contents/Resources/$catalog"
prompts="ThoroughlyCore_ThoroughlyCore.bundle/Contents/Resources/Prompts/v1.json"
cmp "Packages/ThoroughlyCore/Sources/ThoroughlyCore/Intelligence/Prompts/v1.json" \
    "$stage/Thoroughly.app/Contents/Resources/$prompts"
[[ "$(plutil -extract CFBundleIdentifier raw "$stage/Thoroughly.app/Contents/Info.plist")" == com.prgrnnr.Thoroughly ]]
if [[ -e "$app" || -L "$app" ]]; then
    [[ -d "$app" && ! -L "$app" ]] || { echo "Unexpected output path. Existing item preserved." >&2; exit 1; }
    mv "$app" "$stage/previous.app"
    echo "Previous build retained at $stage/previous.app"
fi
mv "$stage/Thoroughly.app" "$app"
rmdir "$stage" 2>/dev/null || true
echo "Built $app"
if [[ $# == 0 ]]; then open "$app"; fi
