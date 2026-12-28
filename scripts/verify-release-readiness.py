#!/usr/bin/env python3
"""Nonpublishing verification of one explicitly selected Watt bundle."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import release_lib
import release_readiness

CODESIGN = '/usr/bin/codesign'
WIDGET_SIGNING_TEAM_LINE = 'TeamIdentifier=GUT4TJFVQ2\n'


class Verification:
    def __init__(self) -> None:
        self.failures: list[str] = []

    def require(self, value, reason: str) -> None:
        if not value:
            self.failures.append(reason)

    @staticmethod
    def run(arguments, *, environment=None):
        result = subprocess.run(arguments, capture_output=True, text=True, env=environment)
        if result.returncode:
            raise ValueError('command refused: ' + Path(arguments[0]).name)
        return result.stdout + result.stderr


def _check_bundle_layout(application: Path, verification: Verification) -> None:
    verification.require(application.suffix == '.app' and application.is_dir(), 'select an existing .app bundle')
    verification.require(application.resolve() == application, 'bundle path contains a symlink; use its physical path')
    count = total = 0
    for directory, directories, files in os.walk(application, followlinks=False):
        for name in directories + files:
            item = Path(directory) / name
            metadata = item.lstat()
            verification.require(stat.S_ISREG(metadata.st_mode) or stat.S_ISDIR(metadata.st_mode), 'unsupported link or special entry in bundle')
            verification.require(metadata.st_mode & 0o022 == 0, 'group/other writable bundle entry')
            count += 1
            if stat.S_ISREG(metadata.st_mode):
                total += metadata.st_size
    verification.require(count <= 10000 and total <= 256 * 1024 * 1024, 'bundle exceeds archive profile bounds')


def _read_bundle_metadata(application: Path, mode: str, verification: Verification) -> tuple[dict, str, str, str, str]:
    with (application / 'Contents/Info.plist').open('rb') as handle:
        info = plistlib.load(handle)
    identity = info.get('CFBundleIdentifier', '')
    build = info.get('CFBundleVersion', '')
    verification.require(isinstance(identity, str) and re.fullmatch(r'[A-Za-z0-9.-]+', identity), 'invalid app bundle identifier')
    verification.require(isinstance(build, str) and re.fullmatch(r'[1-9](?a:\d)*', build) and int(build) <= 2**64 - 1, 'positive numeric CFBundleVersion required')
    verification.require(info.get('LSMinimumSystemVersion') == '13.0', 'expected macOS 13 minimum')
    trust_mode = info.get('WATTHelperTrustMode', 'protected-installation')
    verification.require(trust_mode in ('protected-installation', 'certificate'), 'unknown helper trust mode')
    signing_team = info.get('WATTSigningTeam', '')
    # Distribution does not require a team. Certificate mode is a local
    # Apple Development configuration, and preflight rejects it outright.
    if trust_mode == 'certificate' and mode != 'distribution-preflight':
        verification.require(isinstance(signing_team, str) and re.fullmatch(r'[A-Z0-9]{10}', signing_team), 'certificate mode requires a ten-character Apple team')
    return info, identity, build, trust_mode, signing_team


def _verify_tools(application: Path, identity: str, mode: str, trust_mode: str, signing_team: str, verification: Verification) -> None:
    tools = [('Watt', identity), ('WattHelper', identity + '.helper'),
             ('WattMaintenance', identity + '.maintenance'), ('WattHelperInstaller', identity + '.installer')]
    for name, expected in tools:
        _verify_tool(application, name, expected, mode, trust_mode, signing_team, verification)


def _verify_tool(application: Path, name: str, expected: str, mode: str, trust_mode: str, signing_team: str, verification: Verification) -> None:
    binary = application / 'Contents/MacOS' / name
    verification.require(binary.is_file() and os.access(binary, os.X_OK), 'missing executable: ' + name)
    if not binary.is_file():
        return
    verification.run([CODESIGN, '--verify', '--strict', '--all-architectures', str(binary)])
    detail = verification.run([CODESIGN, '-dvv', str(binary)])
    verification.require('Identifier=' + expected + '\n' in detail, 'code identifier mismatch: ' + name)
    entitlement_result = subprocess.run(
        [CODESIGN, '-d', '--entitlements', ':-', str(binary)],
        capture_output=True, text=True)
    entitlements = entitlement_result.stdout + entitlement_result.stderr
    group = 'GUT4TJFVQ2.io.github.ben-ranford.watt.widget'
    signed_for_widget = WIDGET_SIGNING_TEAM_LINE in detail and trust_mode != 'certificate'
    decoded = plistlib.loads(entitlement_result.stdout.encode()) if entitlement_result.stdout.strip() else {}
    if name == 'Watt' and mode == 'distribution-preflight':
        verification.require(signed_for_widget, 'host distribution signing team mismatch')
    expected_groups = [group] if name == 'Watt' and (signed_for_widget or mode == 'distribution-preflight') else None
    verification.require(decoded.get('com.apple.security.application-groups') == expected_groups,
            'widget group entitlement mismatch: ' + name)
    verification.require(entitlement_result.returncode == 0, 'unable to read entitlements: ' + name)
    verification.failures.extend(release_readiness.entitlement_failures(
        entitlements, name, distribution=mode == 'distribution-preflight', main_app=name == 'Watt'))
    if trust_mode == 'certificate' and mode != 'distribution-preflight':
        verification.require('TeamIdentifier=' + signing_team + '\n' in detail and 'Authority=' in detail,
                'certificate mode requires configured Apple team signature: ' + name)
        if re.fullmatch(r'[A-Z0-9]{10}', signing_team):
            verification.run([CODESIGN, '--verify', '--strict', '--all-architectures', '-R',
                 'anchor apple generic and certificate leaf[subject.OU] = "' + signing_team + '" and identifier "' + expected + '"', str(binary)])
    # Inspect both universal architecture requirement branches without interpreting a team as trust.
    requirement = verification.run([CODESIGN, '-d', '-r-', str(binary)])
    verification.failures.extend(release_readiness.codesign_identity_failures(
        detail, requirement, name, distribution=mode == 'distribution-preflight'))



def _verify_widget(application: Path, info: dict, identity: str, build: str, mode: str, trust_mode: str, verification: Verification) -> None:
    widget = application / 'Contents/PlugIns/WattPowerWidget.appex'
    widget_info = plistlib.loads((widget / 'Contents/Info.plist').read_bytes())
    verification.require(widget_info.get('CFBundleIdentifier') == identity + '.widget', 'widget bundle identifier mismatch')
    verification.require(widget_info.get('CFBundleVersion') == build, 'widget build version mismatch')
    verification.require(widget_info.get('CFBundleShortVersionString') == info.get('CFBundleShortVersionString'),
            'widget marketing version mismatch')
    verification.require(widget_info.get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.widgetkit-extension',
            'missing WidgetKit extension point')
    verification.run([CODESIGN, '--verify', '--strict', '--all-architectures', str(widget)])
    widget_detail = verification.run([CODESIGN, '-dvv', str(widget)])
    verification.require('Identifier=' + identity + '.widget\n' in widget_detail, 'widget code identifier mismatch')
    widget_entitlements = subprocess.run(
        [CODESIGN, '-d', '--entitlements', ':-', str(widget)],
        capture_output=True, check=True)
    entitlements = plistlib.loads(widget_entitlements.stdout)
    expected = {'com.apple.security.app-sandbox': True}
    if WIDGET_SIGNING_TEAM_LINE in widget_detail and trust_mode != 'certificate':
        expected['com.apple.security.application-groups'] = ['GUT4TJFVQ2.io.github.ben-ranford.watt.widget']
    verification.require(entitlements == expected, 'widget entitlement mismatch')
    if mode == 'distribution-preflight':
        verification.require(WIDGET_SIGNING_TEAM_LINE in widget_detail, 'widget distribution signing team mismatch')
    requirement = verification.run([CODESIGN, '-d', '-r-', str(widget)])
    verification.failures.extend(release_readiness.codesign_identity_failures(
        widget_detail, requirement, 'widget', distribution=mode == 'distribution-preflight'))


def _verify_distribution(application: Path, info: dict, identity: str, mode: str, verification: Verification) -> None:
    verification.run([CODESIGN, '--verify', '--deep', '--strict', '--all-architectures', str(application)])
    if mode == 'distribution-preflight':
        assessment = verification.run(['/usr/sbin/spctl', '-a', '-vvv', '-t', 'exec', str(application)])
        lowered = assessment.lower()
        verification.require('accepted' in lowered and 'notarized developer id' in lowered,
                'Gatekeeper must accept a notarised Developer ID app')
        verification.run(['xcrun', 'stapler', 'validate', str(application)])
    symbols = verification.run(['/usr/bin/nm', '-gj', str(application / 'Contents/MacOS/Watt')])
    verification.require(not re.search(r'J(?a:\d)+FixtureLaunch|StoryFixtures|FixtureLaunchSelection', symbols), 'debug fixture symbols present')
    verification.require((application / 'Contents/Library/LaunchDaemons' / (identity + '.helper.plist')).is_file(), 'missing bundled daemon plist')
    if mode == 'distribution-preflight':
        endpoints = release_lib.load_update_endpoints(Path(__file__).resolve().parents[1])
        verification.failures.extend(release_readiness.distribution_plist_failures(info, endpoints=endpoints))


def _archive_bundle(application: Path, archive: Path, verification: Verification) -> None:
    output = archive.absolute()
    verification.require(not output.exists() and output.parent.is_dir(), 'archive must be a new output in an existing directory')
    verification.require(application not in output.parents, 'archive cannot be inside the input bundle')
    if verification.failures:
        raise ValueError('\n'.join(verification.failures))
    # Exclusive reservation prevents overwriting an existing output.
    descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    os.close(descriptor)
    try:
        environment = dict(os.environ, COPYFILE_DISABLE='1')
        verification.run(['/usr/bin/tar', '--format', 'ustar', '-cf', str(output), '-C', str(application.parent), application.name], environment=environment)
        verification.run([str(application / 'Contents/MacOS/WattMaintenance'), '--validate-archive', str(output)])
    except Exception:
        output.unlink(missing_ok=True)
        raise
    print('Validated USTAR archive:', output)


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['local', 'distribution-preflight'])
    parser.add_argument('application', type=Path)
    parser.add_argument('--clear-quarantine', action='store_true', help='remove quarantine only from this verified bundle')
    parser.add_argument('--archive', type=Path, help='create a new uncompressed USTAR archive after successful checks')
    args = parser.parse_args(argv)
    verification = Verification()

    try:
        application = args.application.absolute()
        _check_bundle_layout(application, verification)
        info, identity, build, trust_mode, signing_team = _read_bundle_metadata(application, args.mode, verification)
        _verify_tools(application, identity, args.mode, trust_mode, signing_team, verification)
        _verify_widget(application, info, identity, build, args.mode, trust_mode, verification)
        _verify_distribution(application, info, identity, args.mode, verification)
        if verification.failures:
            raise ValueError('\n'.join(verification.failures))
        if args.clear_quarantine:
            verification.run(['/usr/bin/xattr', '-dr', 'com.apple.quarantine', str(application)])
        if args.archive:
            _archive_bundle(application, args.archive, verification)
        if args.mode == 'distribution-preflight':
            passed = 'Developer ID identity and notarisation ticket'
        else:
            passed = 'ad-hoc/certificate identities'
        print('PASS:', args.mode, 'bundle, embedded tools,', passed, 'and fixture exclusion verified')
        print('Local software evidence only; administrator, source and supported-host gates remain unverified.')
    except (ValueError, OSError) as error:
        print('BLOCKED: ' + str(error), file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
