#!/usr/bin/env python3
"""Sign a Watt update manifest with the Ed25519 key in WATT_UPDATE_SIGNING_KEY.

The secret is base64 of a PKCS#8 PEM (openssl genpkey -algorithm ED25519).
It is read from the environment, never from argv. The payload bytes match
JSONEncoder().encode(UpdateManifest), and the output matches SignedUpdate.
Pass --changelog and --marketing-version to include that release's notes in
the signed payload. Omitting them leaves the notes field out.
Pass --rollout to embed Resources/ReleaseRollout.json. Omitting it leaves the
rollout field out, which is what older manifests and older clients expect.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import release_lib
from release_paths import checked_artifact_path
import rollout_manifest


def _pem_from_env(directory: Path) -> Path:
    encoded = os.environ.get('WATT_UPDATE_SIGNING_KEY', '')
    if encoded.strip() == '':
        raise release_lib.ReleaseError('WATT_UPDATE_SIGNING_KEY is not set')
    path = directory / 'update-key.pem'
    release_lib.decode_base64_env(encoded, path)
    if b'BEGIN' not in path.read_bytes():
        raise release_lib.ReleaseError('WATT_UPDATE_SIGNING_KEY must be base64 of a PEM private key')
    return path


def _openssl(arguments: list[str]) -> bytes:
    result = subprocess.run(arguments, check=False, capture_output=True)
    if result.returncode != 0:
        raise release_lib.ReleaseError('openssl refused the update signing key')
    return result.stdout


def public_key_base64(pem: Path) -> str:
    der = _openssl(['openssl', 'pkey', '-in', str(pem), '-pubout', '-outform', 'DER'])
    raw = release_lib.raw_ed25519_public_key(der)
    import base64
    return base64.b64encode(raw).decode('ascii')


def sign_payload(pem: Path, payload: bytes, directory: Path) -> bytes:
    payload_path = directory / 'payload.json'
    signature_path = directory / 'signature.bin'
    public_path = directory / 'public.pem'
    payload_path.write_bytes(payload)
    _openssl(['openssl', 'pkeyutl', '-sign', '-inkey', str(pem), '-rawin', '-in', str(payload_path), '-out', str(signature_path)])
    _openssl(['openssl', 'pkey', '-in', str(pem), '-pubout', '-out', str(public_path)])
    verify = subprocess.run(
        ['openssl', 'pkeyutl', '-verify', '-pubin', '-inkey', str(public_path), '-rawin', '-in', str(payload_path), '-sigfile', str(signature_path)],
        check=False,
        capture_output=True,
    )
    if verify.returncode != 0:
        raise release_lib.ReleaseError('Ed25519 signature did not verify')
    signature = signature_path.read_bytes()
    if len(signature) != 64:
        raise release_lib.ReleaseError('Ed25519 signature must be 64 bytes')
    return signature


def _write_signed_manifest(args: argparse.Namespace, pem: Path, directory: Path) -> None:
    digest = release_lib.sha256_file(args.archive)
    notes = None
    if args.changelog is not None:
        changelog = checked_artifact_path(args.changelog)
        notes = release_lib.changelog_notes(changelog.read_text(encoding='utf-8'), args.marketing_version)
    rollout = None
    if args.rollout is not None:
        basis = int(time.time()) if args.rollout_basis is None else args.rollout_basis
        rollout_path = checked_artifact_path(args.rollout)
        spec = json.loads(rollout_path.read_text(encoding='utf-8'))
        rollout = rollout_manifest.initial_rollout(spec, basis)
    payload = release_lib.manifest_payload(
        args.identity, int(args.build), digest, args.minimum_system_version, notes, rollout
    )
    signature = sign_payload(pem, payload, directory)
    output = checked_artifact_path(args.output)
    output.write_bytes(release_lib.signed_update_document(payload, signature) + b'\n')
    print('Signed update manifest for build', args.build)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--public-key-out', type=Path, help='write the raw 32-byte public key as base64')
    parser.add_argument('--archive', type=Path, help='ustar artifact whose sha256 is signed')
    parser.add_argument('--identity')
    parser.add_argument('--build')
    parser.add_argument('--minimum-system-version')
    parser.add_argument('--changelog', type=Path, help='CHANGELOG.md whose section is signed into the manifest')
    parser.add_argument('--marketing-version', help='release whose changelog section is signed, for example 1.2.3')
    parser.add_argument('--rollout', type=Path, help='ReleaseRollout.json embedded in the signed payload')
    parser.add_argument('--rollout-basis', type=int, help='unix seconds the rollout schedule starts; default is now')
    parser.add_argument('--output', type=Path, help='SignedUpdate JSON path')
    args = parser.parse_args()
    if args.public_key_out is None and args.output is None:
        parser.error('pass --public-key-out, --output, or both')
    if args.output is not None and None in (args.archive, args.identity, args.build, args.minimum_system_version):
        parser.error('--output requires --archive, --identity, --build, and --minimum-system-version')
    if (args.changelog is None) != (args.marketing_version is None):
        parser.error('--changelog and --marketing-version are used together')
    if args.rollout_basis is not None and args.rollout is None:
        parser.error('--rollout-basis requires --rollout')
    try:
        with tempfile.TemporaryDirectory(prefix='watt-update-sign-') as temporary:
            directory = Path(temporary)
            pem = _pem_from_env(directory)
            if args.public_key_out is not None:
                public_key_out = checked_artifact_path(args.public_key_out)
                public_key_out.write_text(public_key_base64(pem) + '\n')
                public_key_out.chmod(0o600)
            if args.output is not None:
                _write_signed_manifest(args, pem, directory)
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        print('BLOCKED: ' + str(error), file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
