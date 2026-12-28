"""Resolve CLI artifact paths within explicitly trusted local work directories."""
from __future__ import annotations

import os
import tempfile
from pathlib import Path
from collections.abc import Iterable


class ArtifactPathError(ValueError):
    """An argument is outside the release or CI working directories."""


def artifact_roots() -> tuple[Path, ...]:
    """Checked-out sources, current working directory, and process/CI scratch space."""
    roots = [Path(__file__).resolve().parents[1], Path.cwd(), Path(tempfile.gettempdir()), Path('/tmp')]
    runner_temp = os.environ.get('RUNNER_TEMP')
    if runner_temp:
        roots.append(Path(runner_temp))
    return tuple(roots)


def checked_artifact_path(path: Path, roots: Iterable[Path] | None = None) -> Path:
    """Canonicalize before reading or writing, including through existing symlinks.

    To use a file in another reviewed local directory, invoke the tool from that
    directory. The command-line filename alone cannot authorize a new root.
    """
    resolved = os.path.realpath(path)
    permitted = artifact_roots() if roots is None else roots
    for root in permitted:
        base_dir = os.path.realpath(root)
        if base_dir == os.path.abspath(os.sep):
            continue  # A volume root is not a scoped working directory.
        if resolved == base_dir or resolved.startswith(base_dir + os.sep):
            return Path(resolved)
    raise ArtifactPathError('artifact path is outside the approved working directories')
