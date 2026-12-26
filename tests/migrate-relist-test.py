import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "migrate-relist.py"
OLD_ID = "omaplug"
NEW_ID = "io.github.fross100.omaplug"


class MigrateRelistTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="omaplug-migrate-")
        self.home = Path(self.tmp.name)
        self.config_dir = self.home / ".config"
        self.plugins = self.config_dir / "omarchy/plugins"
        self.old = self.plugins / OLD_ID
        self.new = self.plugins / NEW_ID
        self.old.mkdir(parents=True)
        self.write_manifest(self.old, NEW_ID)
        self.shell_config = self.config_dir / "omarchy/shell.json"
        self.menu = self.config_dir / "omarchy/extensions/omarchy-menu.jsonc"
        self.menu.parent.mkdir(parents=True)
        self.write_json(self.shell_config, {
            "version": 1,
            "bar": {
                "id": OLD_ID,
                "layout": {
                    "left": [{"id": OLD_ID, "setting": 1}, OLD_ID, {"id": "other"}],
                    "center": [{"id": "nook", "items": [OLD_ID, {"id": OLD_ID, "x": 1}]}],
                },
                "pluginFolder": {"widgets": [{"id": OLD_ID, "setting": 2}]},
            },
            "plugins": [{"id": OLD_ID}, {"id": "other"}],
            "disabledPlugins": [OLD_ID, "other"],
        })
        self.menu.write_text(
            '{\n  // keep me\n  "apps.omaplug": {"action": "omarchy-shell shell toggle omaplug"},\n}\n')

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def write_json(self, path: Path, value) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(value, indent=2) + "\n")

    def write_manifest(self, directory: Path, plugin_id: str) -> None:
        self.write_json(directory / "manifest.json", {
            "schemaVersion": 1,
            "id": plugin_id,
            "name": "Plugin Manager",
            "version": "1.7.9",
            "author": "Fross",
            "description": "test",
            "kinds": ["bar-widget"],
            "entryPoints": {"barWidget": "BarWidget.qml"},
        })

    def run_migration(self, *args):
        env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.config_dir))
        env["PATH"] = "/usr/bin:/bin"
        return subprocess.run([sys.executable, str(SCRIPT), *args], env=env,
                              capture_output=True, text=True)

    def test_migrates_folder_config_and_menu(self) -> None:
        result = self.run_migration()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.old.exists())
        self.assertTrue((self.new / "manifest.json").is_file())

        config = json.loads(self.shell_config.read_text())
        self.assertEqual(config["bar"]["id"], NEW_ID)
        left = config["bar"]["layout"]["left"]
        self.assertEqual(left[0], {"id": NEW_ID, "setting": 1})
        self.assertEqual(left[1], NEW_ID)
        self.assertEqual(left[2], {"id": "other"})
        center = config["bar"]["layout"]["center"][0]
        self.assertEqual(center["items"][0], NEW_ID)
        self.assertEqual(center["items"][1], {"id": NEW_ID, "x": 1})
        self.assertEqual(config["bar"]["pluginFolder"]["widgets"],
                         [{"id": NEW_ID, "setting": 2}])
        self.assertEqual(config["plugins"], [{"id": NEW_ID}, {"id": "other"}])
        self.assertEqual(config["disabledPlugins"], [NEW_ID, "other"])

        menu = self.menu.read_text()
        self.assertIn("// keep me", menu)
        self.assertIn("omarchy-shell shell toggle " + NEW_ID, menu)
        self.assertNotIn("toggle " + OLD_ID, menu)

        again = self.run_migration()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(json.loads(self.shell_config.read_text()), config)

    def test_migrates_config_with_only_object_entries(self) -> None:
        self.write_json(self.shell_config, {
            "bar": {
                "layout": {"center": [{"id": OLD_ID, "setting": 3}]},
                "pluginFolder": {"widgets": [{"id": OLD_ID}]},
            },
            "plugins": [{"id": OLD_ID}],
            "disabledPlugins": [],
        })
        result = self.run_migration()
        self.assertEqual(result.returncode, 0, result.stderr)
        config = json.loads(self.shell_config.read_text())
        self.assertEqual(config["bar"]["layout"]["center"], [{"id": NEW_ID, "setting": 3}])
        self.assertEqual(config["bar"]["pluginFolder"]["widgets"], [{"id": NEW_ID}])
        self.assertEqual(config["plugins"], [{"id": NEW_ID}])

    def test_refuses_old_manifest(self) -> None:
        self.write_manifest(self.old, OLD_ID)
        before = self.shell_config.read_text()
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.old.is_dir())
        self.assertEqual(self.shell_config.read_text(), before)

    def test_refuses_both_folders(self) -> None:
        self.new.mkdir()
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.old.is_dir())
        self.assertTrue(self.new.is_dir())

    def test_refuses_symlinked_folder(self) -> None:
        target = self.home / "checkout"
        target.mkdir()
        self.write_manifest(target, NEW_ID)
        for child in self.old.iterdir():
            child.unlink()
        self.old.rmdir()
        self.old.symlink_to(target)
        result = self.run_migration()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.old.is_symlink())

    def test_updates_config_when_folder_is_already_renamed(self) -> None:
        self.old.rename(self.new)
        result = self.run_migration()
        self.assertEqual(result.returncode, 0, result.stderr)
        config = json.loads(self.shell_config.read_text())
        self.assertEqual(config["bar"]["layout"]["left"][1], NEW_ID)
        self.assertTrue(self.new.is_dir())

    def test_generic_from_to_migration(self) -> None:
        old = "legacy.plugin"
        new = "io.example.modern-plugin"
        self.old.rename(self.plugins / old)
        self.write_manifest(self.plugins / old, new)
        self.write_json(self.shell_config, {
            "bar": {"layout": {"left": [old, {"id": old, "x": 1}]}},
            "plugins": [{"id": old}],
            "disabledPlugins": [old],
        })
        self.menu.write_text('"action": "omarchy-shell shell toggle ' + old + '"\n')
        result = self.run_migration("--from", old, "--to", new)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.plugins / old).exists())
        self.assertTrue((self.plugins / new / "manifest.json").is_file())
        config = json.loads(self.shell_config.read_text())
        self.assertEqual(config["bar"]["layout"]["left"], [new, {"id": new, "x": 1}])
        self.assertEqual(config["plugins"], [{"id": new}])
        self.assertEqual(config["disabledPlugins"], [new])
        self.assertIn("toggle " + new, self.menu.read_text())
        self.assertNotIn("toggle " + old, self.menu.read_text())

    def test_rejects_unsafe_or_same_ids(self) -> None:
        for args in (("--from", "../escape", "--to", NEW_ID),
                     ("--from", OLD_ID, "--to", OLD_ID),
                     ("--from", OLD_ID, "--to", "omarchy.evil"),
                     ("--from", OLD_ID)):
            with self.subTest(args=args):
                result = self.run_migration(*args)
                self.assertNotEqual(result.returncode, 0)
                self.assertTrue(self.old.is_dir())


if __name__ == "__main__":
    unittest.main()
