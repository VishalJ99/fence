#!/Volumes/MacMiniStorage/FenceLab/tools/venv/bin/python
"""Drive a disposable Fence guest from the mini. Never use the host desktop."""
from contextlib import contextmanager
import json
import os
import re
import select
import shlex
from pathlib import Path
import subprocess as sp
import sys
from tempfile import TemporaryDirectory
import time

lab = Path("/Volumes/MacMiniStorage/FenceLab")
private = Path.home()/".private/fence-lab"
storage = lab/"vm"
vm = os.environ.get("FENCE_VM", "work")
if not re.fullmatch(r"work(-[a-z0-9-]+)?", vm) or Path.home() != Path("/Users/dross"):
    sys.exit("Run on the Fence mini with a named lab guest.")
os.environ.update(LUME_TELEMETRY_ENABLED="false", LUME_HOME=str(storage))
os.umask(0o077)


def machines():
    return json.loads(sp.check_output([lab/"tools/lume", "ls", "--storage", "fence", "--format", "json"]))


def info():
    data = next((m for m in machines() if m["name"] == vm), None)
    if not data:
        sys.exit("No lab copy. Run fresh first.")
    if data["status"] != "running" or data.get("sharedDirectories") or data["networkMode"] != "nat":
        sys.exit("Expected the running, unshared Fence guest.")
    return data


@contextmanager
def display_socket():
    # The checked guest signals readiness, then waits on a pipe separate from console input.
    with TemporaryDirectory(dir=lab/"cache", prefix="display-") as directory:
        path = f"{directory}/vnc"
        ssh = guest_command("echo ready; exec cat >/dev/null", "-o", "ExitOnForwardFailure=yes",
                            "-L", f"{path}:127.0.0.1:5900")
        with sp.Popen(ssh, stdin=sp.PIPE, stdout=sp.PIPE) as tunnel:
            try:
                readable, _, _ = select.select([tunnel.stdout], [], [], 10)
                if not readable or tunnel.stdout.readline() != b"ready\n":
                    sys.exit("Guest display forwarding did not start.")
                yield path
            finally:
                tunnel.terminate()


