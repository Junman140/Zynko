#!/usr/bin/env python3
"""Reject empty native catch blocks and explicitly discarded Kotlin exceptions."""

from __future__ import annotations

import re
import sys
from pathlib import Path


CATCH_HEADER = re.compile(r"\bcatch\b([^{}]*)\{")


def mask_comments_and_strings(source: str) -> str:
    """Preserve code positions while blanking comments and quoted string contents."""
    chars = list(source)
    index = 0
    while index < len(source):
        if source.startswith("//", index):
            end = source.find("\n", index)
            end = len(source) if end < 0 else end
            for position in range(index, end):
                chars[position] = " "
            index = end
            continue
        if source.startswith("/*", index):
            depth = 1
            end = index + 2
            while end < len(source) and depth:
                if source.startswith("/*", end):
                    depth += 1
                    end += 2
                elif source.startswith("*/", end):
                    depth -= 1
                    end += 2
                else:
                    end += 1
            for position in range(index, end):
                if chars[position] != "\n":
                    chars[position] = " "
            index = end
            continue
        if source[index] in {'"', "'"}:
            quote = source[index]
            triple = quote == '"' and source.startswith('"""', index)
            delimiter = '"""' if triple else quote
            end = index + len(delimiter)
            while end < len(source):
                if source.startswith(delimiter, end):
                    end += len(delimiter)
                    break
                if not triple and source[end] == "\\":
                    end += 2
                else:
                    end += 1
            for position in range(index, min(end, len(source))):
                if chars[position] != "\n":
                    chars[position] = " "
            index = end
            continue
        index += 1
    return "".join(chars)


def violations_in_source(source: str, display_path: str) -> list[str]:
    code = mask_comments_and_strings(source)
    found: list[str] = []
    for match in CATCH_HEADER.finditer(code):
        opening = match.end() - 1
        depth = 1
        cursor = opening + 1
        while cursor < len(code) and depth:
            if code[cursor] == "{":
                depth += 1
            elif code[cursor] == "}":
                depth -= 1
            cursor += 1
        body = code[opening + 1 : cursor - 1]
        line = code.count("\n", 0, match.start()) + 1
        if not body.strip():
            found.append(f"{display_path}:{line}: empty catch block")
        if re.search(r"\(\s*_\s*:", match.group(1)):
            found.append(f"{display_path}:{line}: Kotlin catch discards the exception")
    return found


def scan_roots(roots: list[Path]) -> list[str]:
    files = sorted(
        file
        for root in roots
        for pattern in ("*.kt", "*.swift")
        for file in root.rglob(pattern)
        if "build" not in file.parts
    )
    return [
        violation
        for file in files
        for violation in violations_in_source(file.read_text(encoding="utf-8"), str(file))
    ]


def main(arguments: list[str]) -> int:
    if not arguments:
        print("usage: check_native_error_handling.py <source-root>...", file=sys.stderr)
        return 2
    found = scan_roots(list(map(Path, arguments)))
    if found:
        print("Native error-handling gate failed:", file=sys.stderr)
        print("\n".join(found), file=sys.stderr)
        return 1
    print("Native error-handling gate passed (no empty or discarded catches).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
