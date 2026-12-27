#!/usr/bin/env python3
"""Tests for the shared token file src/shared/style/tokens.json.

    python3 scripts/style/test_tokens.py
"""
import json
from pathlib import Path
import re
import unittest

TOKENS = Path(__file__).resolve().parents[2] / "src/shared/style/tokens.json"
HEX = re.compile(r"^#[0-9A-F]{6}$")


def platform_objects(node, path=()):
    """Yield the dotted path of every object that has an ios or android key."""
    if isinstance(node, dict):
        if "ios" in node or "android" in node:
            yield ".".join(path)
        for key, value in node.items():
            yield from platform_objects(value, path + (key,))


class Tokens(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.t = json.loads(TOKENS.read_text(encoding="utf-8"))

    def test_top_level_keys(self):
        self.assertEqual(
            set(self.t),
            {"color", "androidRole", "type", "space", "radius", "border",
             "opacity", "icon", "control", "elevation", "motion"},
        )

    def test_every_color_has_light_and_dark_hex(self):
        for name, value in self.t["color"].items():
            self.assertEqual(set(value), {"light", "dark"}, name)
            for mode in ("light", "dark"):
                v = value[mode]
                hex_value = v["hex"] if isinstance(v, dict) else v
                self.assertRegex(hex_value, HEX, f"{name}.{mode}")
                if isinstance(v, dict):
                    self.assertTrue(0 < v["alpha"] <= 1, f"{name}.{mode}")

    def test_android_roles_name_real_colors(self):
        for name in self.t["androidRole"]:
            self.assertIn(name, self.t["color"])

    def test_type_roles(self):
        sizes = {k: v["size"] for k, v in self.t["type"].items()}
        self.assertEqual(
            sizes,
            {"display": 28, "title": 22, "headline": 17, "body": 15,
             "footnote": 13, "caption": 12, "micro": 11},
        )
        self.assertEqual(list(sizes.values()), [28, 22, 17, 15, 13, 12, 11])
        for name, role in self.t["type"].items():
            self.assertIn(role["weight"], ("regular", "medium"), name)
            self.assertIn("ios", role)
            self.assertIn("android", role)
        self.assertEqual(self.t["type"]["footnote"]["android"], "bodySmall")
        # Only headline has a plain (regular) form.
        self.assertEqual({k for k, v in self.t["type"].items() if "plain" in v}, {"headline"})
        self.assertEqual(self.t["type"]["headline"]["plain"], "regular")

    def test_space_scale(self):
        self.assertEqual(
            list(self.t["space"].values()),
            [0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32],
        )

    def test_opacity(self):
        self.assertEqual(
            self.t["opacity"],
            {"disabled": 0.4, "pressed": 0.85, "toneFill": 0.15, "bannerTint": 0.08},
        )
        for name, value in self.t["opacity"].items():
            self.assertTrue(0 < value < 1, name)

    def test_motion_settle(self):
        settle = self.t["motion"]["settle"]
        self.assertEqual(set(settle), {"response", "damping"})
        self.assertTrue(0 < settle["response"] and 0 < settle["damping"] <= 1)

    def test_motion_micro(self):
        motion = self.t["motion"]
        self.assertEqual(motion["press"], {"scale": 0.975})
        self.assertEqual(motion["swap"], {"scale": 0.6})
        self.assertEqual(motion["rise"], 8)
        self.assertEqual(motion["stagger"], {"step": 45, "max": 6})
        self.assertEqual(motion["drag"], {"resistance": 0.3})
        self.assertEqual(motion["loop"], {"cycle": 900, "pulse": 800, "pass": 2800})

    def test_platform_values_only_where_listed(self):
        found = {p for p in platform_objects({k: v for k, v in self.t.items() if k != "type"})}
        self.assertEqual(
            found, {"radius.settingsGroup", "icon.rail", "control.settingsRow.height"}
        )

    def test_known_values(self):
        self.assertEqual(self.t["color"]["ember"]["light"], "#AA421D")


if __name__ == "__main__":
    unittest.main()
