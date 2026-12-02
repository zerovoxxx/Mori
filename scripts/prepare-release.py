#!/usr/bin/env python3
"""Prepare an isolated release copy; never rewrite the development sources.

This is reversible obfuscation, not encryption. Only locally declared type names
are changed; property names, CodingKeys, enum raw values and external APIs stay
intact. String interpolation expressions are scanned recursively. Multiline
literal bodies are preserved, including the embedded WebKit JavaScript.
"""

import hashlib
import json
from pathlib import Path
import re
import shutil
import sys


SENSITIVE = re.compile(
    r"claude|anthropic|guardian|guarded|account|守护|保护|急停|锁定|出口|代理|门禁|受限",
    re.IGNORECASE,
)
TYPE_PREFIXES = (
    "Mori", "Process", "Proxy", "Probe", "Network", "SystemProxy",
    "Audit", "Gate", "Host", "STUN", "IPIntelligence",
    "OfflineCN", "Restricted", "BrowserRender", "EnvironmentGate",
    "ExitHistory", "DNSLeak", "EgressConsistency", "DiagnosticsExporter",
    "NetCoffee", "CustomHTTPS", "IP2Proxy", "ASNFallback",
    "PhysicalNIC", "RawPhysicalNIC", "Check", "Ecosystem",
)
TYPE_NAMES = {
    "Command", "CommandResult", "CommandCancellation", "IPAddress", "Decision",
    "LocalHealth", "LocalInspector", "ExitObservation", "ExitHealth", "ExitInspector",
    "InstallationDiscovery", "StateStore", "ProtectionState",
    "StopReport", "CLIEntry", "MenuContents", "MainWindowReopenHandler",
}
IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z_0-9]*")


class Rewriter:
    table_name = "_v7a93d1"

    def __init__(self, types):
        self.types = types
        self.values = {}
        self.protected_literals = 0

    @staticmethod
    def comment_end(source, index):
        if source.startswith("//", index):
            end = source.find("\n", index)
            return len(source) if end == -1 else end
        if source.startswith("/*", index):
            depth = 1
            index += 2
            while index < len(source):
                if source.startswith("/*", index):
                    depth += 1
                    index += 2
                elif source.startswith("*/", index):
                    depth -= 1
                    index += 2
                    if depth == 0:
                        return index
                else:
                    index += 1
            raise ValueError("Unterminated Swift block comment")
        return None

    @staticmethod
    def literal_start(source, index):
        quote = index
        while quote < len(source) and source[quote] == "#":
            quote += 1
        if quote >= len(source) or source[quote] != '"':
            return None
        width = 3 if source.startswith('"""', quote) else 1
        return quote - index, width, quote + width

    def expression_end(self, source, index):
        depth = 1
        while index < len(source):
            comment = self.comment_end(source, index)
            if comment is not None:
                index = comment
                continue
            if self.literal_start(source, index):
                index, _, _ = self.literal(source, index)
                continue
            if source[index] == "(":
                depth += 1
            elif source[index] == ")":
                depth -= 1
                if depth == 0:
                    return index
            index += 1
        raise ValueError("Unterminated Swift string interpolation")

    def literal(self, source, index):
        hashes, width, body = self.literal_start(source, index)
        suffix = '"' * width + "#" * hashes
        escape = "\\" + "#" * hashes
        parts = []
        cursor = start = body
        while cursor < len(source):
            if source.startswith(suffix, cursor):
                parts.append((False, source[start:cursor]))
                return cursor + len(suffix), (hashes, width), parts
            if source.startswith(escape, cursor):
                following = cursor + len(escape)
                if source.startswith("(", following):
                    parts.append((False, source[start:cursor]))
                    end = self.expression_end(source, following + 1)
                    parts.append((True, source[following + 1:end]))
                    start = cursor = end + 1
                    continue
                cursor = following + 1
            else:
                cursor += 1
        raise ValueError("Unterminated Swift string literal")

    @staticmethod
    def decode(fragment, hashes):
        escape = "\\" + "#" * hashes
        escapes = {"0": "\0", "n": "\n", "r": "\r", "t": "\t", '"': '"', "'": "'", "\\": "\\"}
        output = []
        index = 0
        while index < len(fragment):
            if not fragment.startswith(escape, index):
                output.append(fragment[index])
                index += 1
                continue
            index += len(escape)
            char = fragment[index]
            if char in escapes:
                output.append(escapes[char])
                index += 1
            elif fragment.startswith("u{", index):
                end = fragment.index("}", index + 2)
                output.append(chr(int(fragment[index + 2:end], 16)))
                index = end + 1
            else:
                raise ValueError(f"Unsupported Swift escape: {char!r}")
        return "".join(output)

    def reference(self, value):
        digest = hashlib.sha256(value.encode()).hexdigest()
        identifier = "s" + digest[:16]
        if identifier in self.values and self.values[identifier] != value:
            raise ValueError("String identifier collision")
        self.values[identifier] = value
        return f"{self.table_name}.{identifier}"

    def rewrite(self, source):
        output = []
        index = 0
        while index < len(source):
            end = self.comment_end(source, index)
            if end is not None:
                output.append(source[index:end])
                index = end
                continue
            if self.literal_start(source, index):
                end, (hashes, width), parts = self.literal(source, index)
                prefix = source[source.rfind("\n", 0, index) + 1:index]
                raw_value = re.search(r"\bcase\s+\w+\s*=\s*$", prefix) is not None
                protect = width == 1 and not raw_value and any(
                    SENSITIVE.search(text) for expression, text in parts if not expression
                )
                if protect:
                    # Keep a string literal in place, preserving contextual SwiftUI
                    # interpolation overloads and each original expression verbatim.
                    fragments = []
                    for expression, text in parts:
                        if expression:
                            fragments.append("\\(" + self.rewrite(text) + ")")
                        elif text:
                            fragments.append("\\(" + self.reference(self.decode(text, hashes)) + ")")
                    output.append('"' + "".join(fragments) + '"')
                    self.protected_literals += 1
                else:
                    opening = "#" * hashes + '"' * width
                    closing = '"' * width + "#" * hashes
                    content = "".join(
                        "\\" + "#" * hashes + "(" + self.rewrite(text) + ")" if expression else text
                        for expression, text in parts
                    )
                    output.append(opening + content + closing)
                index = end
                continue
            token = IDENTIFIER.match(source, index)
            if token:
                name = token.group()
                # A SwiftUI app type can share its spelling with the module.
                # Module imports must retain their SwiftPM target names.
                prefix = source[source.rfind("\n", 0, index) + 1:index]
                imported_module = re.search(r"\bimport\s+$", prefix) is not None
                output.append(name if imported_module else self.types.get(name, name))
                index = token.end()
            else:
                output.append(source[index])
                index += 1
        return "".join(output)

    def table_source(self):
        lines = [
            "// Generated for the isolated release copy only.",
            f"public enum {self.table_name} {{",
            "    @inline(never)",
            "    private static func t(_ bytes: [UInt8], _ key: UInt8) -> String {",
            "        let decoded = bytes.enumerated().map { index, byte in",
            "            byte ^ (key &+ UInt8(truncatingIfNeeded: index &* 17))",
            "        }",
            "        return String(decoding: decoded, as: UTF8.self)",
            "    }",
        ]
        for name, value in sorted(self.values.items()):
            key = hashlib.sha256(value.encode()).digest()[0] or 91
            encoded = [byte ^ ((key + index * 17) & 255) for index, byte in enumerate(value.encode())]
            lines.append(f"    public static let {name} = t({encoded}, {key})")
        return "\n".join(lines + ["}", ""])


