"""The extension has one Widget entry point and no alternate bundle."""
from pathlib import Path
import unittest


class GalleryTests(unittest.TestCase):
    def test_only_overview_is_registered(self):
        swift = (Path(__file__).resolve().parents[1] / "UsageWidget.swift").read_text()
        self.assertNotIn("WidgetBundle", swift, "A bundle can register extra gallery entries")
        self.assertRegex(swift, r'@main\s+#endif\s+struct OverviewWidget: Widget\s*\{')
        self.assertIn('StaticConfiguration(kind: "ProviderOverview"', swift)
        self.assertIn('.supportedFamilies(RingMode.overview.families)', swift)
