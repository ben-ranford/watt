#!/bin/bash
# Disposable hosted Mac only. Exercise actual signed installer operations.
# Produce a legacy mixed-generation history using the earlier signed installer;
# do not fabricate or edit root-owned records, trust keys or generation files.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'Disposable hosted macOS only'; exit 2
fi
protected='/Library/Application Support/Watt'
public="${protected}/helper-trust.json"
lock="${protected}/installer.lock"
release="${protected}/release-trust.json"
generations="${protected}/generations"
helper='/Library/PrivilegedHelperTools/io.github.ben-ranford.watt.helper'
launch_plist='/Library/LaunchDaemons/io.github.ben-ranford.watt.helper.plist'
if pgrep -x Watt >/dev/null || [[ -e "${protected}" || -L "${protected}" || -e "${helper}" || -L "${helper}" || -e "${launch_plist}" || -L "${launch_plist}" ]]; then
  echo 'Existing Watt install; refuse disposable diagnostic'; exit 2
fi
umask 077
stage="$(mktemp -d "${RUNNER_TEMP}/watt-helper-continuity.XXXXXXXX")"
stage="$(cd "${stage}" && pwd -P)"
mkdir -m 700 "${stage}/tmp"
export TMPDIR="${stage}/tmp/"
# The VM is disposable. On failure keep protected evidence untouched for
# diagnosis and let GitHub destroy the host, rather than force deletion.
trap 'rm -rf "${stage}"' EXIT
if [[ ! -e /Library/PrivilegedHelperTools ]]; then
  sudo -n install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
