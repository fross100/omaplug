import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shortcut", Path(__file__).resolve().parents[1] / "shortcut.py")
shortcut = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shortcut)


class ShortcutTest(unittest.TestCase):
    def test_legacy_keysym_does_not_block_new_shortcut(self):
        raw = '-- personal\n' + shortcut.block('test', 'SUPER + SHIFT + bracketleft')
        self.assertEqual(shortcut.saved(raw, 'test'), ('SUPER + SHIFT + bracketleft', '-- personal\n'))
        edited = raw.replace('"Omaplug: test"', '"Edited"')
        with self.assertRaises(ValueError):
            shortcut.saved(edited, 'test')

    def test_combinations_and_injection(self):
        self.assertEqual(shortcut.combination("ctrl + super + p"), ("SUPER + CTRL + P", 68, "P"))
        self.assertEqual(shortcut.combination("super + period"), ("SUPER + PERIOD", 64, "PERIOD"))
        self.assertEqual(shortcut.combination("SUPER + SHIFT + 1"), ("SUPER + SHIFT + 1", 65, "1"))
        self.assertEqual(shortcut.combination("alt + semicolon"), ("ALT + SEMICOLON", 8, "SEMICOLON"))
        self.assertEqual(shortcut.combination("super + ."), ("SUPER + PERIOD", 64, "PERIOD"))
        self.assertEqual(shortcut.combination("alt + ;"), ("ALT + SEMICOLON", 8, "SEMICOLON"))
        for text in ('P', 'SUPER + P; reboot', 'SUPER + $(id)', 'CTRL + CTRL + P', 'SUPER + P + Q',
                     'SUPER + F13', 'SUPER + PIPE'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                shortcut.combination(text)

    def test_conflicts_and_owned_shortcut(self):
        binding = {"modmask": 68, "key": "p", "description": "Existing action"}
        self.assertIn("Existing action", shortcut.conflict([binding], "SUPER + CTRL + P", "test"))
        self.assertEqual(shortcut.conflict([binding], "SUPER + ALT + P", "test"), "")
        binding["description"] = "Omaplug: test"
        self.assertEqual(shortcut.conflict([binding], "SUPER + CTRL + P", "test", "SUPER + CTRL + P"), "")
        self.assertTrue(shortcut.conflict([binding, binding], "SUPER + CTRL + P", "test", "SUPER + CTRL + P"))
        self.assertTrue(shortcut.conflict([{"modmask": 68, "keycode": 33}], "SUPER + CTRL + P", "test"))
        self.assertTrue(shortcut.conflict([{"modmask": 68, "catch_all": True}], "SUPER + CTRL + P", "test"))
        # Keycode bindings only block their own physical key, not every key
        # sharing the modifiers (Hyprland reports Omarchy defaults as keycodes).
        workspace_one = [{"modmask": 64, "keycode": 10, "description": "Switch to workspace 1"}]
        self.assertEqual(shortcut.conflict(workspace_one, "SUPER + P", "test"), "")
        self.assertIn("workspace 1", shortcut.conflict(workspace_one, "SUPER + 1", "test"))
        self.assertEqual(shortcut.conflict(workspace_one, "SUPER + SHIFT + P", "test"), "")
        self.assertEqual(shortcut.conflict(
            [{"modmask": 65, "keycode": 10, "description": "Move window to workspace 1"}],
            "SUPER + SHIFT + P", "test"), "")
        self.assertEqual(shortcut.conflict(
            [{"modmask": 64, "key": "CODE:10", "description": "Workspace 1"}],
            "SUPER + P", "test"), "")
        self.assertIn("Workspace 1", shortcut.conflict(
            [{"modmask": 64, "key": "CODE:10", "description": "Workspace 1"}],
            "SUPER + 1", "test"))
        # Keycode comparisons assume a US layout; elsewhere they stay uncertain.
        self.assertIn("Cannot confirm", shortcut.conflict(workspace_one, "SUPER + P", "test", layout="de"))
        self.assertIn("Cannot confirm", shortcut.conflict(workspace_one, "SUPER + P", "test", layout="us,de"))
        self.assertIn("Workspace 1", shortcut.conflict(
            [{"modmask": 64, "key": "CODE:10", "description": "Workspace 1"}],
            "SUPER + 1", "test", layout="de"))

    def test_keyboard_layout_query(self):
        with patch.object(shortcut, "command", lambda args: '{"str": "US"}'):
            self.assertEqual(shortcut.current_layout(), "us")
        with patch.object(shortcut, "command", side_effect=ValueError("no hyprctl")):
            self.assertEqual(shortcut.current_layout(), "")

    def test_capture_submap_lifecycle(self):
        import re
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, HOME=folder):
            path = Path(folder) / ".config/hypr/bindings.lua"
            path.parent.mkdir(parents=True)
            original = '-- personal bindings\no.bind("SUPER + X", "Existing", "example")\n'
            path.write_text(original)
            state = {"submap": "default"}
            calls = []

            def command(args):
                calls.append(list(args))
                if args[-1] == "listPlugins":
                    return json.dumps([{"id": "test", "enabled": True}])
                if args[-1] == "binds":
                    return "[]"
                if args[-2:] == ["hyprctl", "submap"] or args == ["hyprctl", "submap"]:
                    return state["submap"]
                if args == ["hyprctl", "reload"]:
                    state["submap"] = "default"
                    return ""
                if args == ["hyprctl", "configerrors"]:
                    return ""
                if args[:2] == ["hyprctl", "dispatch"] and "submap(" in args[2]:
                    target = re.search(r'submap\("([^"]+)"\)', args[2]).group(1)
                    state["submap"] = "default" if target == "reset" else target
                    return ""
                return ""

            with patch.object(shortcut, "command", command):
                shortcut.capture_start()
                text = path.read_text()
                self.assertEqual(text.count(shortcut.SUBMAP_BLOCK), 1)
                self.assertEqual(state["submap"], "omaplug-capture")
                self.assertIn(["hyprctl", "reload"], calls)

                calls.clear()
                shortcut.capture_start()
                self.assertEqual(state["submap"], "omaplug-capture")
                self.assertNotIn(["hyprctl", "reload"], calls)

                # Saving a shortcut reloads the config and must re-enter the
                # capture submap so the dialog keeps swallowing global binds.
                shortcut.run("save", "test", "SUPER + ALT + P")
                self.assertEqual(state["submap"], "omaplug-capture")
                self.assertIn(["hyprctl", "reload"], calls)
                self.assertEqual(path.read_text().count(shortcut.SUBMAP_BLOCK), 1)

                shortcut.capture_stop()
                self.assertEqual(state["submap"], "default")
                shortcut.capture_stop()

    def test_preserve_save_remove_and_rollback(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, HOME=folder):
            path = Path(folder) / ".config/hypr/bindings.lua"
            path.parent.mkdir(parents=True)
            original = '-- personal bindings\no.bind("SUPER + X", "Existing", "example")\n'
            path.write_text(original)
            failures = []
            binds = []
            def command(args):
                if args[-1] == "listPlugins":
                    return json.dumps([{"id": "test", "enabled": True}])
                if args[-1] == "binds":
                    return json.dumps(binds)
                if args[-1] == "configerrors":
                    return failures.pop(0) if failures else ""
                return "ok"
            with patch.object(shortcut, "command", command):
                self.assertEqual(shortcut.run("status", "test")["shortcut"], "")
                shortcut.run("check", "test", "SUPER + CTRL + P")
                self.assertEqual(path.read_text(), original)
                shortcut.run("save", "test", "SUPER + CTRL + P")
                self.assertTrue(path.read_text().startswith(original))
                self.assertEqual(shortcut.run("status", "test")["shortcut"], "SUPER + CTRL + P")
                self.assertEqual(shortcut.list_shortcuts()["shortcuts"],
                                 {"test": "SUPER + CTRL + P"})
                edited = path.read_text().replace('"Omaplug: test"', '"Edited"')
                path.write_text(edited)
                self.assertEqual(shortcut.list_shortcuts()["shortcuts"], {})
                path.write_text(original + shortcut.block("test", "SUPER + CTRL + P"))
                shortcut.run("remove", "test")
                self.assertEqual(path.read_text(), original)
                failures.extend(["", "simulated reload error", ""])
                with self.assertRaisesRegex(ValueError, "previous bindings restored"):
                    shortcut.run("save", "test", "SUPER + CTRL + P")
                self.assertEqual(path.read_text(), original)
                binds.append({"modmask": 68, "key": "p", "description": "Other"})
                result = shortcut.run("save", "test", "SUPER + CTRL + P")
                self.assertEqual(result['pendingShortcut'], 'SUPER + CTRL + P')
                self.assertEqual(path.read_text(), original)
                shortcut.run('replace', 'test', 'SUPER + CTRL + P')
                self.assertIn('hl.unbind("SUPER + CTRL + P")', path.read_text())
                shortcut.run('remove', 'test')
                self.assertEqual(path.read_text(), original)
                path.unlink()
                target = Path(folder) / "target"
                target.write_text(original)
                path.symlink_to(target)
                with self.assertRaises(OSError):
                    shortcut.run("status", "test")


if __name__ == "__main__":
    unittest.main()
