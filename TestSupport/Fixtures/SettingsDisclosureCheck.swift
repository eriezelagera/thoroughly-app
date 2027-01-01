// Live regression. With the fresh EmptyFixture Settings window open, run
// swift TestSupport/Fixtures/SettingsDisclosureCheck.swift /path/to/fixture/Thoroughly.app
// Requires existing Accessibility access. Never press a preference control.
import AppKit

func fail(_ reason: String) -> Never {
    print("FAIL", reason)
    exit(1)
}

let fixtures = NSRunningApplication.runningApplications(withBundleIdentifier: "local.thoroughly.EmptyFixture")
guard CommandLine.arguments.count == 2, fixtures.count == 1, let fixture = fixtures.first,
      fixture.bundleURL?.path == CommandLine.arguments[1], AXIsProcessTrusted() else {
    fail("Expected one matching fixture and existing Accessibility access")
}
let app = AXUIElementCreateApplication(fixture.processIdentifier)

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}

func elements(_ root: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 20 else { fail("Unexpected Settings hierarchy") }
    let children = attribute(root, "AXChildren") as? [AXUIElement] ?? []
    return [root] + children.flatMap { elements($0, depth: depth + 1) }
}

enum Section: String, CaseIterable {
    case exclusions = "settings.exclusions"
    case recovery = "settings.recovery"

    var label: String {
        self == .exclusions ? "Excluded locations" : "Folder access and recovery"
    }

    var content: [String] {
        switch self {
        case .exclusions:
            return ["Library/Caches", "Library/Developer", ".gradle", ".npm"].map { "settings.exclude." + $0 }
        case .recovery:
            return ["settings.recovery.access", "settings.recovery.receipt"]
        }
    }
}

var expanded = Set<Section>()
var failures = 0
func check(_ condition: Bool, _ message: String) {
    if !condition {
        print("FAIL", message)
        failures += 1
    }
}

func verify(thenPress next: Section? = nil) {
    guard !fixture.isTerminated, let windows = attribute(app, "AXWindows") as? [AXUIElement],
          let window = windows.first(where: { attribute($0, "AXTitle") as? String == "Thoroughly Settings" })
    else { fail("Missing fixture Settings window") }
    let rows = elements(window)
    func matches(_ id: String) -> [AXUIElement] {
        rows.filter { attribute($0, "AXIdentifier") as? String == id }
    }
    var buttons = [Section: AXUIElement]()
    for section in Section.allCases {
        let headers = matches(section.rawValue)
        guard headers.count == 1, let button = headers.first,
              attribute(button, "AXRole") as? String == "AXButton",
              ["AXDescription", "AXTitle"].contains(where: { attribute(button, $0) as? String == section.label })
        else { fail("Missing or ambiguous named button " + section.rawValue) }
        buttons[section] = button
        let open = expanded.contains(section)
        let state = open ? "Expanded" : "Collapsed"
        let values = ["AXValue", "AXValueDescription"].compactMap { attribute(button, $0) as? String }
        check(values.contains(state), section.rawValue + " expected " + state + " got " + values.joined())
        for id in section.content {
            let items = matches(id)
            check(items.count == (open ? 1 : 0), id + " unexpected visibility")
            if open, section == .exclusions, let item = items.first {
                check((attribute(item, "AXValue") as? NSNumber)?.intValue == 0, id + " expected unchecked")
            }
        }
        print(section.rawValue, values.joined(), "content", section.content.filter { !matches($0).isEmpty }.count)
    }
    guard let next, let button = buttons[next] else { return }
    guard AXUIElementPerformAction(button, "AXPress" as CFString) == .success else { fail(next.rawValue + " press") }
    expanded.formSymmetricDifference([next])
    Thread.sleep(forTimeInterval: 0.6)
}

// Cover both mixed states and confirm that closing one leaves the other open.
verify(thenPress: .recovery)
verify(thenPress: .exclusions)
verify(thenPress: .recovery)
verify(thenPress: .exclusions)
verify()
guard failures == 0 else { fail("Settings disclosure assertions failed") }
print("PASS both Settings disclosures")
