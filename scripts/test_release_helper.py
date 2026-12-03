#!/usr/bin/env python3
"""Tests for the Release WattHelper Debug-path check."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_release_helper


class ReleaseHelperTests(unittest.TestCase):
    def test_release_bytes_pass_and_each_debug_name_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / 'WattHelper'
            binary.write_bytes(b'\x00helper binary without the debug path\x00')
            self.assertEqual(check_release_helper.main([str(binary)]), 0)
            self.assertEqual(check_release_helper.forbidden_names(binary.read_bytes()), [])
            for name in (
                b'WATT_HELPER_TEST_RECORD',
                b'WATT_HELPER_TEST_REQUEST',
                b'WATT_HELPER_TEST_REPLY',
            ):
                binary.write_bytes(b'prefix ' + name + b' suffix')
                self.assertEqual(check_release_helper.main([str(binary)]), 1)
                self.assertEqual(check_release_helper.forbidden_names(binary.read_bytes()), [name.decode('ascii')])

    def test_missing_binary_is_a_usage_failure(self) -> None:
        missing = Path(tempfile.gettempdir()) / 'watt-helper-missing-binary'
        self.assertEqual(check_release_helper.main([str(missing)]), 2)
        self.assertEqual(check_release_helper.main([]), 2)


if __name__ == '__main__':
    unittest.main()
