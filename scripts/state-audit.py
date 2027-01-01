#!/usr/bin/env python3
"""Deterministic state-hygiene audit for WhyText.

Catches mechanical patterns that re-introduce implicit state machines or
uncancellable side effects across `Sources/WhyText` and `Sources/WhyTextCore`:
  1. Fire-and-forget `DispatchQueue.main.asyncAfter` closures without `execute:`.
  2. `didSet` property observers without a non-empty `// DidSet: <reason>` comment.

Run from the repo root:  python3 scripts/state-audit.py
Exit code is the number of violations (0 = clean).
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCAN_DIRS = [ROOT / "Sources/WhyText", ROOT / "Sources/WhyTextCore"]

ASYNC_AFTER_RE = re.compile(r"\.asyncAfter\s*\(")
DID_SET_RE = re.compile(r"\bdidSet\b")
DID_SET_REASON_RE = re.compile(r"//\s*DidSet:\s*\S")
STRING_LITERAL_RE = re.compile(r'"(?:\\.|[^"\\])*"')


def strip_line_comment(line: str) -> str:
    """Removes a trailing `//` comment outside string literals."""
    in_string = False
    i = 0
    while i < len(line):
        ch = line[i]
        if ch == "\\" and in_string:
            i += 2
            continue
        if ch == '"':
            in_string = not in_string
        elif ch == "/" and not in_string and i + 1 < len(line) and line[i + 1] == "/":
            return line[:i]
        i += 1
    return line


def balanced_call_text(lines: list[str], start_idx: int, col_start: int) -> str:
    """Returns text from the opening `(` of a call through its matching `)`."""
    depth = 0
    started = False
    parts: list[str] = []
    for idx in range(start_idx, len(lines)):
        raw = strip_line_comment(lines[idx])
        segment = raw[col_start:] if idx == start_idx else raw
        for ch in segment:
            if ch == "(":
                depth += 1
                started = True
            elif ch == ")":
                depth -= 1
            parts.append(ch)
            if started and depth == 0:
                return "".join(parts)
        parts.append(" ")
    return "".join(parts)


def main() -> int:
    violations: list[str] = []

    paths = sorted(p for d in SCAN_DIRS if d.exists() for p in d.rglob("*.swift"))
    for path in paths:
        rel = path.relative_to(ROOT)
        lines = path.read_text(encoding="utf-8").splitlines()
        in_block_comment = False

        for i, line in enumerate(lines, 1):
            stripped = line.lstrip()
            if in_block_comment:
                if "*/" in line:
                    in_block_comment = False
                continue
            if stripped.startswith("/*"):
                if "*/" not in stripped:
                    in_block_comment = True
                continue
            if stripped.startswith("//"):
                continue

            code = STRING_LITERAL_RE.sub('""', strip_line_comment(line))

            for match in ASYNC_AFTER_RE.finditer(code):
                call_text = balanced_call_text(lines, i - 1, match.start())
                if "execute:" not in call_text:
                    violations.append(
                        f"  ! {rel}:{i}  uncancellable asyncAfter closure "
                        "(use `Task` + cancellation or `DispatchWorkItem` with `execute:`)"
                    )

            if DID_SET_RE.search(code):
                prev_comments = [
                    lines[j].lstrip()
                    for j in range(max(0, i - 3), i)
                    if lines[j].lstrip().startswith("//")
                ]
                if not any(DID_SET_REASON_RE.search(c) for c in prev_comments):
                    violations.append(
                        f"  ! {rel}:{i}  `didSet` without `// DidSet: <reason>` "
                        "(prefer derived computed state or explicit transition methods)"
                    )

    if violations:
        print("# WhyText state audit\n")
        for v in violations:
            print(v)
        print(f"\nHard violations: {len(violations)}")
        return min(len(violations), 255)

    print("State audit: OK (0 hard violations)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
