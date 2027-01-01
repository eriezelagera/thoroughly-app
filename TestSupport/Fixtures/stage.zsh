#!/bin/zsh
# Copy only project inputs to a unique test checkout. Never edit the working app.
set -euo pipefail
cd "${0:A:h}/../.."
[[ ! -L .build ]] || exit 1
mkdir -p .build
root="$(mktemp -d "$PWD/.build/fixture.XXXXXXXX")"
mkdir -p "$root"/{Config,Packages/ThoroughlyCore,Thoroughly.xcodeproj,Thoroughly}
cp -R Config/{App.xcconfig,Shared.xcconfig,Distribution,Info.plist} "$root/Config/"
cp -R Packages/ThoroughlyCore/{Package.swift,Sources,Tests} "$root/Packages/ThoroughlyCore/"
cp -R Plugins "$root/"
cp -R Thoroughly.xcodeproj/{project.pbxproj,xcshareddata} "$root/Thoroughly.xcodeproj/"
cp -R ThoroughlyTests ThoroughlyUITests *.xctestplan "$root/"
cp -R Thoroughly/Resources "$root/Thoroughly/"
case "$1" in
    review|bindings)
        cp -R Thoroughly/{App,Features} "$root/Thoroughly/"
        cp TestSupport/Fixtures/FixturePicker.swift "$root/Thoroughly/Features/Review/FolderPicker.swift"
        cp TestSupport/Fixtures/FixturePlugins.swift "$root/Thoroughly/Features/Plugins/PluginHost.swift"
        cp TestSupport/Fixtures/FixtureArtifacts.swift "$root/Thoroughly/Features/Review/TemporaryArtifactHost.swift"
        cp TestSupport/Fixtures/FixtureInsights.swift "$root/Thoroughly/Features/Intelligence/InsightEnvironment.swift"
        # Keep result rules in the same per-journal fixture domain as simulated consent.
        app=Thoroughly/App/ThoroughlyApp.swift
        [[ "$(grep -Fc 'ReviewModel(preferences: .standard)' "$app")" == 1 ]] || exit 1
        sed 's/ReviewModel(preferences: .standard)/ReviewModel(preferences: UserDefaults(suiteName: InsightEnvironment.domain))/' "$app" > "$root/$app"
        cp TestSupport/Fixtures/EmptyReview.swift "$root/Thoroughly/"
        # Only the disposable app wraps its sheet. Refuse to silently miss a changed call site.
        window=Thoroughly/Features/Review/ReviewWindow.swift
        [[ "$(grep -Fc 'ConfirmationSheet(model: model)' "$window")" == 1 ]] || exit 1
        sed 's/ConfirmationSheet(model: model)/RevocationSheet(model: model)/' "$window" > "$root/$window"
        cp TestSupport/Fixtures/RevocationSheet.swift "$root/Thoroughly/"
        cp TestSupport/Fixtures/RecoveryFixtureTests.swift "$root/Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests/"
        cp TestSupport/Fixtures/RecoveryFixture.swift "$root/Packages/ThoroughlyCore/Sources/ThoroughlyCore/"
        cp Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests/PaperStudio.swift "$root/Packages/ThoroughlyCore/Sources/ThoroughlyCore/"
        if grep -ERn --include='*.swift' 'ThoroughlyCore[.]Review|[.]trashItem[(]|Catalog[.]rules|Leftovers[.]rules|PluginStore[.]local|[.]inspectLocal[(]|TemporaryArtifactInspector[(][)][.]withVerifiedPath' "$root/Thoroughly"; then
            echo "Recheck fixture isolation." >&2
            exit 1
        fi
        echo 'PRODUCT_BUNDLE_IDENTIFIER = local.thoroughly.EmptyFixture' >> "$root/Config/Distribution/Direct.xcconfig"
        if [[ "$1" == bindings ]]; then
            cp -R "$root/Thoroughly/Features/Intelligence" "$root/ThoroughlyTests/"
            cp Thoroughly/Features/Review/InsightPanel.swift "$root/ThoroughlyTests/"
            cp Thoroughly/Features/Dashboard.swift "$root/ThoroughlyTests/"
            cp -R "$root/Thoroughly/Features/Plugins" "$root/ThoroughlyTests/"
            cp -R "$root/Thoroughly/Features/Discovery" "$root/ThoroughlyTests/"
            cp TestSupport/Fixtures/FixtureArtifacts.swift "$root/ThoroughlyTests/"
            cp TestSupport/Fixtures/{InsightConsentTests,EmptyStateTests}.swift "$root/ThoroughlyTests/"
            cp Thoroughly/Features/Review/{AppSettings,ReviewModel,FolderAccessCoordinator,ConfirmationSheet,FindingRow,FindingInspector,ReviewWindow,TemporaryArtifacts}.swift "$root/ThoroughlyTests/"
            cp Thoroughly/Features/Review/ReceiptView.swift TestSupport/Fixtures/{FixturePicker,ReviewBindingTests}.swift "$root/ThoroughlyTests/"
        fi
        ;;
    probe)
        cp TestSupport/Fixtures/ProbeApp.swift "$root/Thoroughly/"
        cp TestSupport/Fixtures/ProbeCore.swift "$root/Packages/ThoroughlyCore/Sources/ThoroughlyCore/"
        echo 'PRODUCT_BUNDLE_IDENTIFIER = local.thoroughly.ProbeDirect' >> "$root/Config/Distribution/Direct.xcconfig"
        echo 'PRODUCT_BUNDLE_IDENTIFIER = local.thoroughly.ProbeSandbox' >> "$root/Config/Distribution/AppStore.xcconfig"
        ;;
    *) exit 2 ;;
esac
echo "$root"
