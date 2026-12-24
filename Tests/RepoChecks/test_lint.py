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

TEST_ALLOWED_DIRS = {
    "Sources/KosmosCore/",
    "Sources/KosmosIPC/",
    "Sources/KosmosApp/",
    "Sources/kosmos/",
    "Sources/kosmos-probe/",
    "Tests/KosmosCoreTests/",
    "Tests/AppWorkerLifecycle/",
    "Tests/RepoChecks/",
}


class RepoLintTests(unittest.TestCase):
    def make_repo(self, files: dict[str, str], executable: set[str] | None = None) -> tuple[tempfile.TemporaryDirectory, Path, list[str]]:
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
        return tmp, root, tracked

    def test_core_layer_rejects_appkit_and_accepts_coregraphics(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosCore/Bad.swift": "import AppKit\n",
            "Sources/KosmosCore/Good.swift": "import CoreGraphics\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/core-layer", findings[0])
            self.assertIn("Bad.swift", findings[0])

    def test_ipc_rejects_foundation_and_accepts_darwin(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosIPC/Bad.swift": "import Foundation\n",
            "Sources/kosmos/Good.swift": "import Darwin\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/ipc-no-foundation", findings[0])

    def test_private_api_boundary_restricts_sweep_to_probe(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosApp/Bad.swift": "import CKosmosSweep\n",
            "Sources/kosmos-probe/Good.swift": "import CKosmosSweep\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/private-api-boundary", findings[0])

    def test_hiding_owner_rejects_unowned_hide_and_accepts_owner(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosApp/Controller.swift": "let _ = app.hide()\n",
            "Sources/KosmosApp/Hiding.swift": "let _ = app.hide()\n",
            "Sources/KosmosApp/Other.swift": "AXUIElementSetAttributeValue(el, kAXMinimizedAttribute, kCFBooleanTrue)\n",
            "Sources/KosmosApp/AppWorker.swift": "AXUIElementSetAttributeValue(el, kAXMinimizedAttribute, kCFBooleanTrue)\n",
            "Sources/kosmos-probe/Probe.swift": "let _ = app.hide()\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 2)
            self.assertTrue(all("kosmos/hiding-owner" in f for f in findings))

    def test_source_inventory_uses_real_swiftpm_targets(self) -> None:
        real_dirs = LINT.declared_package_dirs(ROOT)
        self.assertIn("Sources/KosmosCore/", real_dirs)
        self.assertNotIn("Sources/Kosmos/", real_dirs)
        self.assertNotIn("Tests/KosmosCore/", real_dirs)

        tmp, root, files = self.make_repo({
            "Sources/Kosmos/Dead.swift": "let x = 1\n",
            "Tests/KosmosCore/WrongTree.swift": "let y = 2\n",
            "Sources/OrphanTarget/Dead.swift": "let z = 3\n",
            "Sources/KosmosCore/Ok.swift": "let ok = 4\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, real_dirs)
            self.assertEqual(len(findings), 3)
            self.assertTrue(all("kosmos/source-inventory" in f for f in findings))

    def test_suppression_rejects_disable_comments(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosApp/A.swift": "// swiftlint:disable force_cast\n",
            "Sources/KosmosApp/B.swift": "// periphery:ignore\n",
            "Sources/KosmosApp/C.swift": "// ordinary comment\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 2)
            self.assertTrue(all("kosmos/suppression" in f for f in findings))

    def test_unchecked_sendable_allowlist(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosApp/NewBox.swift": "final class Box: @unchecked Sendable {}\n",
            "Sources/KosmosApp/Hiding.swift": "final class HidingStore: @unchecked Sendable {}\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/unchecked-sendable", findings[0])

    def test_max_lines_rejects_oversized_prod_file(self) -> None:
        tmp, root, files = self.make_repo({
            "Sources/KosmosApp/Big.swift": "let x = 1\n" * (LINT.MAX_PROD_LINES + 1),
            "Sources/kosmos-probe/BigProbe.swift": "let x = 1\n" * (LINT.MAX_PROD_LINES + 50),
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/max-lines", findings[0])

    def test_doc_links_rejects_broken_and_accepts_valid(self) -> None:
        tmp, root, files = self.make_repo({
            "docs/a.md": "See [b](b.md) and [missing](nope.md) and [web](https://example.com).\n",
            "docs/b.md": "# B\n",
        })
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/doc-links", findings[0])
            self.assertIn("nope.md", findings[0])

    def test_hook_executable(self) -> None:
        tmp, root, files = self.make_repo({
            ".githooks/pre-commit": "#!/bin/sh\n",
            ".githooks/pre-push": "#!/bin/sh\n",
        }, executable={".githooks/pre-push"})
        with tmp:
            findings = LINT.check_repo(root, files, TEST_ALLOWED_DIRS)
            self.assertEqual(len(findings), 1)
            self.assertIn("kosmos/hook-executable", findings[0])


if __name__ == "__main__":
    unittest.main()
