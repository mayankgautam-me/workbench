"""Offline tests for the guided GitHub checkout logic."""
import importlib.util
import json
from pathlib import Path
import tempfile
import subprocess
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("setup", Path(__file__).parents[1] / "scripts/github-setup.py")
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)


def repo(owner, name):
    return {"owner": {"login": owner}, "name": name}


class GitHubSetup(unittest.TestCase):
    def test_inventory(self):
        pages = [[repo("me", "site"), repo("me", "workbench"), repo("me", "secrets")],
                 [repo("fabrolabs-innovations", "app"), repo("i2sage-technologies", "site"),
                  repo("other-org", "website")]]
        with patch.object(setup, "output", side_effect=["me", json.dumps(pages)]):
            self.assertEqual(setup.inventory(), ("me", [
                ("fabrolabs-innovations", "app", "Fabrolabs"),
                ("i2sage-technologies", "site", "I2Sage"),
                ("me", "site", "Personal"),
                ("other-org", "website", "other-org"),
            ]))

    def test_owner_collision(self):
        with patch.object(setup, "output", side_effect=["me", json.dumps([[repo("me", "a"), repo("Personal", "b")]])]):
            with self.assertRaises(ValueError):
                setup.inventory()

    def test_conflicting_checkout_is_not_changed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            dest = root / "Personal" / "site"
            dest.mkdir(parents=True)
            (dest / "keep").write_text("unchanged")
            state = root / "state.json"
            state.write_text(json.dumps({"root": str(root), "login": "me"}))
            with patch.object(setup, "STATE", state), patch.object(setup, "inventory", return_value=("me", [("me", "site", "Personal")])), patch.object(setup, "run") as run:
                with self.assertRaises(ValueError):
                    setup.clones(check=True)
                run.assert_not_called()
            self.assertEqual((dest / "keep").read_text(), "unchanged")

    def test_clone_only_missing_and_remember_root(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            state = root / "local" / "state.json"
            repos = [("me", "existing", "Personal"), ("me", "new", "Personal")]
            with patch.object(setup, "STATE", state), patch.object(setup, "inventory", return_value=("me", repos)), patch.object(setup.sys.stdin, "isatty", return_value=True), patch("builtins.input", return_value=tmp), patch.object(setup, "confirm", return_value=True), patch.object(setup, "checkout_ready", side_effect=[True, False, True]), patch.object(setup, "run") as run:
                original_umask = setup.os.umask(0o077)
                try:
                    setup.clones()
                finally:
                    setup.os.umask(original_umask)
            run.assert_called_once_with("git", "clone", "--", "https://github.com/me/new.git", str(root / "Personal/new"))
            self.assertEqual(json.loads(state.read_text()), {"root": str(root), "login": "me"})

    def test_guided_clone_uses_the_folder_already_given(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            state = root / "state.json"
            with patch.object(setup, "STATE", state), patch.object(setup, "GUIDED", True), patch.object(setup, "CLONE_ROOT", tmp), patch.object(setup, "inventory", return_value=("me", [("me", "new", "Personal")])), patch.object(setup.sys.stdin, "isatty", return_value=False), patch("builtins.input", side_effect=AssertionError("asked")), patch.object(setup, "checkout_ready", side_effect=[False, True]), patch.object(setup, "run") as run:
                old_umask = setup.os.umask(0o077)
                try:
                    setup.clones()
                finally:
                    setup.os.umask(old_umask)
            run.assert_called_once()
            self.assertEqual(json.loads(state.read_text())["root"], str(root))

    def test_clone_error_is_reconciled_only_when_checkout_verified(self):
        for recovered in (True, False):
            with self.subTest(recovered=recovered), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp).resolve()
                state = root / "state.json"
                with patch.object(setup, "STATE", state), patch.object(setup, "inventory", return_value=("me", [("me", "new", "Personal")])), patch.object(setup.sys.stdin, "isatty", return_value=True), patch("builtins.input", return_value=tmp), patch.object(setup, "confirm", return_value=True), patch.object(setup, "checkout_ready", side_effect=[False, recovered, recovered]) as ready, patch.object(setup, "run", side_effect=subprocess.CalledProcessError(128, ["git", "clone"])):
                    old_umask = setup.os.umask(0o077)
                    try:
                        if recovered:
                            setup.clones()
                        else:
                            with self.assertRaises(ValueError):
                                setup.clones()
                    finally:
                        setup.os.umask(old_umask)
                ready.assert_any_call(root / "Personal/new", "me", "new", require_clean=True)
                saved = json.loads(state.read_text())
                self.assertEqual(saved.get("incomplete", []), [] if recovered else ["Personal/new"])
                if not recovered:
                    with patch.object(setup, "STATE", state), patch.object(setup, "inventory", return_value=("me", [("me", "new", "Personal")])), patch.object(setup, "checkout_ready", return_value=False) as verify:
                        with self.assertRaises(ValueError):
                            setup.clones(check=True)
                        verify.assert_called_once_with(root / "Personal/new", "me", "new", require_clean=True)

    def test_paths(self):
        for invalid in (".", "..", "../test", "a/b"):
            with self.assertRaises(ValueError):
                setup.segment(invalid)


if __name__ == "__main__":
    unittest.main()
