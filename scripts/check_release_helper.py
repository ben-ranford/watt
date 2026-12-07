#!/usr/bin/env python3
"""Fail if a Release WattHelper binary contains the Debug test request path."""

from __future__ import annotations

import sys
from pathlib import Path

FORBIDDEN = (
    b'WATT_HELPER_TEST_RECORD',
    b'WATT_HELPER_TEST_REQUEST',
    b'WATT_HELPER_TEST_REPLY',
    b'WATT_HELPER_TEST_SEQUENCE',
    b'WATT_HELPER_TEST_FIXTURE',
    b'WATT_HELPER_TEST_SAMPLER',
)


def forbidden_names(data: bytes) -> list[str]:
    return [name.decode('ascii') for name in FORBIDDEN if name in data]


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    if len(args) != 1:
        print('usage: check_release_helper.py <WattHelper>', file=sys.stderr)
        return 2
    path = Path(args[0])
    try:
        data = path.read_bytes()
    except OSError as error:
        print(f'error: cannot read {path}: {error}', file=sys.stderr)
        return 2
    found = forbidden_names(data)
    if found:
        joined = ', '.join(found)
        print(f'error: {path} contains Debug helper test strings: {joined}', file=sys.stderr)
        return 1
    print(f'PASS: {path} does not contain the Debug helper test request path')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
