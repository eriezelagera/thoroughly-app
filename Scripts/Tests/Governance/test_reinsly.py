"""Offline consumer contracts. Installed skill discovery needs a separate host check."""

from pathlib import Path
import re
import tomllib
import unittest


ROOT = Path(__file__).resolve().parents[3]
CONFIG = (ROOT / ".reinsly/config.toml").read_text()
POLICY = tomllib.loads(CONFIG)
INSTRUCTIONS = (ROOT / "AGENTS.md").read_text()


class ProjectRoutingTests(unittest.TestCase):
    def test_shared_dispatch_has_no_locally_preferred_competitors(self):
        skills = ROOT / ".agents/skills"
        self.assertEqual({p.parent.name for p in skills.glob("*/SKILL.md")}, {"thoroughly-data-safety"})
        routes = {}
        assigned = set()
        for line in INSTRUCTIONS.splitlines():
            if not re.search(r"reinsly(?:-apple)?:", line):
                continue
            cells = line.strip("|").split("|")
            self.assertEqual(len(cells), 2, f"Route outside the owner table: {line}")
            task, owners = map(str.strip, cells)
            self.assertNotIn(task, routes)
            routes[task] = owners
            for skill in owners.split(", "):
                self.assertRegex(skill, r"^`reinsly(?:-apple)?:[a-z-]+`$")
                self.assertNotIn(skill, assigned)
                assigned.add(skill)
        for task, owner in {"Planning": "plan-implementation", "Implementation": "implement-change",
                            "Primary review": "review-code", "Validation": "validate-change",
                            "Naming and delivery preparation": "prepare-delivery",
                            "Resume and handoff": "resume-project-work"}.items():
            self.assertEqual(routes[task], f"`reinsly:{owner}`")

    def test_offline_vetoes_survive_missing_plugins(self):
        for guard in ("Administrator-free operation", "Refuse privileged execution",
                      "fresh, explicit review of exact paths", "Never permanently delete",
                      "Preserve recovery paths", "No real cleanup for development"):
            self.assertIn(guard, INSTRUCTIONS)
        self.assertIn("thoroughly-data-safety/SKILL.md", INSTRUCTIONS)
        self.assertIn("Scripts/check_pr_title.py", (ROOT / "docs/agent/shipping.md").read_text())
        role = tomllib.loads((ROOT / ".codex/agents/priority-reviewer.toml").read_text())
        self.assertEqual((role["model"], role["model_reasoning_effort"]), ("gpt-6.2-sol", "high"))

    def test_reviewed_reader_and_guide_mode(self):
        self.assertEqual(CONFIG.splitlines()[:2], [
            "# Git SHA-256 53010a04ce0ed1759eb87ab9feca243720c673b36f21cb5407c879853d41890c",
            "# Offline SHA-256 e3f957e6a314b4f782919a6df84a8d78ce5564424e07f26615b1e1fcf1d886fe",
        ])
        self.assertIs(type(POLICY["schema_version"]), int)
        self.assertEqual(POLICY["schema_version"], 2)
        self.assertEqual(POLICY["enforcement"]["tool_routing"], "guide")

    def test_active_hooks_match_reviewed_advisory_policy(self):
        expected = {
            "session_start": True, "pre_tool_use": True, "post_tool_use": True, "stop": False,
            "session": {"presence": True},
            "routing": dict.fromkeys(("shell", "markdown", "semantic", "logs", "apple"), True),
        }

        def check_table(actual, contract):
            self.assertEqual(actual.keys(), contract.keys())
            for key, value in contract.items():
                if isinstance(value, dict):
                    check_table(actual[key], value)
                else:
                    self.assertIs(actual[key], value)

        check_table(POLICY["hooks"], expected)
        routing = (ROOT / "docs/agent/tool-routing.md").read_text()
        section = routing.partition("## Shared hook policy")[2]
        fixture = re.search(r"^```toml\n(.*?)^```$", section, re.M | re.S)
        self.assertIsNotNone(fixture)
        check_table(tomllib.loads(fixture.group(1)), {"hooks": expected})

    def test_no_second_event_or_continuity_owner(self):
        self.assertEqual(POLICY["continuity"]["owner"], "provider")
        self.assertEqual(POLICY["continuity"]["checkpoint_dir"], ".agents/local")
        self.assertIs(POLICY["session"]["auto_title"], False)
        self.assertFalse((ROOT / ".codex/hooks.json").exists())
        self.assertFalse((ROOT / ".codex/config.toml").exists(),
                         "Review project overrides before relying on stock provider behavior")
        context = POLICY["tools"]["context"]
        self.assertEqual((context["provider"], context["mode"]), ("context-mode", "preferred"))
        self.assertNotIn("optional_operations", context)

    def test_capture_guard_precedes_checkpoint_access(self):
        self.assertLess(INSTRUCTIONS.index("docs/agent/tool-routing.md"),
                        INSTRUCTIONS.index("docs/agent/session-continuity.md"))
        routing = (ROOT / "docs/agent/tool-routing.md").read_text()
        privacy = routing.split("- **Privacy.**", 1)[1].split("- **Swift.**", 1)[0]
        for safeguard in ("Allow local Context Mode capture", "No restart is required",
                          "credentials", "raw logs", "private checkpoint contents",
                          "filter before capture", "Never transmit sensitive data externally",
                          "pause only the sensitive operation", "unavoidable raw private access",
                          "verify no context mode hooks, server or tools"):
            self.assertIn(safeguard.lower(), privacy.lower())
        self.assertNotIn("For private work apply", privacy)

    def test_apple_profile_preserves_local_tool_preferences(self):
        self.assertEqual(POLICY["profiles"], ["apple"])
        for tool, provider in (("shell", "rtk"), ("markdown", "mdq"), ("semantic", "serena")):
            self.assertEqual(POLICY["tools"][tool], {"mode": "preferred", "provider": provider})
        self.assertNotIn("apple_build", POLICY["tools"])

    def test_size_covers_production_and_excludes_fixtures(self):
        size = POLICY["size"]
        self.assertEqual(size["reference"], 500)
        self.assertEqual(set(size["include"]), {
            "Thoroughly/**", "Config/**", "Thoroughly.xcodeproj/project.pbxproj",
            "Plugins/builtin/**", "Packages/ThoroughlyCore/Package.swift", "Packages/ThoroughlyCore/Sources/**",
        })
        self.assertFalse(size.get("exclude"))
