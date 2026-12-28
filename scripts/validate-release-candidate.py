#!/usr/bin/env python3
"""Validate generated release branch data against an immutable trusted main checkout."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import release_lib

VERSION_FILES = {'.release-please-manifest.json', 'Config/Version.xcconfig', 'version.txt', 'CHANGELOG.md'}
BUILD_FILES = {'Resources/ReleaseIdentity.json', 'Resources/Helper/Info.plist', 'HelperShared/HelperXPC.swift', 'Watt.xcodeproj/project.pbxproj'}
ALLOWED = VERSION_FILES | BUILD_FILES


def git(root: Path, *args: str) -> bytes:
    return subprocess.check_output(['git', '-C', str(root), *args], stderr=subprocess.PIPE)


def validate(trusted: Path, candidate: Path, expected_main: str, after: bool = False) -> None:
    if git(trusted, 'rev-parse', 'HEAD').decode().strip() != expected_main:
        raise ValueError('trusted checkout does not match the workflow main SHA')
    git(candidate, 'merge-base', '--is-ancestor', expected_main, 'HEAD')
    if git(candidate, 'ls-files', '--others', '--exclude-standard'):
        raise ValueError('candidate contains untracked data')
    if not after and git(candidate, 'status', '--porcelain', '--untracked-files=all'):
        raise ValueError('candidate checkout is not clean')
    # After sync, compare working tree against main; before sync, compare committed trees.
    args = ['diff', '--name-status', '-z', '--no-renames', expected_main]
    if not after:
        args.append('HEAD')
    fields = git(candidate, *args).decode().split('\0')[:-1]
    if len(fields) % 2:
        raise ValueError('unexpected candidate diff format')
    changes = dict(zip(fields[1::2], fields[0::2], strict=True))
    if set(changes) - ALLOWED or any(status != 'M' for status in changes.values()):
        raise ValueError('candidate changes files outside the generated release delta or changes file type')
    for path in ALLOWED:
        source, target = trusted / path, candidate / path
        if not source.is_file() or not target.is_file() or source.is_symlink() or target.is_symlink():
            raise ValueError('generated release data must be regular files')
        main_mode = git(trusted, 'ls-tree', expected_main, '--', path).split()[0]
        candidate_mode = git(candidate, 'ls-tree', 'HEAD', '--', path).split()[0]
        if main_mode != candidate_mode or main_mode != b'100644':
            raise ValueError('generated release data must retain its git mode')
    old, new = release_lib.marketing_version(trusted), release_lib.marketing_version(candidate)
    if release_lib.parse_version(new) <= release_lib.parse_version(old):
        raise ValueError('generated release must increase the marketing version')
    old_manifest = json.loads((trusted / '.release-please-manifest.json').read_text())
    new_manifest = json.loads((candidate / '.release-please-manifest.json').read_text())
    if old_manifest | {'.': new} != new_manifest:
        raise ValueError('release manifest changes fields other than the Watt version')
    marker = f'MARKETING_VERSION = {old} // x-release-please-version'
    config = (trusted / 'Config/Version.xcconfig').read_text()
    if config.count(marker) != 1 or config.replace(marker, f'MARKETING_VERSION = {new} // x-release-please-version', 1) != (candidate / 'Config/Version.xcconfig').read_text():
        raise ValueError('candidate xcconfig changes more than the version marker')
    if (candidate / 'version.txt').read_text().strip() != new:
        raise ValueError('candidate version file disagrees')
    prefix = '# Changelog\n\n'
    original = (trusted / 'CHANGELOG.md').read_text()
    updated = (candidate / 'CHANGELOG.md').read_text()
    if not original.startswith(prefix) or not updated.startswith(prefix) or not updated.endswith(original[len(prefix):]):
        raise ValueError('candidate must prepend changelog without altering prior entries')
    added = updated[len(prefix):len(updated)-len(original[len(prefix):])]
    if not re.match(r'## \[' + re.escape(new) + r'\]', added):
        raise ValueError('candidate changelog does not begin with its new version')
    with tempfile.TemporaryDirectory() as tmp:
        expected = Path(tmp)
        for path in BUILD_FILES:
            dest = expected / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(trusted / path, dest)
        build = release_lib.build_number(new)
        release_lib.write_identity_build(expected, build)
        for path in BUILD_FILES:
            actual = (candidate / path).read_bytes()
            generated = (expected / path).read_bytes()
            original = (trusted / path).read_bytes()
            if actual != generated and (after or actual != original):
                raise ValueError('candidate changes more than deterministic compiled build numbers')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--candidate', type=Path, required=True)
    parser.add_argument('--main-sha', required=True)
    parser.add_argument('--after-sync', action='store_true')
    args = parser.parse_args()
    try:
        validate(Path(__file__).resolve().parents[1], args.candidate.resolve(), args.main_sha, args.after_sync)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f'BLOCKED: candidate is not approved release data ({type(error).__name__})') from None
    print('PASS: generated release data only')


if __name__ == '__main__':
    main()
