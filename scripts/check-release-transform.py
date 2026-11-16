#!/usr/bin/env python3
"""Compile and run the same Swift fixture before/after release rewriting."""

import importlib.util
from pathlib import Path
import subprocess
import tempfile


root = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("prepare_release", root / "scripts/prepare-release.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
fixture = r'''
import Foundation

/* outer "Claude" /* nested "Claude" */ still a comment */
struct MoriFixture: Codable {
    let title: String
    let cliExecutablePath: String
}
enum FixtureRaw: String { case target = "claude" }
let target = "Claude"
let legacyFlag = "--guarded-cli"
print(legacyFlag)
let value = MoriFixture(title: "Claude \"quoted\" \\ \t\n\r\0 \u{1F680}", cliExecutablePath: "/a path/claude")
print(value.title.data(using: .utf8)!.base64EncodedString())
print("Claude \(value.title) \(MoriFixture(title: "Claude \(target)", cliExecutablePath: "claude").title)")
print(#"Claude raw \n \#u{1F680} \#(value.cliExecutablePath)"#)
print("""
    Claude multiline
      \(MoriFixture(title: "Claude nested", cliExecutablePath: "claude").title)
    """)
print(FixtureRaw.target.rawValue)
switch target {
case "Claude": print("matched Claude")
default: print("unexpected")
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
print(String(decoding: try encoder.encode(value), as: UTF8.self))
'''

with tempfile.TemporaryDirectory(prefix="mori-transform-") as temporary:
    directory = Path(temporary)
    original = directory / "original.swift"
    original.write_text(fixture)
    rewritten = directory / "protected.swift"
    rewriter = module.Rewriter({"MoriFixture": "_tFixture"})
    protected = rewriter.rewrite(fixture)
    rewritten.write_text(rewriter.table_source() + protected)
    results = []
    for source in [original, rewritten]:
        executable = source.with_suffix("")
        subprocess.run(["swiftc", str(source), "-o", str(executable)], check=True)
        results.append(subprocess.check_output([str(executable)]))
    if results[0] != results[1]:
        raise SystemExit("Release rewriting changed Swift output or serialized data")
    if '"Claude nested"' in protected or 'struct MoriFixture' in protected or '"--guarded-cli"' in protected:
        raise SystemExit("Expected fixture markers were not rewritten")
    print("Release transform checks passed: escapes, Unicode, interpolation, raw values, multiline strings, Codable")
