import importlib.util
from pathlib import Path
import unittest


SCRIPT_PATH = Path(__file__).resolve().parents[1] / "build_windows_store.py"
SPEC = importlib.util.spec_from_file_location("build_windows_store", SCRIPT_PATH)
assert SPEC and SPEC.loader
build_windows_store = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build_windows_store)


class StoreVersionMappingTests(unittest.TestCase):
    def test_expected_mappings(self) -> None:
        cases = [
            ("version: 0.3.1+14\n", ("0.3.1", 14, "1.3.14.0")),
            ("version: 0.9.0+20\n", ("0.9.0", 20, "1.9.20.0")),
            ("version: 1.0.0+21\n", ("1.0.0", 21, "2.0.21.0")),
        ]
        for pubspec_text, expected in cases:
            with self.subTest(pubspec_text=pubspec_text.strip()):
                self.assertEqual(
                    build_windows_store.parse_pubspec_version_text(pubspec_text),
                    expected,
                )

    def test_rejects_invalid_msix_quads(self) -> None:
        rejected = [
            "0.3.14.0",   # Major < 1
            "1.3.14.1",   # 4th part != 0
            "70000.0.1.0",  # Component > 65535
            "1.2.3",      # Not 4 parts
        ]
        for bad in rejected:
            with self.subTest(ver=bad):
                with self.assertRaises(ValueError):
                    build_windows_store.parse_msix_quad(bad)

    def test_rejects_out_of_range_pubspec_mapping(self) -> None:
        with self.assertRaises(ValueError):
            build_windows_store.pubspec_version_to_msix(0, 3, 1, 70000)


if __name__ == "__main__":
    unittest.main()
