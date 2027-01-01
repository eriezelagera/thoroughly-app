#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../.."
root="$(/bin/zsh TestSupport/Fixtures/stage.zsh probe)"
cd "$root"
sample="$root/$(uuidgen)"
mkdir -p "$sample/Grant/Parent/Child"
for scheme in Thoroughly Thoroughly-Store; do
    config=Debug
    [[ "$scheme" == Thoroughly ]] || config=AppStore
    xcodebuild build -project Thoroughly.xcodeproj -scheme "$scheme" -configuration "$config" \
        -destination 'platform=macOS' -derivedDataPath "$root/DerivedData" >&2
    app="$root/DerivedData/Build/Products/$config/Thoroughly.app"
    codesign --verify --strict "$app"
    echo "$config"
    if [[ "$config" == Debug ]]; then
        "$app/Contents/MacOS/Thoroughly" --fixture "$sample" --exercise
    fi
    "$app/Contents/MacOS/Thoroughly" --fixture "$sample" --observe
done
echo "Generated sample: $sample"
echo "Manual probe: $app"