def ui(actions):
    from vncdotool import api

    def execute(actions):
        commands = iter(actions)
        region = None
        for action in commands:
            if action == "region":
                region = [int(next(commands)) for _ in range(4)]
            elif action == "wait":
                time.sleep(float(next(commands)))
            elif action == "key":
                client.keyPress(next(commands))
            elif action in ("type", "auth"):
                if action == "auth":
                    name = {"lume": "lume.pass", "fencetwo": "guest.pass"}[next(commands)]
                    text = (private/name).read_text().strip()
                else:
                    text = next(commands)
                for char in text:
                    client.keyPress("shift-" + char.lower() if char.isupper() else char)
                    time.sleep(.025)
            elif action in ("click", "shift-click", "double", "move", "drag"):
                x, y = int(next(commands)), int(next(commands))
                client.mouseMove(x, y)
                time.sleep(.07)
                if action == "drag":
                    end_x, end_y = int(next(commands)), int(next(commands))
                    client.mouseDown(1)
                    for i in range(1, 17):
                        client.mouseMove(x + (end_x-x)*i//16, y + (end_y-y)*i//16)
                        time.sleep(.03)
                    client.mouseUp(1)
                elif action == "shift-click":
                    client.keyDown("shift")
                    try:
                        client.mousePress(1)
                    finally:
                        client.keyUp("shift")
                elif action != "move":
                    client.mousePress(1)
                    if action == "double":
                        time.sleep(.06)
                        client.mousePress(1)
            else:
                sys.exit(f"Unknown action {action}")
            time.sleep(.1)
        time.sleep(.45)
        file = str(private/"screen.png")
        if region:
            client.captureRegion(file, *region)
        else:
            client.captureScreen(file)

    with display_socket() as server, api.connect(
        server, username="lume", timeout=25, password=(private/"lume.pass").read_text().strip()
    ) as client:
        # On cold connections Screen Sharing lost clicks one second after the first frame.
        client.refreshScreen()
        time.sleep(3)
        if actions is None:
            print("Console ready", flush=True)
            for line in sys.stdin:
                execute(shlex.split(line))
                print("Screen ready", flush=True)
        else:
            execute(actions)


def guest_command(command, *options):
    ip = info().get("ipAddress")
    if not ip:
        sys.exit("Waiting for guest DHCP.")
    # Only the prepared guest has this host key. Do not consult host SSH config.
    ssh = ["ssh", "-F", "/dev/null", "-o", "HostKeyAlias=fence-guest",
           "-o", f"UserKnownHostsFile={private}/known_hosts", "-o", "StrictHostKeyChecking=yes",
           "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=6",
           "-i", private/"id_ed25519", *options, f"lume@{ip}"]
    check = '[[ $(sysctl -n hw.model) == VirtualMac* && $(id -un) == lume ]] || exit 64; '
    return [*ssh, check + command]


def guest(command, data=None, shutting_down=False):
    rc = sp.run(guest_command(command), input=data).returncode
    if rc and not (shutting_down and rc == 255):
        sys.exit(rc)


if __name__ == "__main__":
    op, *args = sys.argv[1:]
    if op in ("fresh", "start"):
        if any(m["status"] != "stopped" for m in machines()):
            sys.exit("Stop the running guest before booting a copy.")
        if op == "fresh":
            if (storage/vm).exists():
                sys.exit("This copy already exists. Choose an unused FENCE_VM=work-name.")
            sp.run(["/bin/cp", "-cR", lab/"baseline", storage/vm], check=True)
        if not (storage/vm/"disk.img").is_file():
            sys.exit("No guest disk. Run fresh first.")
        with (private/f"{vm}.log").open("w") as log:
            sp.run([lab/"tools/lume", "run", vm, "--storage", storage, "--detach",
                    "--log-file", private/f"{vm}-run.log", "--no-display", "--network", "nat",
                    "--vnc", "disabled", "--no-audio-device", "--no-clipboard-device"], stdout=log, stderr=log, check=True)
    elif op == "stop":
        guest('sudo -Sk -p "" /sbin/shutdown -h now', (private/"lume.pass").read_bytes(), shutting_down=True)
        for _ in range(45):
            if any(m["name"] == vm and m["status"] == "stopped" for m in machines()):
                print(f"{vm} stopped")
                break
            time.sleep(1)
        else:
            sys.exit("Guest shutdown not confirmed.")
    elif op in ("ui", "console"):
        ui(args if op == "ui" else None)
    elif op == "display":
        binary = lab/"tools/display"
        sp.run(["xcrun", "clang", Path(__file__).with_name("fence-lab-display.c"),
                "-framework", "CoreGraphics", "-framework", "CoreFoundation", "-o", binary], check=True)
        guest('set -e; f=$(mktemp -t fence-display); cat > "$f"; chmod 700 "$f"; "$f"', binary.read_bytes())
    elif op == "observe":
        script = Path(__file__).with_name("observe-fence-lab.sh")
        guest(shlex.join(["/bin/bash", "-s", "--", *args]), script.read_bytes())
    elif op == "stage":
        if args not in (["shipping"], ["candidate"]):
            sys.exit("Stage shipping or candidate.")
        archive = lab/"images"/(args[0]+".zip")
        guest('set -e; dir=$(mktemp -d /Users/Shared/Fence.XXXXXX); '
              'ditto -x -k - "$dir"; codesign --verify --deep --strict "$dir/Fence.app"; '
              'echo "$dir/Fence.app"; open -R "$dir/Fence.app"', archive.read_bytes())
    elif op == "guest":
        guest(args[0] if args else "/bin/bash -s", b"" if args else None)
    elif op == "status":
        state = info()
        print({k: state.get(k) for k in ("name", "status", "networkMode")})
        guest("sw_vers; stat -f '%Su' /dev/console; date; df -h /System/Volumes/Data", b"")
    else:
        sys.exit("Expected fresh, start, stop, status, display, stage, observe, guest, console, or ui.")
