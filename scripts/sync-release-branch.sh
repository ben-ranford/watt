#!/bin/bash
# Run trusted main code against a separate generated release checkout.
set -euo pipefail
branch="${RELEASE_PLEASE_BRANCH:-}"
if [[ "${branch}" != 'release-please--branches--main--components--Watt' ]]; then
  echo "Refusing to sync CFBundleVersion onto an unexpected release branch." >&2
  exit 1
fi
trusted="$(cd "$(dirname "$0")/.." && pwd)"
candidate="${RELEASE_CANDIDATE_DIR:-}"
main_sha="${RELEASE_MAIN_SHA:-}"
if [[ -z "${candidate}" || -z "${main_sha}" || ! -d "${candidate}/.git" ]]; then
  echo "Refusing to sync from this checkout; separate candidate and main SHA required." >&2
  exit 1
fi
candidate="$(cd "${candidate}" && pwd)"
if [[ "${candidate}" == "${trusted}" || "$(git -C "${candidate}" rev-parse --abbrev-ref HEAD)" != "${branch}" ]]; then
  echo "Refusing to sync from this checkout." >&2
  exit 1
fi
python3 "${trusted}/scripts/validate-release-candidate.py" --candidate "${candidate}" --main-sha "${main_sha}"
python3 "${trusted}/scripts/sync-release-version.py" --root "${candidate}" --write
python3 "${trusted}/scripts/validate-release-candidate.py" --candidate "${candidate}" --main-sha "${main_sha}" --after-sync
git -C "${candidate}" add -- \
  Resources/ReleaseIdentity.json \
  Resources/Helper/Info.plist \
  HelperShared/HelperXPC.swift \
  Watt.xcodeproj/project.pbxproj
if git -C "${candidate}" diff --cached --quiet; then
  echo "CFBundleVersion already matches the release marketing version."
  exit 0
fi
git -C "${candidate}" -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit -m "chore: sync CFBundleVersion to the release marketing version"
