"""Resolve CLI artifact paths within explicitly trusted local work directories."""
from __future__ import annotations

import os
import stat
import tempfile
from pathlib import Path
from collections.abc import Iterable


class ArtifactPathError(ValueError):
    """An argument is outside the release or CI working directories."""


def _owned_directory(directory: Path, *, private: bool = False) -> bool:
    try:
        metadata = directory.stat()
    except OSError:
        return False
    forbidden = 0o077 if private else 0o022
    return stat.S_ISDIR(metadata.st_mode) and metadata.st_uid == os.geteuid() and not metadata.st_mode & forbidden


def _private_scratch_root(path: Path) -> Path | None:
    temporary = Path(tempfile.gettempdir()).resolve()
    if not path.is_relative_to(temporary):
        return None
    if _owned_directory(temporary, private=True):
        return temporary
    relative = path.relative_to(temporary)
    if not relative.parts:
        return None
    # A shared temporary directory is only a container for private scratch.
    directory = temporary / relative.parts[0]
    return directory if _owned_directory(directory, private=True) else None


def artifact_roots(path: Path) -> tuple[Path, ...]:
    """Explicit work directories, plus private process or CI scratch space."""
    roots = [Path(__file__).resolve().parents[1], Path.cwd()]
    runner_temp = os.environ.get('RUNNER_TEMP')
    if runner_temp:
        roots.append(Path(runner_temp))
    scratch = _private_scratch_root(path)
    if scratch is not None:
        roots.append(scratch)
    return tuple(roots)


def checked_artifact_path(path: Path, roots: Iterable[Path] | None = None) -> Path:
    """Canonicalize before reading or writing, including through existing symlinks.

    To use a file in another reviewed local directory, invoke the tool from that
    directory. The command-line filename alone cannot authorize a new root.
    """
    resolved = os.path.realpath(path)
    permitted = artifact_roots(Path(resolved)) if roots is None else roots
    for root in permitted:
        base_dir = os.path.realpath(root)
        if base_dir == os.path.abspath(os.sep) or not _owned_directory(Path(base_dir)):
            continue
        if resolved == base_dir or resolved.startswith(base_dir + os.sep):
            return Path(resolved)
    raise ArtifactPathError('artifact path is outside the approved working directories')
