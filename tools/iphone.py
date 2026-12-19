"""Build and launch Resonance on one trusted USB iPhone. Use --watch for reconnects."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOCAL = Path.home() / "Library/Application Support/ResonanceDevice"
SETTINGS = LOCAL / "phone.json"
PROJECT = ROOT / "Resonance.xcodeproj"
os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")


def output(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True, stderr=subprocess.PIPE).strip()


def usb_phones(devices):
    phones = []
    for device in devices:
        hardware = device["hardwareProperties"]
        connection = device["connectionProperties"]
        if (hardware.get("deviceType") == "iPhone" and hardware.get("reality") == "physical"
                and connection.get("transportType") == "wired"):
            phones.append(device)
    return phones


def phones_now():
    data = output("xcrun", "devicectl", "list", "devices", "--quiet", "--json-output", "-")
    return usb_phones(json.loads(data)["result"]["devices"])


def signing():
    identities = output("security", "find-identity", "-v", "-p", "codesigning")
    settings = json.loads(output("xcodebuild", "-project", str(PROJECT), "-scheme", "Resonance",
                                 "-destination", "generic/platform=iOS", "-showBuildSettings", "-json"))
    for target in settings:
        if target["target"] == "Resonance":
            team = target["buildSettings"].get("DEVELOPMENT_TEAM")
            if team and "Apple Development:" in identities:
                return team, target["buildSettings"]["PRODUCT_BUNDLE_IDENTIFIER"]
    raise RuntimeError("In Xcode sign in, select Resonance → Signing & Capabilities → Team, "
                       "then run on the iPhone once.")


def save(settings):
    LOCAL.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = SETTINGS.with_suffix(".tmp")
    temporary.write_text(json.dumps(settings))
    temporary.replace(SETTINGS)


def deploy(phone, settings):
    if phone["connectionProperties"].get("pairingState") != "paired":
        raise RuntimeError("Unlock the iPhone and trust this Mac.")
    if phone["deviceProperties"].get("developerModeStatus") == "disabled":
        raise RuntimeError("Enable Developer Mode in iPhone Settings → Privacy & Security.")
    if output("git", "status", "--porcelain"):
        raise RuntimeError("Waiting for a clean, committed checkout.")
    revision = output("git", "rev-parse", "HEAD")
    if not PROJECT.exists():
        subprocess.run(["xcodegen", "generate"], cwd=ROOT, check=True)
    if settings.get("team"):
        team, bundle = settings["team"], settings["bundle"]
    else:
        team, bundle = signing()
    udid = phone["hardwareProperties"]["udid"]
    device = phone["identifier"]
    if settings.get("revision") == revision and time.time() - settings["installed"] < 6 * 86400:
        print("Current build already installed.", flush=True)
    else:
        processes = json.loads(output("xcrun", "devicectl", "device", "info", "processes",
                                      "--device", device, "--quiet", "--json-output", "-"))
        if any("Resonance.app/Resonance" in str(p) for p in processes["result"]["runningProcesses"]):
            raise RuntimeError("Finish any recording and close Resonance before updating.")
        print("Building the committed iPhone app…", flush=True)
        output("xcodebuild", "-project", str(PROJECT), "-scheme", "Resonance", "-configuration",
               "Debug", "-destination", "platform=iOS,id=" + udid, "-derivedDataPath", str(LOCAL / "Build"),
               "-allowProvisioningUpdates", "DEVELOPMENT_TEAM=" + team, "CODE_SIGN_STYLE=Automatic",
               "PRODUCT_BUNDLE_IDENTIFIER=" + bundle, "build")
        if output("git", "status", "--porcelain") or output("git", "rev-parse", "HEAD") != revision:
            raise RuntimeError("Checkout changed during build. Retry when clean.")
        app = LOCAL / "Build/Build/Products/Debug-iphoneos/Resonance.app"
        output("xcrun", "devicectl", "device", "install", "app", "--device", device, str(app))
        settings.update(phone=udid, team=team, bundle=bundle, revision=revision, installed=time.time())
        save(settings)
    output("xcrun", "devicectl", "device", "process", "launch", "--device", device, bundle)
    print("Resonance opened.", flush=True)


def stream_status(phone, settings):
    if phone["hardwareProperties"]["udid"] != settings.get("phone"):
        raise RuntimeError("Connect the iPhone used for installation.")
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "check.json"
        try:
            output("xcrun", "devicectl", "device", "copy", "from", "--device", phone["identifier"],
                   "--domain-type", "appDataContainer", "--domain-identifier", settings["bundle"],
                   "--source", "Library/Caches/resonance-check.json", "--destination", str(path))
            status = json.loads(path.read_text())
        except (subprocess.CalledProcessError, OSError, ValueError):
            raise RuntimeError("Unlock the phone and enable USB test status in Live stream check. Wait five seconds.")
    if abs(time.time() - status["updated"]) > 15:
        raise RuntimeError("Stale status. Check recording and USB test status on the phone.")
    for key, label in [("rrActive", "Recent RR"), ("motionActive", "Recent motion"),
                       ("chunksWritten", "Saved a chunk"), ("rrPause", "RR pause detected"),
                       ("motionPause", "Motion pause detected")]:
        print(label, "yes" if status[key] is True else "no")
    if "savedSteps" in status:
        steps = ("upright", "back", "left")
        saved = status["savedSteps"]
        states = {"noMotion": "waiting for motion", "collecting": "collecting five seconds",
                  "moving": "unsteady signal", "overlap": "angle conflicts with a saved axis",
                  "ready": "ready to capture", "complete": "complete"}
        print("Saved steps:", ", ".join(steps[:saved]) or "none")
        print("Calibration:", states[status["readiness"]])
        if "collected" in status:
            reasons = {"start": "start", "nextPose": "next pose", "arrivalGap": "delivery gap",
                       "sourceGap": "sensor timing gap", "disconnect": "disconnect", "invalidFrame": "invalid frame"}
            print("Calibration samples:", int(status["collected"]), "of 125")
            print("Last buffer reset:", reasons.get(status.get("bufferReset"), "unknown"))
        print("Stable motion window:", "yes" if status["stable"] else "no")
        if saved < len(steps):
            print("Next step:", steps[saved])
        if status.get("lastRejection"):
            print("Last unsuccessful capture:", states[status["lastRejection"]])
        print("Unsuccessful attempts since reset:", int(status["rejectedAttempts"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    options = parser.add_mutually_exclusive_group()
    options.add_argument("--watch", action="store_true", help="Wait for USB connections until Ctrl-C")
    options.add_argument("--streams", action="store_true", help="Read opt-in USB status only")
    options.add_argument("--check", action="store_true", help="Check prerequisites without installing")
    args = parser.parse_args()
    os.umask(0o077)
    settings = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    if args.check:
        print("USB iPhones:", len(phones_now()))
        print("Xcode project:", "ready" if PROJECT.exists() else "needs generation")
        print("Signing:", "identity found" if "Apple Development:" in output(
            "security", "find-identity", "-v", "-p", "codesigning") else "set up in Xcode")
        return 0
    if args.watch and not settings.get("phone"):
        print("Run once with your chosen iPhone connected before enabling watch mode.")
        return 1
    handled = False
    previous = None
    while True:
        try:
            phones = phones_now()
            if settings.get("phone"):
                phones = [p for p in phones if p["hardwareProperties"]["udid"] == settings["phone"]]
            if len(phones) != 1:
                handled = False
                raise RuntimeError("Connect only the intended unlocked iPhone by USB.")
            if args.streams:
                stream_status(phones[0], settings)
                return 0
            if not handled:
                deploy(phones[0], settings)
                handled = True
                previous = None
            if not args.watch:
                return 0
        except (RuntimeError, subprocess.CalledProcessError, KeyError, ValueError) as exc:
            message = str(exc) if isinstance(exc, RuntimeError) else "Device or build step failed. Check signing and device readiness in Xcode."
            if message != previous:
                print(message, flush=True)
                previous = message
            if not args.watch:
                return 1
            if isinstance(exc, subprocess.CalledProcessError):
                handled = True
                print("Reconnect to retry.", flush=True)
        time.sleep(5)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        pass
