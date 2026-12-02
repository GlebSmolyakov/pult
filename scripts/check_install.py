import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
MOCK = r'''
import json
import os
from pathlib import Path
import sys
name = Path(sys.argv[0]).name
root = Path(os.environ["INSTALL_FIXTURE"])
state_path = root / "state.json"
s = json.loads(state_path.read_text())
s["events"].append(name + " " + " ".join(sys.argv[1:]))
result = 0
dest = root / "destination" / "Pult.app"
if name == "curl":
    Path(sys.argv[sys.argv.index("-o") + 1]).touch()
elif name == "ditto":
    if "-x" in sys.argv:
        (Path(sys.argv[-1]) / "Pult.app").mkdir(parents=True)
    else:
        assert not s["loaded"] and not s["main"] and not s["helper"], s
        dest.mkdir(parents=True)
        (dest / "new").touch()
        s["copied"] = True
elif name == "ps":
    if s["main"]:
        print("123 " + str(dest / "Contents/MacOS/Pult"))
    if s["helper"]:
        print("124 " + str(dest / "Contents/Helpers/PultUpdater.app/Contents/MacOS/PultUpdater"))
        if not s["loaded"] and s["mode"] != "stuck-helper":
            s["helper"] = False
elif name == "osascript":
    if s["mode"] == "quit-refused":
        result = 1
    else:
        assert 'to quit' in " ".join(sys.argv)
        s["main"] = False
elif name == "launchctl":
    if sys.argv[1] == "print":
        result = 0 if s["loaded"] else 1
        program = "/Applications/Another/Pult.app/Contents/MacOS/Pult" if s["mode"] == "foreign-agent" else str(dest / "Contents/MacOS/Pult")
        print("\tprogram = " + program)
    elif sys.argv[1] == "bootout":
        assert not s["main"]
        if s["mode"] == "bootout-refused":
            result = 1
        else:
            s["loaded"] = False
    else:
        raise AssertionError(sys.argv)
elif name == "open":
    assert s["copied"]
    s["opened"] = True
elif name == "id":
    print("501")
state_path.write_text(json.dumps(s))
sys.exit(result)
'''

for mode in ["success", "quit-refused", "bootout-refused", "stuck-helper", "not-running", "foreign-agent"]:
    with tempfile.TemporaryDirectory(prefix="pult-install-") as temporary:
        fixture = Path(temporary)
        binaries = fixture / "bin"
        binaries.mkdir()
        for name in ["curl", "ditto", "codesign", "ps", "osascript", "launchctl", "open", "sleep", "id"]:
            path = binaries / name
            path.write_text("#!" + sys.executable + "\n" + MOCK)
            path.chmod(0o755)
        old = fixture / "destination/Pult.app"
        old.mkdir(parents=True)
        (old / "old").touch()
        state = fixture / "state.json"
        state.write_text(json.dumps(dict(mode=mode, events=[], loaded=mode != "not-running", main=mode not in ["not-running", "foreign-agent"], helper=mode not in ["not-running", "foreign-agent"], copied=False, opened=False)))
        env = dict(os.environ, PATH=str(binaries) + ":/usr/bin:/bin", INSTALL_FIXTURE=str(fixture), PULT_DEST=str(old.parent), PULT_OPEN="1")
        run = subprocess.run(["/bin/bash", str(ROOT / "scripts/install.sh")], env=env, capture_output=True, text=True, timeout=30)
        final = json.loads(state.read_text())
        if mode in ["success", "not-running"]:
            assert run.returncode == 0 and final["copied"] and final["opened"], (mode, run.stderr, final)
            assert not (old / "old").exists()
            if mode == "success":
                order = [event.split()[0] for event in final["events"]]
                assert order.index("osascript") < order.index("launchctl") < len(order) - 1
        else:
            assert run.returncode != 0 and not final["copied"] and not final["opened"], (mode, final)
            assert (old / "old").exists()
            if mode == "foreign-agent":
                assert not any("bootout" in event for event in final["events"]), final
print("install fixtures: 6 passed")
