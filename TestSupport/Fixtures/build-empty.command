#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../.."
mode=review
[[ "${1:-}" == --bindings ]] && mode=bindings
root="$(/bin/zsh TestSupport/Fixtures/stage.zsh "$mode")"
cd "$root"
unset THOROUGHLY_TRASH_TEST THOROUGHLY_ACTIVITY_TEST
args=(-project Thoroughly.xcodeproj -scheme Thoroughly -configuration Debug
      -destination 'platform=macOS' -derivedDataPath "$root/DerivedData")
case "${1:-}" in
    --bindings)
        exec xcodebuild test "${args[@]}" -jobs 3 -testPlan Thoroughly -only-testing:ThoroughlyTests/ReviewBindingTests -only-testing:ThoroughlyTests/PluginBindingTests -only-testing:ThoroughlyTests/InsightConsentTests \
            -only-testing:ThoroughlyTests/EmptyStateTests -resultBundlePath "${2:-$root/Bindings.xcresult}"
        ;;
    --check)
        exec swift test --package-path Packages/ThoroughlyCore --filter RecoveryFixtureTests
        ;;
    --test)
        exec xcodebuild test "${args[@]}" -testPlan Fixture \
            -parallel-testing-enabled NO -resultBundlePath "${2:-$root/Fixture.xcresult}"
        ;;
    --compile) xcodebuild build-for-testing "${args[@]}" -testPlan Fixture >&2 ;;
    "") xcodebuild build "${args[@]}" >&2 ;;
    *) exit 2 ;;
esac
app="$root/DerivedData/Build/Products/Debug/Thoroughly.app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == local.thoroughly.EmptyFixture ]]
codesign --verify --strict "$app"
echo "$app"
