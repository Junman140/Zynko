#!/usr/bin/env python3
"""Reject swallowed Dart failures and console output in production sources."""

from __future__ import annotations

import re
import sys
from pathlib import Path


TOKEN = re.compile(
    r"//[^\n]*|/\*.*?\*/|(?:r|R)?'''[\s\S]*?'''|(?:r|R)?\"\"\"[\s\S]*?\"\"\"|"
    r"(?:r|R)?'(?:\\.|[^'\\])*'|(?:r|R)?\"(?:\\.|[^\"\\])*\"|"
    r"[A-Za-z_$][\w$]*|[{}()]",
    re.DOTALL,
)


def tokens(source: str) -> list[str]:
    return [
        match.group(0)
        for match in TOKEN.finditer(source)
        if not match.group(0).startswith(("//", "/*", "'", '"', "r'", 'r"', "R'", 'R"'))
    ]


def violations(path: Path) -> list[str]:
    source = path.read_text(encoding="utf-8")
    words = tokens(source)
    found: list[str] = []
    for index, word in enumerate(words):
        if word != "catch":
            if word in {"print", "debugPrint"} and index + 1 < len(words) and words[index + 1] == "(":
                found.append(f"{path}: console output via {word}()")
            continue

        cursor = index + 1
        if cursor < len(words) and words[cursor] == "(":
            depth = 1
            cursor += 1
            parameters: list[str] = []
            while cursor < len(words) and depth:
                token = words[cursor]
                if token == "(":
                    depth += 1
                elif token == ")":
                    depth -= 1
                if depth:
                    parameters.append(token)
                cursor += 1
            if parameters == ["_"]:
                found.append(f"{path}: swallowed catch (_) block")

        if cursor + 1 < len(words) and words[cursor] == "{" and words[cursor + 1] == "}":
            found.append(f"{path}: empty catch block")
    return found


def main(arguments: list[str]) -> int:
    if not arguments:
        print("usage: check_dart_error_handling.py <source-root>...", file=sys.stderr)
        return 2

    files = sorted(
        file
        for root in map(Path, arguments)
        for file in root.rglob("*.dart")
        if "build" not in file.parts
    )
    found = [issue for file in files for issue in violations(file)]
    if found:
        print("Dart error-handling gate failed:", file=sys.stderr)
        print("\n".join(found), file=sys.stderr)
        return 1
    print(f"Dart error-handling gate passed ({len(files)} production files checked).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
