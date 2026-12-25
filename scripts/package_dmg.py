"""Package an already signed VoiceDirect.app without changing its contents."""
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias

ROOT = Path(__file__).resolve().parents[1]
NAME = "VoiceDirect-Apple-Silicon.dmg"
POSITIONS = {"VoiceDirect.app": (152, 190), "Applications": (448, 190)}


def run(*args):
    subprocess.run(args, check=True)


@contextmanager
def mount(image, *, writable=False):
    mode = "-readwrite" if writable else "-readonly"
    output = subprocess.check_output([
        "hdiutil", "attach", "-plist", "-nobrowse", "-noautoopen", mode, image,
    ])
    devices = plistlib.loads(output)["system-entities"]
    disk = next(item["dev-entry"] for item in devices if "dev-entry" in item)
    try:
        volumes = [Path(item["mount-point"]) for item in devices if "mount-point" in item]
        if len(volumes) != 1 or not volumes[0].is_mount():
            raise RuntimeError("Expected a single mounted disk image")
        yield volumes[0]
    finally:
        for delay in (0, 1, 2):
            time.sleep(delay)
            if subprocess.run(["hdiutil", "detach", disk]).returncode == 0:
                break
        else:
            raise RuntimeError(f"Could not detach {disk}")


def layout(volume, background):
    picture = volume / ".background.tiff"
    shutil.copyfile(background, picture)
    with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
        store["."]["vSrn"] = ("long", 1)
        store["."]["icvl"] = ("type", b"icnv")
        store["."]["bwsp"] = {
            "WindowBounds": "{{180, 150}, {600, 332}}",
            "ShowToolbar": False, "ShowStatusBar": False, "ShowPathbar": False,
            "ShowSidebar": False, "ShowTabView": False, "ContainerShowSidebar": False,
            "PreviewPaneVisibility": False,
        }
        store["."]["icvp"] = {
            "viewOptionsVersion": 1, "arrangeBy": "none", "showItemInfo": False,
            "iconSize": 112.0, "textSize": 14.0, "labelOnBottom": True,
            "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
            "scrollPositionX": 0.0, "scrollPositionY": 0.0,
            "backgroundType": 2, "showIconPreview": True,
            "backgroundImageAlias": Alias.for_file(str(picture)).to_bytes(),
        }
        for name, point in POSITIONS.items():
            store[name]["Iloc"] = point


def verify(image, app):
    run("hdiutil", "verify", image)
    with mount(image) as volume:
        if os.readlink(volume / "Applications") != "/Applications":
            raise RuntimeError("Incorrect Applications shortcut")
        if {p.name for p in volume.iterdir() if not p.name.startswith(".")} != set(POSITIONS):
            raise RuntimeError("Unexpected items in the installer")
        with DSStore.open(str(volume / ".DS_Store"), "r") as store:
            for name, point in POSITIONS.items():
                if tuple(store[name]["Iloc"]) != point:
                    raise RuntimeError(f"Incorrect Finder position for {name}")
            if not store["."]["icvp"]["backgroundImageAlias"]:
                raise RuntimeError("Missing background")
        run("diff", "-qr", app, volume / app.name)
        run("codesign", "--verify", "--deep", "--strict", volume / app.name)


def package(app, stage):
    if app.name != "VoiceDirect.app" or not app.is_dir() or app.is_symlink():
        raise ValueError("Pass the path to the built VoiceDirect.app")
    run("codesign", "--verify", "--deep", "--strict", app)
    run("swift", ROOT / "scripts/InstallerBackground.swift", stage)
    picture = stage / "Installer.tiff"
    run("tiffutil", "-cathidpicheck", stage / "Installer.png", stage / "Installer@2x.png",
        "-out", picture)
    raw = stage / "staging.dmg"
    run("hdiutil", "create", "-size", "40m", "-fs", "HFS+", "-volname", "VoiceDirect",
        raw)
    with mount(raw, writable=True) as volume:
        run("ditto", "--norsrc", app, volume / app.name)
        (volume / "Applications").symlink_to("/Applications")
        shutil.copyfile(app / "Contents/Resources/VoiceDirect.icns", volume / ".VolumeIcon.icns")
        run("SetFile", "-a", "C", volume)
        layout(volume, picture)
    image = stage / NAME
    run("hdiutil", "convert", raw, "-format", "UDZO", "-imagekey", "zlib-level=9", "-o", image)
    verify(image, app)
    digest = hashlib.sha256(image.read_bytes()).hexdigest()
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    image.replace(dist / NAME)
    (dist / "SHA256SUMS").write_text(f"{digest}  {NAME}\n")
    print(f"Verified {dist / NAME}  {digest}")


if __name__ == "__main__":
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build") as temp:
        package(Path(sys.argv[1]).absolute(), Path(temp))
