"""Behavioral tests for bin/check caching, tree mutation, pre-push hook, and verify doctor."""
from __future__ import annotations

import importlib.machinery
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
CHECK_PATH = ROOT / "bin" / "check"
PRE_PUSH_PATH = ROOT / "bin" / ".." / ".githooks" / "pre-push"
DOCTOR_PATH = ROOT / ".agents" / "skills" / "verify" / "scripts" / "doctor.sh"


def load_check():
    loader = importlib.machinery.SourceFileLoader("kosmos_check", str(CHECK_PATH))
    spec = importlib.util.spec_from_loader("kosmos_check", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


CHECK = load_check()
GIT_LOCAL_ENV_VARS = set(
    subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split()
)


def isolated_git_env(extra: dict[str, str] | None = None) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if k not in GIT_LOCAL_ENV_VARS}
    if extra:
        env.update(extra)
    return env


class CheckAndHooksTests(unittest.TestCase):
    def make_git_repo(self) -> tuple[tempfile.TemporaryDirectory, Path]:
        tmp = tempfile.TemporaryDirectory()
        root = Path(tmp.name)
        env = isolated_git_env()
        subprocess.run(["git", "init", "-q"], cwd=root, env=env, check=True)
        subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=root, env=env, check=True)
        subprocess.run(["git", "config", "user.name", "Test"], cwd=root, env=env, check=True)
        (root / "file.txt").write_text("v1\n", encoding="utf-8")
        subprocess.run(["git", "add", "file.txt"], cwd=root, env=env, check=True)
        subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=root, env=env, check=True)
        return tmp, root

    def write_stub(self, path: Path, body: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
        path.chmod(0o755)

    def test_check_cache_hits_and_invalidates_on_tool_change_or_missing_tool(self) -> None:
        tmp, root = self.make_git_repo()
        with tmp, tempfile.TemporaryDirectory() as aux_dir:
            aux = Path(aux_dir)
            tools_dir = aux / "tools"
            log_file = aux / "runs.jsonl"
            counter = aux / "counter"
            self.write_stub(tools_dir / "fake-tool", "echo v1")
            env = isolated_git_env({"PATH": f"{tools_dir}:{os.environ.get('PATH', '')}"})
            req = (("fake-tool", []), ("git", ["--version"]))
            stages = [("count", ["/bin/sh", "-c", f"echo ran >> '{counter}'"], False)]

            # First run executes stage and caches pass.
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=stages, required_tools=req), 0)
            self.assertEqual(len(counter.read_text().splitlines()), 1)

            # Second run with identical tree + toolchain hits cache.
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=stages, required_tools=req), 0)
            self.assertEqual(len(counter.read_text().splitlines()), 1)

            # Changing tool version invalidates cache and reruns.
            self.write_stub(tools_dir / "fake-tool", "echo v2")
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=stages, required_tools=req), 0)
            self.assertEqual(len(counter.read_text().splitlines()), 2)

            # Removing tool from PATH fails immediately even with warm cache.
            (tools_dir / "fake-tool").unlink()
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=stages, required_tools=req), 1)
            self.assertEqual(len(counter.read_text().splitlines()), 2)

    def test_check_fails_when_tree_mutates_during_run(self) -> None:
        tmp, root = self.make_git_repo()
        with tmp:
            log_file = root / ".state" / "runs.jsonl"
            req = (("git", ["--version"]),)
            stages = [("mutate", ["/bin/sh", "-c", f"echo changed >> '{root}/file.txt'"], False)]
            rc = CHECK.run_check(root, env=isolated_git_env(), log_path=log_file, stages=stages, required_tools=req)
            self.assertEqual(rc, 1)

    def test_pre_push_hook_enforces_exact_head_and_clean_tree(self) -> None:
        tmp, root = self.make_git_repo()
        with tmp, tempfile.TemporaryDirectory() as aux_dir:
            env = isolated_git_env()
            hook = root / ".githooks" / "pre-push"
            hook.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(PRE_PUSH_PATH.resolve(), hook)
            hook.chmod(0o755)
            # Stub bin/check to record invocations outside the repo and pass.
            marker = Path(aux_dir) / "check-ran"
            self.write_stub(root / "bin" / "check", f"echo ok > '{marker}'\nexit 0")
            subprocess.run(["git", "add", ".githooks", "bin/check"], cwd=root, env=env, check=True)
            subprocess.run(["git", "commit", "-q", "-m", "hooks"], cwd=root, env=env, check=True)
            head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, env=env, text=True).strip()
            prev = subprocess.check_output(["git", "rev-parse", "HEAD~1"], cwd=root, env=env, text=True).strip()

            # 1. Pushing an older commit while HEAD differs is rejected.
            p1 = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"refs/heads/other {prev} refs/heads/other 0000\n",
                text=True, capture_output=True,
            )
            self.assertNotEqual(p1.returncode, 0)
            self.assertFalse(marker.exists())

            # 2. Pushing HEAD with unstaged local edits is rejected.
            (root / "file.txt").write_text("dirty\n", encoding="utf-8")
            p2 = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"refs/heads/main {head} refs/heads/main 0000\n",
                text=True, capture_output=True,
            )
            self.assertNotEqual(p2.returncode, 0)
            self.assertFalse(marker.exists())
            subprocess.run(["git", "checkout", "--", "file.txt"], cwd=root, env=env, check=True)

            # 2b. Untracked file is rejected even when status.showUntrackedFiles=no.
            subprocess.run(["git", "config", "status.showUntrackedFiles", "no"], cwd=root, env=env, check=True)
            (root / "sneaky.swift").write_text("let sneaky = 1\n", encoding="utf-8")
            p2b = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"refs/heads/main {head} refs/heads/main 0000\n",
                text=True, capture_output=True,
            )
            self.assertNotEqual(p2b.returncode, 0)
            self.assertFalse(marker.exists())
            (root / "sneaky.swift").unlink()

            # 3. Clean HEAD push runs bin/check and succeeds.
            p3 = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"refs/heads/main {head} refs/heads/main 0000\n",
                text=True, capture_output=True,
            )
            self.assertEqual(p3.returncode, 0, p3.stderr)
            self.assertTrue(marker.exists())

            # 3b. Post-check revalidation rejects a tree that became dirty before push completed.
            self.write_stub(root / "bin" / "check", f"echo late > '{root}/late.txt'\nexit 0")
            subprocess.run(["git", "add", "bin/check"], cwd=root, env=env, check=True)
            subprocess.run(["git", "commit", "-q", "-m", "mutating check stub"], cwd=root, env=env, check=True)
            head2 = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=root, env=env, text=True).strip()
            p3b = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"refs/heads/main {head2} refs/heads/main 0000\n",
                text=True, capture_output=True,
            )
            self.assertNotEqual(p3b.returncode, 0)
            (root / "late.txt").unlink()

            # 4. Deletion-only push succeeds without requiring check.
            marker.unlink()
            zero = "0" * 40
            p4 = subprocess.run(
                [str(hook)], cwd=root, env=env, input=f"(delete) {zero} refs/heads/old {head2}\n",
                text=True, capture_output=True,
            )
            self.assertEqual(p4.returncode, 0, p4.stderr)
            self.assertFalse(marker.exists())

    def test_pre_push_dry_run_from_linked_worktree_isolates_fixture_git_ops(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            env = isolated_git_env()
            remote = base / "remote.git"
            main_repo = base / "main"
            wt = base / "linked-wt"

            subprocess.run(["git", "init", "--bare", "-q", str(remote)], env=env, check=True)
            subprocess.run(["git", "init", "-q", str(main_repo)], env=env, check=True)
            subprocess.run(["git", "config", "user.name", "Outer Sentinel"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "config", "user.email", "outer@example.com"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "config", "core.hooksPath", ".githooks"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "remote", "add", "origin", str(remote)], cwd=main_repo, env=env, check=True)

            hook = main_repo / ".githooks" / "pre-push"
            hook.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(PRE_PUSH_PATH.resolve(), hook)
            hook.chmod(0o755)
            log_file = base / "push-check-runs.jsonl"
            # Run the real bin/check module on a cache miss, invoking test_check's make_git_repo().
            self.write_stub(
                main_repo / "bin" / "check",
                "exec python3 -c '\n"
                "import importlib.machinery, importlib.util, sys\n"
                "from pathlib import Path\n"
                f"loader = importlib.machinery.SourceFileLoader(\"c\", \"{CHECK_PATH}\")\n"
                "spec = importlib.util.spec_from_loader(\"c\", loader)\n"
                "mod = importlib.util.module_from_spec(spec)\n"
                "loader.exec_module(mod)\n"
                "stages = [(\"repo rule tests\", [\"python3\", \"-m\", \"unittest\", \"discover\", "
                f"\"-s\", \"{ROOT}/Tests/RepoChecks\", \"-p\", \"test_check.py\", "
                "\"-k\", \"test_check_fails_when_tree_mutates_during_run\"], False)]\n"
                f"sys.exit(mod.run_check(Path.cwd(), log_path=Path(\"{log_file}\"), "
                "stages=stages, required_tools=((\"git\", [\"--version\"]),)))\n"
                "'",
            )
            subprocess.run(["git", "add", ".githooks/pre-push", "bin/check"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "worktree", "add", "-q", "-b", "feat", str(wt)], cwd=main_repo, env=env, check=True)

            wt_head_before = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=wt, env=env, text=True).strip()
            wt_git_dir = subprocess.check_output(
                ["git", "rev-parse", "--absolute-git-dir"], cwd=wt, env=env, text=True
            ).strip()
            push = subprocess.run(
                ["git", "push", "--dry-run", "origin", "HEAD"],
                cwd=wt,
                env=env,
                text=True,
                capture_output=True,
            )
            self.assertEqual(push.returncode, 0, f"stdout={push.stdout}\nstderr={push.stderr}")
            self.assertTrue(log_file.is_file())

            # Also verify direct test execution isolates itself even when GIT_DIR points at the outer worktree.
            direct_env = dict(env)
            direct_env["GIT_DIR"] = wt_git_dir
            direct = subprocess.run(
                [
                    "python3", "-m", "unittest", "discover",
                    "-s", str(ROOT / "Tests" / "RepoChecks"),
                    "-p", "test_check.py",
                    "-k", "test_check_fails_when_tree_mutates_during_run",
                ],
                cwd=wt,
                env=direct_env,
                text=True,
                capture_output=True,
            )
            self.assertEqual(direct.returncode, 0, f"stdout={direct.stdout}\nstderr={direct.stderr}")

            # Outer config, HEAD, and index/status must be completely untouched.
            self.assertEqual(
                subprocess.check_output(["git", "config", "--get", "user.name"], cwd=main_repo, env=env, text=True).strip(),
                "Outer Sentinel",
            )
            self.assertEqual(
                subprocess.check_output(["git", "config", "--get", "user.email"], cwd=main_repo, env=env, text=True).strip(),
                "outer@example.com",
            )
            self.assertEqual(
                subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=wt, env=env, text=True).strip(),
                wt_head_before,
            )
            self.assertEqual(
                subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=all"], cwd=wt, env=env, text=True),
                "",
            )

    def test_pre_push_reuses_direct_check_cache_hit(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            env = isolated_git_env()
            remote = base / "remote.git"
            main_repo = base / "main"
            wt = base / "linked-wt"
            log_file = base / "check-runs.jsonl"
            counter = base / "stage-runs"

            subprocess.run(["git", "init", "--bare", "-q", str(remote)], env=env, check=True)
            subprocess.run(["git", "init", "-q", str(main_repo)], env=env, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "config", "core.hooksPath", ".githooks"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "remote", "add", "origin", str(remote)], cwd=main_repo, env=env, check=True)

            hook = main_repo / ".githooks" / "pre-push"
            hook.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(PRE_PUSH_PATH.resolve(), hook)
            hook.chmod(0o755)
            self.write_stub(
                main_repo / "bin" / "check",
                "exec python3 -c '\n"
                "import importlib.machinery, importlib.util, sys\n"
                "from pathlib import Path\n"
                f"loader = importlib.machinery.SourceFileLoader(\"c\", \"{CHECK_PATH}\")\n"
                "spec = importlib.util.spec_from_loader(\"c\", loader)\n"
                "mod = importlib.util.module_from_spec(spec)\n"
                "loader.exec_module(mod)\n"
                f"stages = [(\"count\", [\"/bin/sh\", \"-c\", \"echo ran >> \\\"{counter}\\\"\"], False)]\n"
                f"sys.exit(mod.run_check(Path.cwd(), log_path=Path(\"{log_file}\"), "
                "stages=stages, required_tools=((\"git\", [\"--version\"]),)))\n"
                "'",
            )
            subprocess.run(["git", "add", ".githooks/pre-push", "bin/check"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=main_repo, env=env, check=True)
            subprocess.run(["git", "worktree", "add", "-q", "-b", "feat", str(wt)], cwd=main_repo, env=env, check=True)

            # Direct bin/check populates the cache.
            direct = subprocess.run([str(wt / "bin" / "check")], cwd=wt, env=env, text=True, capture_output=True)
            self.assertEqual(direct.returncode, 0, direct.stderr)
            self.assertEqual(len(counter.read_text().splitlines()), 1)

            # Real git push --dry-run (which prepends git-core to PATH) must reuse that cache entry.
            push = subprocess.run(
                ["git", "push", "--dry-run", "origin", "HEAD"],
                cwd=wt,
                env=env,
                text=True,
                capture_output=True,
            )
            self.assertEqual(push.returncode, 0, f"stdout={push.stdout}\nstderr={push.stderr}")
            self.assertEqual(len(counter.read_text().splitlines()), 1, f"hook missed direct cache: {push.stdout}")

    def test_doctor_requires_exact_version_and_cli_success(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            app = base / "Kosmos.app"
            plist = app / "Contents" / "Info.plist"
            plist.parent.mkdir(parents=True)
            cli = base / "kosmos"

            def write_plist(source: str | None) -> None:
                src_xml = f"<key>KosmosSource</key><string>{source}</string>" if source is not None else ""
                plist.write_text(
                    '<?xml version="1.0" encoding="UTF-8"?>'
                    '<plist version="1.0"><dict>'
                    '<key>CFBundleShortVersionString</key><string>0.1.0</string>'
                    '<key>KosmosRecordVersion</key><string>1</string>'
                    f"{src_xml}</dict></plist>\n",
                    encoding="utf-8",
                )

            def run_doctor(cli_body: str, source: str | None) -> subprocess.CompletedProcess:
                write_plist(source)
                self.write_stub(cli, cli_body)
                env = dict(os.environ)
                env["KOSMOS_APP_PATH"] = str(app)
                env["KOSMOS_CLI_PATH"] = str(cli)
                env["KOSMOS_DOCTOR_SKIP_PROC"] = "1"
                env["KOSMOS_DOCTOR_SKIP_LOG"] = "1"
                return subprocess.run([str(DOCTOR_PATH)], env=env, text=True, capture_output=True)

            # Exact version match succeeds.
            ok = run_doctor('if [ "$1" = "ping" ]; then echo pong; else echo "0.1.0 (main ad90487)"; fi', "main ad90487")
            self.assertEqual(ok.returncode, 0, ok.stderr)

            # Substring mismatch (+uncommitted) fails.
            dirty = run_doctor(
                'if [ "$1" = "ping" ]; then echo pong; else echo "0.1.0 (main ad90487 +uncommitted)"; fi',
                "main ad90487",
            )
            self.assertNotEqual(dirty.returncode, 0)

            # Missing KosmosSource fails even when CLI outputs something.
            missing = run_doctor('if [ "$1" = "ping" ]; then echo pong; else echo "0.1.0 (main ad90487)"; fi', None)
            self.assertNotEqual(missing.returncode, 0)

            # Non-zero CLI version exit fails.
            bad_ver = run_doctor('if [ "$1" = "ping" ]; then echo pong; else echo "connection failed"; exit 1; fi', "main ad90487")
            self.assertNotEqual(bad_ver.returncode, 0)

    def test_doc_surface_stage_wired_and_rejects_violations(self) -> None:
        self.assertIn(("steez", ["version"]), CHECK.REQUIRED_TOOLS)
        env = isolated_git_env()
        doc_stages = [s for s in CHECK.default_stages(ROOT, env) if s[0] == "doc surface"]
        self.assertEqual(len(doc_stages), 1)

        tmp, root = self.make_git_repo()
        with tmp, tempfile.TemporaryDirectory() as aux_dir:
            log_file = Path(aux_dir) / "runs.jsonl"
            req = (("git", ["--version"]), ("steez", ["version"]))

            (root / "AGENTS.md").write_text("# Repo\n\nSee [docs/README.md](docs/README.md).\n", encoding="utf-8")
            (root / "CLAUDE.md").write_text("@AGENTS.md\n", encoding="utf-8")
            (root / "docs").mkdir()
            (root / "docs" / "README.md").write_text("# Docs\n\n- [guide.md](guide.md)\n", encoding="utf-8")
            (root / "docs" / "guide.md").write_text("# Guide\n\nKeep rules concise.\n", encoding="utf-8")

            # Clean doc surface passes.
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=doc_stages, required_tools=req), 0)

            # Dated history line fails.
            (root / "docs" / "guide.md").write_text("# Guide\n\nOn 2026-10-01 this broke.\n", encoding="utf-8")
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=doc_stages, required_tools=req), 1)

            # Allowed platform check date passes.
            (root / "docs" / "guide.md").write_text("# Guide\n\nPlatform quirk (checked 2026-10-01).\n", encoding="utf-8")
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=doc_stages, required_tools=req), 0)

            # Unreachable doc fails.
            (root / "docs" / "orphan.md").write_text("# Orphan\n\nUnlinked.\n", encoding="utf-8")
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=doc_stages, required_tools=req), 1)
            (root / "docs" / "orphan.md").unlink()
            self.assertEqual(CHECK.run_check(root, env=env, log_path=log_file, stages=doc_stages, required_tools=req), 0)


if __name__ == "__main__":
    unittest.main()
