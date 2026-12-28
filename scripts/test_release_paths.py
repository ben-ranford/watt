from __future__ import annotations

import json
import os
import plistlib
import subprocess
import sys
import zipfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import check_coverage_floor
import release_lib
import print_release_update_settings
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


    def test_render_cask_does_not_create_rejected_output_parent(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            allowed = root / 'approved'
            allowed.mkdir(mode=0o700)
            archive = allowed / 'Watt-1.2.3.zip'
            with zipfile.ZipFile(archive, 'w') as bundle:
                bundle.writestr('Watt.app/Contents/Info.plist', plistlib.dumps({
                    'CFBundleIdentifier': 'com.example.watt',
                    'CFBundleShortVersionString': '1.2.3',
                    'LSMinimumSystemVersion': '14.0',
                }))
            output = root / 'unapproved' / 'nested' / 'watt.rb'
            repository = Path(__file__).resolve().parents[1]
            environment = dict(os.environ, TMPDIR=str(allowed), TEMP=str(allowed),
                               TMP=str(allowed), RUNNER_TEMP=str(allowed))
            result = subprocess.run([
                sys.executable, str(repository / 'scripts/render_homebrew_cask.py'),
                '--zip', str(archive), '--output', str(output), '--expect-version', '1.2.3',
            ], cwd=allowed, env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn('outside the approved working directories', result.stderr)
            self.assertFalse((root / 'unapproved').exists())

    def test_check_plist_accepts_only_explicit_private_performance_staging_directory(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            checkout = root / 'checkout'
            checkout.mkdir(mode=0o700)
            staging = root / 'Applications' / 'Watt-performance.fixture'
            staging.mkdir(mode=0o700, parents=True)
            plist = staging / 'candidate' / 'Watt.app' / 'Contents' / 'Info.plist'
            plist.parent.mkdir(parents=True)
            settings = dict(print_release_update_settings.settings())
            plist.write_bytes(plistlib.dumps({
                'WATTUpdateManifestURL': settings['WATT_UPDATE_MANIFEST_URL'],
                'WATTUpdateArtifactURL': settings['WATT_UPDATE_ARTIFACT_URL'],
                'WATTUpdatePublicKey': settings['WATT_UPDATE_PUBLIC_KEY'],
            }))
            repository = Path(__file__).resolve().parents[1]
            environment = dict(os.environ, TMPDIR=str(checkout), TEMP=str(checkout),
                               TMP=str(checkout), RUNNER_TEMP=str(checkout))
            command = [sys.executable, str(repository / 'scripts/print_release_update_settings.py'),
                       '--check-plist', str(plist)]
            rejected = subprocess.run(command, cwd=checkout, env=environment, capture_output=True, text=True)
            self.assertEqual(rejected.returncode, 1, rejected.stderr)
            self.assertIn('outside the approved working directories', rejected.stderr)
            accepted = subprocess.run(command, cwd=staging, env=environment, capture_output=True, text=True)
            self.assertEqual(accepted.returncode, 0, accepted.stderr)


if __name__ == '__main__':
    unittest.main()
