"""Source contracts for 11A. These do not render SwiftUI or establish device acceptance."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "ios" / "SpikeApp"
ROOM = APP / "Features" / "Room"

def read(path):
    return path.read_text(encoding="utf-8")

def require_practice_boundaries(view):
    # Keep immediate input admission independent of the delayed cosmetic state.
    if view.count(".studioControlWriteGate(busy: model.busy, locked: { model.busy })") != 2:
        raise ValueError("missing practice or modal boundary")
    if re.search(r"\.disabled\(\s*(?:model\.busy|!model\.ready)\s*\)", view):
        raise ValueError("short persistence write changes a whole subtree's enabled environment")

def require_dispatch_gate(gate):
    if "if !locked() { action() }" not in gate or "Button(action: { admission.perform(action) })" not in gate:
        raise ValueError("live action admission missing")
    if "perform { source.transaction(transaction).wrappedValue = value }" not in gate:
        raise ValueError("keyboard/accessibility binding admission missing")
    for rule in (".allowsHitTesting(!busy)", ".disabled(busy && showLongWrite)",
                 "guard !Task.isCancelled, busy, admission.locked() else", "Toggle(title, isOn: admission.binding(value))"):
        if rule not in gate:
            raise ValueError(rule)

class ControlIsolationTests(unittest.TestCase):
    def test_brief_write_does_not_disable_all_practice_and_reference_controls(self):
        view = read(ROOM / "P42ListeningView.swift")
        require_practice_boundaries(view)
        with self.assertRaises(ValueError):
            require_practice_boundaries(view.replace(".disabled(!model.practiceContentAvailable)", ".disabled(!model.ready)"))
        with self.assertRaises(ValueError):
            require_practice_boundaries(view.replace(".studioControlWriteGate(busy: model.busy, locked: { model.busy })",
                                                     ".disabled(model.busy)", 1))
        self.assertIn("var ready: Bool { !busy && practiceContentAvailable }", read(ROOM / "P42ListeningModel.swift"))

    def test_both_click_and_switch_activation_recheck_the_live_lock(self):
        gate = read(APP / "DesignSystem" / "StudioControlWriteGate.swift")
        require_dispatch_gate(gate)
        for mutation in (gate.replace("Button(action: { admission.perform(action) })", "Button(action: action)"),
                         gate.replace("perform { source.transaction(transaction).wrappedValue = value }", "source.wrappedValue = value"),
                         gate.replace(".allowsHitTesting(!busy)", ".allowsHitTesting(true)")):
            with self.assertRaises(ValueError):
                require_dispatch_gate(mutation)

    def test_independent_materials_and_native_buttons_remain_separate(self):
        row = read(ROOM / "P42EnglishPlaybackRow.swift")
        self.assertRegex(row, r"StudioGatedButton\(action: play\).*?\{")
        self.assertIn("StudioGatedButton { showsTranslation.toggle() }", row)
        self.assertEqual(row.count("StudioGatedButton"), 2)
        self.assertEqual(row.count(".buttonStyle(.plain)"), 2)
        for name, switch in (("P42GuidedChoice.swift", "$slow"), ("P42RecapResults.swift", "$slow"),
                             ("P42FormalPanels.swift", "$loop")):
            self.assertRegex(read(ROOM / name), r"StudioGatedToggle\([^\n]*" + re.escape(switch))

    def test_scene_touch_ax_and_settings_keep_their_native_routes(self):
        scene = read(ROOM / "P42FormalScene.swift")
        for needle in ("guard !admission.locked() else", ".accessibilityAction { admission.perform { choose(obj.id) } }",
                       "StudioGatedButton { choose(obj.id) }", "if node != nil { admission.perform(blank) }"):
            self.assertIn(needle, scene)
        settings = APP / "Features" / "Settings"
        self.assertIn("locked: { model.state == .checking }", read(settings / "SettingsFeature.swift"))
        self.assertIn("locked: { busy }", read(settings / "StudioValidationView.swift"))
        self.assertIn('ToolbarItem(placement:.topBarTrailing) { homeButton }', read(ROOM / "P42ListeningView.swift"))