def prepare(project, destination):
    project, destination = project.resolve(), destination.resolve()
    if project / ".build" not in destination.parents:
        raise ValueError("Release copies must live inside the project's .build directory")
    destination.mkdir(parents=True, exist_ok=True)
    if any(destination.iterdir()):
        raise ValueError("Release destination must be empty")
    production = sorted((project / "Sources").rglob("*.swift"))
    declarations = set()
    for file in production:
        declarations.update(re.findall(r"\b(?:class|struct|enum|actor)\s+(\w+)", file.read_text()))
    names = sorted(name for name in declarations if name in TYPE_NAMES or name.startswith(TYPE_PREFIXES))
    types = {name: "_t" + hashlib.sha256(name.encode()).hexdigest()[:12] for name in names}
    rewriter = Rewriter(types)
    shutil.copy2(project / "Package.swift", destination / "Package.swift")
    for directory in ["Sources", "Tests"]:
        shutil.copytree(project / directory, destination / directory)
        for file in sorted((destination / directory).rglob("*.swift")):
            file.write_text(rewriter.rewrite(file.read_text()))
    (destination / "Sources/MoriCore/ReleaseValues.swift").write_text(rewriter.table_source())
    manifest = {
        "format": 1,
        "types": types,
        "protected_literals": rewriter.protected_literals,
        "unique_fragments": len(rewriter.values),
        "preserved": ["property names", "CodingKeys", "enum raw values", "multiline literal bodies"],
    }
    (destination / "release-protection.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(f"Prepared release: {len(types)} type names, {rewriter.protected_literals} literals, {len(rewriter.values)} fragments")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: prepare-release.py PROJECT_DIR EMPTY_DIRECTORY_INSIDE_BUILD")
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))
