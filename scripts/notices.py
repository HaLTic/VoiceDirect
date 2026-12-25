"""Collect license texts for the locked macOS build, including build dependencies."""
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TARGET = "aarch64-apple-darwin"


def main():
    metadata = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--locked", "--offline", "--format-version", "1",
         "--filter-platform", TARGET],
        cwd=ROOT / "agent",
    ))
    print("VoiceDirect • Third-party notices")
    for name, url, filename in [
        ("Mitmproxy Redirector 0.12.16", "https://github.com/mitmproxy/mitmproxy_rs", "mitm-license"),
        ("SwiftProtobuf", "https://github.com/apple/swift-protobuf", "swift-protobuf-license"),
    ]:
        print(f"\n{name}\n{url}\n")
        print((ROOT / "licenses" / filename).read_text())
    for package in sorted(metadata["packages"], key=lambda p: (p["name"], p["version"])):
        if package["source"] is None:
            continue
        crate = Path(package["manifest_path"]).parent
        notices = sorted(f for f in crate.glob("LICENSE*") if f.is_file())
        if not notices:
            raise SystemExit(f"Missing license for {package['name']}")
        print(f"\n{package['name']} {package['version']}")
        for path in notices:
            print(path.read_text())


if __name__ == "__main__":
    main()
