from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check_coverage_floor
import release_lib
from release_paths import ArtifactPathError, checked_artifact_path


class ReleaseArtifactPathTests(unittest.TestCase):
    def test_resolves_existing_inputs_and_new_outputs_in_the_approved_root(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            report = root / 'report.json'
            report.write_text('{}')
            self.assertEqual(checked_artifact_path(root / 'nested' / '..' / 'report.json', [root]), report)
            self.assertEqual(checked_artifact_path(root / 'new-output.json', [root]), root / 'new-output.json')

    def test_rejects_sibling_prefix_and_symlink_outside_the_approved_root(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary).resolve()
            root = parent / 'workspace'
            root.mkdir()
            sibling = parent / 'workspace-other'
            sibling.mkdir()
            report = sibling / 'report.json'
            report.write_text('{}')
            link = root / 'linked-report.json'
            link.symlink_to(report)
            for invalid in (report, root / '..' / 'workspace-other' / 'report.json', link):
                with self.subTest(path=invalid.name):
                    with self.assertRaises(ArtifactPathError):
                        checked_artifact_path(invalid, [root])

    def test_shared_temporary_directory_requires_a_private_owned_child(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            shared = Path(temporary).resolve() / 'shared'
            shared.mkdir(mode=0o777)
            shared.chmod(0o777)
            private = shared / 'private'
            private.mkdir(mode=0o700)
            public = shared / 'public'
            public.mkdir(mode=0o755)
            with patch('release_paths.tempfile.gettempdir', return_value=str(shared)):
                self.assertEqual(checked_artifact_path(private / 'report.json'), private / 'report.json')
                for invalid in (shared / 'report.json', public / 'report.json'):
                    with self.assertRaises(ArtifactPathError):
                        checked_artifact_path(invalid)
                with self.assertRaises(ArtifactPathError):
                    checked_artifact_path(shared / 'report.json', [shared])

    def test_release_reader_and_coverage_summary_require_scoped_paths(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            parent = Path(temporary).resolve()
            root = parent / 'workspace'
            root.mkdir()
            good_report = root / 'report.json'
            good_report.write_text(json.dumps({'targets': []}))
            foreign = parent / 'unrelated.json'
            foreign.write_text('unchanged')
            summary = root / 'summary.md'
            with patch('release_paths.artifact_roots', return_value=(root,)):
                self.assertEqual(check_coverage_floor.load_report_file(good_report), {'targets': []})
                self.assertEqual(len(release_lib.sha256_file(good_report)), 32)
                with self.assertRaises(ArtifactPathError):
                    release_lib.sha256_file(foreign)
                with self.assertRaises(check_coverage_floor.CoverageError):
                    check_coverage_floor.load_report_file(foreign)
                with self.assertRaises(check_coverage_floor.CoverageError):
                    check_coverage_floor.append_summary(foreign, 'unauthorized summary')
                check_coverage_floor.append_summary(summary, 'reviewed coverage')
            self.assertEqual(foreign.read_text(), 'unchanged')
            self.assertEqual(summary.read_text(), 'reviewed coverage\n')


if __name__ == '__main__':
    unittest.main()
