"""Report the fixed sampler structure and controlled fixture scores only.
Never emit raw process names, PIDs or their scores to GitHub logs/artifacts.
"""
import pathlib
import plistlib
import re
import sys

path, err, code, busy, idle, mode = sys.argv[1:]
raw = pathlib.Path(path).read_bytes()
error = pathlib.Path(err).read_bytes()
print(f"{mode}: exit={code}, bytes={len(raw)}, stderr_bytes={len(error)}, within_existing_1MiB_cap={len(raw)+len(error)<=1024*1024}")
if error:
    # Disposable runner diagnostic, still suppress paths, identifiers and process/user names.
    text = error.decode("utf-8", "replace").strip()
    lowered = text.lower()
    if len(text) <= 160 and all(c.isalpha() or c in " ,.:;_()-\n" for c in text) and not any(word in lowered for word in ("process", "pid", "user", "path", "token", "secret")):
        print(f"{mode}: bounded tool diagnostic: {text}")
    elif len(error) <= 160:
        # The disposable runner has no personal process data. Strip paths,
        # long numeric identifiers, addresses and control characters anyway.
        sanitized = re.sub(r"/\S+|[0-9a-fA-F]{8,}|\b[0-9]{3,}\b|[\x00-\x1f]", "[redacted]", text)
        print(f"{mode}: short sanitized tool diagnostic: {sanitized}")
    else:
        print(f"{mode}: redacted tool diagnostic keywords {[word for word in ('warning', 'gpu', 'smc', 'unsupported', 'invalid', 'average', 'virtual', 'sampling', 'failed', 'unavailable') if word in lowered]}")
if int(code) != 0:
    for label, key in [("privilege missing", b"superuser"), ("sampler unsupported", b"unsupported"), ("option rejected", b"unrecognized"), ("unavailable", b"unavailable")]:
        if key in error.lower():
            print(f"{mode}: {label}")
    sys.exit(0)
try:
    try:
        root = plistlib.loads(raw)
    except Exception:
        root = plistlib.loads(raw[:-1] if raw.endswith(b"\0") else raw)
except Exception as failure:
    print(f"{mode}: plist decode failed ({type(failure).__name__})")
    sys.exit(0)
if not isinstance(root, dict):
    print(f"{mode}: unexpected root {type(root).__name__}")
    sys.exit(0)
print(f"{mode}: root keys={sorted(root.keys())}; elapsed_ns={root.get('elapsed_ns')}; is_delta={root.get('is_delta')}")
coalitions = root.get("coalitions", [])
tasks = root.get("tasks", [])
if not isinstance(coalitions, list):
    coalitions = []
if not isinstance(tasks, list):
    tasks = []

def keys(rows):
    return sorted({k for row in rows if isinstance(row, dict) for k in row})

nested = [task for row in coalitions if isinstance(row, dict) and isinstance(row.get("tasks"), list) for task in row["tasks"]]
print(f"{mode}: tasks={len(tasks)} task_keys={keys(tasks)}")
print(f"{mode}: coalitions={len(coalitions)} coalition_keys={keys(coalitions)}")
print(f"{mode}: nested_tasks={len(nested)} nested_task_keys={keys(nested)}")
print(f"{mode}: coalition records missing tasks={sum(not isinstance(row.get('tasks'), list) for row in coalitions if isinstance(row, dict))}, missing metric={sum(not isinstance(row.get('energy_impact_per_s'), (int, float)) for row in coalitions if isinstance(row, dict))}, nested records missing pid={sum(not isinstance(row.get('pid'), int) for row in nested if isinstance(row, dict))}")
for kind, pid in [("busy", int(busy)), ("idle", int(idle))]:
    fixture_coalitions = [row for row in coalitions if isinstance(row, dict) and row.get("name") == f"io.github.ben-ranford.watt.probe.{kind}"]
    member = sum(1 for row in fixture_coalitions for task in row.get("tasks", []) if isinstance(task, dict) and task.get("pid") == pid)
    score = [(row.get("energy_impact"), row.get("energy_impact_per_s")) for row in fixture_coalitions]
    top_matches = [row for row in tasks if isinstance(row, dict) and row.get("pid") == pid]
    nested_matches = [row for row in nested if isinstance(row, dict) and row.get("pid") == pid]
    print(f"{mode}: fixture {kind}: coalition_matches={len(fixture_coalitions)} exact_pid_membership={member} coalition_score={score} top_task_matches={len(top_matches)} nested_task_matches={len(nested_matches)} task_scores={[(row.get('energy_impact'),row.get('energy_impact_per_s')) for row in top_matches+nested_matches]}")
