"""Tests proving every rule in bin/lint rejects violations and accepts legitimate code."""
from __future__ import annotations

import importlib.machinery
import importlib.util
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
LINT_PATH = ROOT / "bin" / "lint"


def load_lint():
    loader = importlib.machinery.SourceFileLoader("kosmos_lint", str(LINT_PATH))
    spec = importlib.util.spec_from_loader("kosmos_lint", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


LINT = load_lint()


class RepoLintTests(unittest.TestCase):
    def make_repo(
        self,
        files: dict[str, str],
        executable: set[str] | None = None,
        owned_override: set[str] | None = None,
    ) -> tuple[tempfile.TemporaryDirectory, Path, list[str], set[str]]:
        tmp = tempfile.TemporaryDirectory()
        root = Path(tmp.name)
        tracked: list[str] = []
        for rel, content in files.items():
            p = root / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content, encoding="utf-8")
            if executable and rel in executable:
                p.chmod(0o755)
            tracked.append(rel)
        owned = owned_override if owned_override is not None else set(tracked)
        return tmp, root, tracked, owned

    def test_core_layer_handles_all_swift_import_forms(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosCore/Bad1.swift": "@preconcurrency import AppKit\n",
            "Sources/KosmosCore/Bad2.swift": "import struct Foundation.Date\n",
            "Sources/KosmosCore/Bad3.swift": "internal import KosmosSkyLight\n",
            "Sources/KosmosCore/Bad4.swift": "import `Foundation`\n",
            "Sources/KosmosCore/Bad5.swift": "#if os(macOS)\nimport AppKit\n#endif\n",
            "Sources/KosmosCore/Good.swift": (
                "import CoreGraphics\n"
                "// import AppKit\n"
                "/* import Foundation */\n"
                'let s = "import AppKit"\n'
            ),
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 5, findings)
            self.assertTrue(all("kosmos/core-layer" in f for f in findings))

    def test_ipc_rejects_qualified_foundation_and_accepts_darwin(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosIPC/Bad.swift": "import struct Foundation.Date\n",
            "Sources/kosmos/Good.swift": "import Darwin\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 1, findings)
            self.assertIn("kosmos/ipc-no-foundation", findings[0])

    def test_private_api_boundary_restricts_sweep_with_modifiers(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/Bad.swift": "internal import CKosmosSweep\n",
            "Sources/kosmos-probe/Good.swift": "import CKosmosSweep\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 1, findings)
            self.assertIn("kosmos/private-api-boundary", findings[0])

    def test_hiding_owner_multiline_regex_and_string_safety(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/Controller.swift": (
                "func f() -> Bool {\n"
                '    let example = "app.hide()"\n'
                '    let raw = #"app.unhide()"#\n'
                '    let ml = """\napp.hide()\n"""\n'
                "    let regexOnly = #/app.hide()/#\n"
                '    let quoteRegex = #/"/#\n'
                "    /* nested /* app.hide() */ comment */\n"
                "    let real = app.hide()\n"
                "    return real\n"
                "}\n"
            ),
            "Sources/KosmosApp/CondUnhide.swift": (
                "#if os(macOS)\n"
                "func u() -> Bool {\n"
                "    let hidden = app.unhide()\n"
                "    return hidden\n"
                "}\n"
                "#endif\n"
            ),
            "Sources/KosmosApp/Multiline.swift": (
                "func g() -> Int32 {\n"
                "    let result = AXUIElementSetAttributeValue(\n"
                "        element,\n"
                "        kAXMinimizedAttribute as CFString,\n"
                "        kCFBooleanTrue\n"
                "    )\n"
                "    return result\n"
                "}\n"
            ),
            "Sources/KosmosApp/QualifiedAX.swift": (
                "func q() {\n"
                "    _ = ApplicationServices.AXUIElementSetAttributeValue(\n"
                "        element,\n"
                "        ApplicationServices.kAXMinimizedAttribute as CFString,\n"
                "        kCFBooleanTrue\n"
                "    )\n"
                "}\n"
            ),
            "Sources/KosmosApp/Interp.swift": 'func h() { _ = "\\(app.unhide())" }\n',
            "Sources/KosmosApp/Hiding.swift": "func ok1() { let _ = app.hide() }\n",
            "Sources/KosmosApp/AppWorker.swift": (
                "func ok2() {\n"
                "    _ = AXUIElementSetAttributeValue(\n"
                "        el, kAXMinimizedAttribute as CFString, kCFBooleanTrue\n"
                "    )\n"
                "}\n"
            ),
            "Sources/kosmos-probe/Probe.swift": "func ok3() { _ = app.hide() }\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 5, findings)
            self.assertTrue(all("kosmos/hiding-owner" in f for f in findings))
            joined = "\n".join(findings)
            for name in ("Controller.swift", "CondUnhide.swift", "Multiline.swift", "QualifiedAX.swift", "Interp.swift"):
                self.assertIn(name, joined)

    def test_source_inventory_uses_exact_swiftpm_sources_and_script_inputs(self) -> None:
        real_owned = LINT.declared_package_files(ROOT)
        self.assertIn("Sources/KosmosCore/Session.swift", real_owned)
        self.assertIn("Sources/CKosmos/include/CKosmos.h", real_owned)
        self.assertIn("Tests/AppWorkerLifecycle/Check.swift", real_owned)
        self.assertIn("Tests/AppWorkerLifecycle/Shutdown.swift", real_owned)
        self.assertNotIn("Tests/AppWorkerLifecycle/Unused.swift", real_owned)
        self.assertNotIn("Tests/RepoChecks/Unused.swift", real_owned)

        tmp, root, files, _ = self.make_repo({
            "Sources/Kosmos/Dead.swift": "let x = 1\n",
            "Tests/KosmosCore/WrongTree.swift": "let y = 2\n",
            "Tests/AppWorkerLifecycle/Unused.swift": "let z = 3\n",
            "Tests/RepoChecks/Unused.swift": "let w = 4\n",
            "Sources/KosmosCore/UnlistedInTarget.swift": "let u = 5\n",
            "Sources/KosmosCore/Session.swift": "let ok = 6\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, real_owned)
            self.assertEqual(len(findings), 5, findings)
            self.assertTrue(all("kosmos/source-inventory" in f for f in findings))

    def test_suppression_rejects_disable_comments(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/A.swift": "// swiftlint:disable force_cast\n",
            "Sources/KosmosApp/B.swift": "// periphery:ignore\n",
            "Sources/KosmosApp/C.swift": "// ordinary comment\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 2, findings)
            self.assertTrue(all("kosmos/suppression" in f for f in findings))

    def test_unchecked_sendable_allowlist_and_qualified_form(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/NewBox.swift": "final class Box: @unchecked Sendable {}\n",
            "Sources/KosmosApp/QualifiedBox.swift": "final class QBox: @unchecked Swift.Sendable {}\n",
            "Sources/KosmosApp/ExtBox.swift": "struct S {}\nextension S: @unchecked Swift.Sendable {}\n",
            "Sources/KosmosApp/FocusKillSwitch.swift": "final class AllowedBox: @unchecked Sendable {}\n",
            "Sources/KosmosApp/CommentOnly.swift": "// @unchecked Sendable\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 3, findings)
            self.assertTrue(all("kosmos/unchecked-sendable" in f for f in findings))

    def test_max_lines_rejects_oversized_prod_file(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/Big.swift": "let x = 1\n" * (LINT.MAX_PROD_LINES + 1),
            "Sources/kosmos-probe/BigProbe.swift": "let x = 1\n" * (LINT.MAX_PROD_LINES + 50),
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 1, findings)
            self.assertIn("kosmos/max-lines", findings[0])

    def test_doc_links_rejects_broken_and_accepts_valid(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "docs/a.md": "See [b](b.md) and [missing](nope.md) and [web](https://example.com).\n",
            "docs/b.md": "# B\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 1, findings)
            self.assertIn("kosmos/doc-links", findings[0])
            self.assertIn("nope.md", findings[0])

    def test_hook_executable(self) -> None:
        tmp, root, files, owned = self.make_repo({
            ".githooks/pre-commit": "#!/bin/sh\n",
            ".githooks/pre-push": "#!/bin/sh\n",
        }, executable={".githooks/pre-push"})
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 1, findings)
            self.assertIn("kosmos/hook-executable", findings[0])

    def test_no_bridged_spaces_rejects_prod_and_allows_probes(self) -> None:
        tmp, root, files, owned = self.make_repo({
            "Sources/KosmosApp/Bad.swift": "func f() { _ = kosmos_holding_create() }\n",
            "Sources/CKosmos/Bad.m": 'Class c = NSClassFromString(@"SLSBridgedSpaceCreateOperation");\n',
            "Sources/KosmosApp/CommentOnly.swift": "// SLSBridgedSpaceCreateOperation is disabled on macOS 27.3+\nlet ok = 1\n",
            "Sources/CKosmosSweep/Probe.m": 'Class c = NSClassFromString(@"SLSBridgedSpaceCreateOperation");\n',
            "Sources/kosmos-probe/Probe.swift": "func p() { _ = kosmos_holding_create() }\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, owned)
            self.assertEqual(len(findings), 2, findings)
            self.assertTrue(all("kosmos/no-bridged-spaces" in f for f in findings))


if __name__ == "__main__":
    unittest.main()