fi
cdhash() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
check_app() {
  local app="$1" expected="$2"
  test "$(cdhash "${app}")" = "${expected}"
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "${app}/Contents/Info.plist")" = 1006000
  codesign --verify --deep --strict --all-architectures "${app}"
}
fetch() {
  local name="$1" run="$2" digest="$3" expected="$4"
  mkdir -m 700 "${stage}/${name}"
  gh run download "${run}" --repo ben-ranford/watt --name Watt-app-pr --dir "${stage}/${name}"
  local zip="${stage}/${name}/Watt.app.zip"
  echo "${digest}  ${zip}" | shasum -a 256 -c -
  ditto -x -k "${zip}" "${stage}/${name}"
  local app="${stage}/${name}/Watt.app"
  check_app "${app}" "${expected}"
  xcrun stapler validate "${app}"
  spctl --assess --type execute -vv "${app}"
}
# The earlier signed artifact has the historically broken bootstrap behavior.
# Both exact artifacts are build 1006000; generation continuity, not a build
# override, must permit the corrected same-build re-enrollment.
legacy_hash=1de471563707a1937ae8aa4a09973234e7aa74a0
corrected_hash=c34d0831222e9e58374741bc43785315d98472cf
fetch legacy 50257802787 42643481f3f77415fd993a43ce1ef422ece2d93f510f7bd068ca59a28b643329 "${legacy_hash}"
fetch corrected 50277743147 f4ab0152a6a9278bc90f01c9ae58c8894818f3d52e4bb01d5664dc8c445b9265 "${corrected_hash}"
record_field() {
  python3 - "$1" "$2" <<'PY'
import json, sys, uuid
with open(sys.argv[1], "rb") as f:
    record = json.load(f)
assert record["build"] == 1006000
assert record["generation"] > 0
assert str(uuid.UUID(record["installationID"])).upper() == record["installationID"]
print(record[sys.argv[2]])
PY
}
assert_absent() {
  for item in "${public}" "${helper}" "${launch_plist}" "${protected}/installer-journal.json"; do
    [[ ! -e "${item}" && ! -L "${item}" ]]
  done
  if sudo -n launchctl print system/io.github.ben-ranford.watt.helper >/dev/null 2>&1; then
    echo 'Helper launchd service still registered'; return 1
  fi
}
installer=''
installed_app=''
installation=''
generation=''
bootstrap() {
  local source="$1" expected="$2" label="$3"
  installer="${source}/Contents/MacOS/WattHelperInstaller"
  local preflight="${stage}/${label}.preflight"
  "${installer}" --preflight --source "${source}" > "${preflight}"
  local approval
  approval="$(sed -n 's/^Approval: //p' "${preflight}")"
  [[ "${approval}" =~ ^[0-9a-f]{64}$ ]]
  (umask 022; sudo -n "${installer}" --bootstrap-reviewed --source "${source}" --approval "${approval}") | tee "${stage}/${label}.install.log"
  sudo -n cat "${public}" > "${stage}/${label}.record.json"
  installation="$(record_field "${stage}/${label}.record.json" installationID)"
  generation="$(record_field "${stage}/${label}.record.json" generation)"
  installed_app="${generations}/${installation}-${generation}/Watt.app"
  check_app "${installed_app}" "${expected}"
  grep -Fq "Installed protected generation ${generation}. Application: ${installed_app}" "${stage}/${label}.install.log"
  sudo -n cmp -s "${public}" "${installed_app%/Watt.app}/record.json"
  sudo -n cmp -s "${public}" "${lock}"
  sudo -n launchctl print system/io.github.ben-ranford.watt.helper | grep -E 'state =|program ='
  installer="${installed_app}/Contents/MacOS/WattHelperInstaller"
  echo "${label}: installation=${installation}, generation=${generation}, build=1006000"
}
remove_helper() {
  local label="$1"
  sudo -n "${installer}" --remove-helper --installation "${installation}" --generation "${generation}"
  assert_absent
  test -d "${installed_app}"
  sudo -n cmp -s "${lock}" "${stage}/${label}.record.json"
  echo "${label}: helper removed, exact root generation and lock retained."
}
legacy="${stage}/legacy/Watt.app"
corrected="${stage}/corrected/Watt.app"
bootstrap "${legacy}" "${legacy_hash}" legacy-first
first_id="${installation}"
test "${generation}" = 1
remove_helper legacy-first
bootstrap "${legacy}" "${legacy_hash}" legacy-second
second_id="${installation}"
test "${generation}" = 1
test "${second_id}" != "${first_id}"
remove_helper legacy-second
test -d "${generations}/${first_id}-1"
test -d "${generations}/${second_id}-1"
echo 'Genuine legacy installer produced two root-established historical UUID lineages.'
bootstrap "${corrected}" "${corrected_hash}" corrected-first
test "${installation}" = "${second_id}"
test "${generation}" = 2
test -d "${generations}/${first_id}-1"
test -d "${generations}/${second_id}-1"
# The fixture is the actual public verification key bundled with the signed app;
# no private signing material is involved.
key="$(/usr/libexec/PlistBuddy -c 'Print WATTUpdatePublicKey' "${corrected}/Contents/Info.plist")"
python3 - "${key}" <<'PY'
import base64, sys
assert len(base64.b64decode(sys.argv[1], validate=True)) == 32
PY
sudo -n "${installer}" --provision-release-key --installation "${installation}" --identity io.github.ben-ranford.watt --public-key "${key}"
sudo -n cat "${release}" > "${stage}/release-trust.json"
python3 - "${stage}/release-trust.json" "${second_id}" "${key}" <<'PY'
import json, sys
with open(sys.argv[1], "rb") as f:
    trust = json.load(f)
assert trust["installationID"] == sys.argv[2]
assert trust["identity"] == "io.github.ben-ranford.watt"
assert trust["publicKey"] == sys.argv[3]
PY
remove_helper corrected-first
bootstrap "${corrected}" "${corrected_hash}" corrected-second
test "${installation}" = "${second_id}"
test "${generation}" = 3
sudo -n cmp -s "${release}" "${stage}/release-trust.json"
test -d "${generations}/${first_id}-1"
test -d "${generations}/${second_id}-1"
test -d "${generations}/${second_id}-2"
remove_helper corrected-second
# Remove through the exact current protected installer, not broad rm.
sudo -n "${installer}" --uninstall --installation "${installation}" --generation "${generation}"
assert_absent
[[ ! -e "${protected}" && ! -L "${protected}" ]]
echo 'PASS: genuine mixed historical installation re-enrolled with stable UUID, monotonic generation, preserved release key, and complete verified uninstall.'
