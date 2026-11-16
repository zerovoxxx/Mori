#!/usr/bin/env python3
"""Check the shipped identity and selected static disclosures, without launching it."""

from pathlib import Path
import plistlib
import subprocess
import sys


def verify(app):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    expected = {
        "CFBundleName": "Mori", "CFBundleDisplayName": "Mori",
        "CFBundleIdentifier": "dev.local.mori", "CFBundleExecutable": "Mori",
    }
    for key, value in expected.items():
        if info.get(key) != value:
            raise ValueError(f"Unexpected {key}")
    executable = app / "Contents/MacOS/Mori"
    binary = executable.read_bytes()
    markers = [
        b"AccountGuardian", b"Account Guardian", b"AgentAccountGuardian",
        b"agent-account-guardian", b"GuardianCore", b"GuardianApp",
        b"com.anthropic.claudefordesktop", b"@anthropic-ai/claude-code",
        b"https://claude.ai/", b"https://www.anthropic.com/",
        b"--guarded-cli", b"Launch Claude Code.command",
        str(Path(__file__).resolve().parent.parent).encode(),
    ]
    found = [marker.decode() for marker in markers if marker in binary]
    if found:
        raise ValueError("Release contains unprotected markers: " + ", ".join(found))
    if any(app.rglob("*.swift")) or any(app.rglob("*.dSYM")) or any(app.rglob("release-protection.json")):
        raise ValueError("Release contains development artifacts")
    signature = subprocess.run(["codesign", "-d", "--verbose=4", str(app)], capture_output=True, text=True, check=True)
    if "runtime" not in signature.stderr:
        raise ValueError("Hardened Runtime is not enabled")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    print("Release checks passed: Mori identity, selected static markers, runtime signature, package contents")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: verify-release.py MORI_APP")
    verify(Path(sys.argv[1]))
