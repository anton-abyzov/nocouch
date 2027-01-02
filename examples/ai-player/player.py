"""One supervised observation, stick movement and comparison. No arguments runs offline."""
import argparse
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CTL = "/Applications/NoCouch.app/Contents/Helpers/nocouchctl"
MOVES = json.loads((ROOT / "controls.json").read_text())
LESSONS = json.loads((ROOT / "lessons.json").read_text())


def stick(move):
    command, ms = move
    kind, side, x, y = command.split()
    if (kind != "stick" or side not in ("left", "right")
            or not all(-1 <= float(v) <= 1 for v in (x, y))
            or type(ms) is not int or not 40 <= ms <= 1000):
        raise ValueError("Invalid stick movement")
    return [kind, side, x, y, "--hold", str(ms)]


def windows():
    # Print dimensions only. Never pass another app's window title to the agent.
    code = """
    import AppKit
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier:
        "io.github.anton-abyzov.nocouch")
    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
    for w in rows as? [[String:Any]] ?? [] {
        guard let pid = w["kCGWindowOwnerPID"] as? Int32,
              apps.contains(where: { $0.processIdentifier == pid }),
              let id = w["kCGWindowNumber"] as? Int,
              let bounds = w["kCGWindowBounds"] as? [String:Any],
              let width = bounds["Width"], let height = bounds["Height"] else { continue }
        print(id, width, height)
    }
    """
    lines = subprocess.check_output(["/usr/bin/swift", "-e", code], text=True, timeout=20)
    return {int(row.split()[0]): row for row in lines.splitlines() if row.strip()}


def control(*args):
    return subprocess.run([CTL, *args], check=True, stdout=subprocess.PIPE,
                          timeout=4).stdout


def step(capture, agent, ctl, approve, notes):
    before = capture("before")
    history = json.loads(notes.read_text()) if notes.exists() else []
    observed = time.monotonic()
    decision = agent(phase="choose", before=before, controls=MOVES,
                     lessons=LESSONS, history=history)
    context = decision["context"]
    if context == "stop":
        return "Stopped"
    name = decision["move"]
    args = stick(MOVES[context][name])
    if not approve(context, name):
        return "Cancelled"
    status = json.loads(ctl("status", "--json"))["status"]
    if status["acceptsInput"] is not True or status["held"] != []:
        return "Input unavailable or already held"
    if time.monotonic() - observed > 15:
        return "Expired. Inspect a fresh frame."
    try:
        ctl(*args)
    except (KeyboardInterrupt, subprocess.TimeoutExpired):
        ctl("release")
        raise
    time.sleep(0.25)
    result = agent(phase="compare", before=before, after=capture("after"),
                   context=context, move=name)
    if result["outcome"] == "success":
        return "Agent reported success"
    if result["outcome"] not in ("blocked", "unexpected", "uncertain"):
        raise ValueError("Invalid outcome")
    fix = result["next"]
    if fix != "stop" and fix not in MOVES[context]:
        raise ValueError("Invalid correction")
    history.append(dict(context=context, move=name, outcome=result["outcome"], next=fix))
    notes.parent.mkdir(parents=True, exist_ok=True)
    notes.write_text(json.dumps(history[-20:], indent=2) + "\n")
    return "Lesson saved. No retry."


def offline(folder):
    calls = []
    replies = iter([dict(context="foot", move="walk"), dict(outcome="blocked", next="leftStep")])

    def fake(*args):
        calls.append(args)
        return '{"status":{"acceptsInput":true,"held":[]}}'

    notes = folder / "history.json"
    step(str, lambda **kw: next(replies), fake, lambda *_: True, notes)
    if calls != [("status", "--json"), ("stick", "left", "0", "0.64", "--hold", "850")]:
        raise RuntimeError("Unexpected control sequence")
    if json.loads(notes.read_text())[0]["next"] != "leftStep":
        raise RuntimeError("Missing correction")
    for accepts, held in [(False, []), (True, ["cross"])]:
        def unavailable(*args):
            if args != ("status", "--json"):
                raise RuntimeError("Sent input while unavailable")
            return json.dumps(dict(status=dict(acceptsInput=accepts, held=held)))

        step(str, lambda **kw: dict(context="foot", move="walk"),
             unavailable, lambda *_: True, notes)
    for invalid in [("stick left 2 0", 80), ("stick right 0 1", 1001)]:
        try:
            stick(invalid)
        except ValueError:
            continue
        raise RuntimeError("Accepted invalid movement")
    print("Offline check passed. Walk blocked, try leftStep next time.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", type=int, metavar="WINDOW_ID")
    parser.add_argument("--agent", type=Path, help="Trusted local executable")
    parser.add_argument("--windows", action="store_true", help="List NoCouch window IDs and sizes")
    args = parser.parse_args()
    if args.windows:
        print(*windows().values(), sep="\n")
        return
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        if args.live is None and not args.agent:
            return offline(folder)
        if not args.agent or not args.live or args.live < 1:
            parser.error("Live use requires --live WINDOW_ID and --agent PATH")

        if not sys.stdin.isatty():
            parser.error("Live approval requires an interactive terminal")

        def capture(name):
            if args.live not in windows():
                raise ValueError("Select a visible NoCouch window")
            path = folder / (name + ".png")
            subprocess.run(["/usr/sbin/screencapture", "-x", "-o", f"-l{args.live}",
                            str(path)], check=True, timeout=5)
            if not path.stat().st_size:
                raise ValueError("Empty capture")
            return str(path)

        def agent(**request):
            reply = subprocess.run([str(args.agent.resolve(strict=True))],
                                   input=json.dumps(request), text=True, check=True,
                                   stdout=subprocess.PIPE, timeout=30)
            return json.loads(reply.stdout)

        def approve(context, name):
            approved = input(f"Check single-player gameplay now. {context}: {name}. "
                         "Type yes to send once: ") == "yes"
            return approved and args.live in windows()

        notes = Path.home() / ".nocouch-example" / "history.json"
        print(step(capture, agent, control, approve, notes))


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        if error.cmd[0] == CTL and error.stdout:
            sys.stderr.buffer.write(error.stdout)
        raise SystemExit(error.returncode)
