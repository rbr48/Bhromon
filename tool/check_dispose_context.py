#!/usr/bin/env python3
"""Fails when a State's dispose() looks something up through its BuildContext.

By the time dispose() runs, Flutter has already unmounted the element, so a lookup
such as context.read<AuthCubit>() throws "Null check operator used on a null value"
from Provider._inheritedElementOf in a release build. The rest of dispose() then
never runs, so timers, listeners and controllers are left behind.

The check looks at each dispose() body, and at each method of the same file that
dispose() calls directly. Read what dispose() needs in initState and keep it in a
field instead.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

LOOKUP = re.compile(
    r"\bcontext\s*\.\s*(read|watch|select|dependOnInheritedWidgetOfExactType|"
    r"getElementForInheritedWidgetOfExactType|findAncestor\w*|getInheritedWidgetOfExactType)\b"
    r"|\b\w+\.of(?:<[^>]*>)?\(\s*context\b"
    r"|\b\w+\.maybeOf(?:<[^>]*>)?\(\s*context\b"
)
METHOD = re.compile(r"^\s*(?:[\w<>?,\s]+\s)?(_?\w+)\s*\([^;{]*\)\s*(?:async\s*)?\{", re.M)


def _body(text: str, open_brace: int) -> str:
    depth = 0
    for i in range(open_brace, len(text)):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[open_brace : i + 1]
    return text[open_brace:]


def _strip_comments(text: str) -> str:
    return re.sub(r"//[^\n]*", "", text)


def check(path: Path) -> list[str]:
    text = _strip_comments(path.read_text(encoding="utf-8"))
    if "void dispose()" not in text:
        return []
    methods: dict[str, str] = {}
    for m in METHOD.finditer(text):
        methods.setdefault(m.group(1), _body(text, m.end() - 1))
    problems = []
    for m in re.finditer(r"void\s+dispose\s*\(\s*\)\s*\{", text):
        body = _body(text, m.end() - 1)
        line = text.count("\n", 0, m.start()) + 1
        if LOOKUP.search(body):
            problems.append(f"{path}:{line}: dispose() looks up through context")
        for name, helper in methods.items():
            if name == "dispose" or not LOOKUP.search(helper):
                continue
            if re.search(rf"(?<![\w.]){re.escape(name)}\s*\(", body):
                problems.append(
                    f"{path}:{line}: dispose() calls {name}(), which looks up through context"
                )
    return problems


def main(argv: list[str]) -> int:
    root = Path(argv[1]) if len(argv) > 1 else Path(__file__).resolve().parent.parent / "lib"
    problems = [p for f in sorted(root.rglob("*.dart")) for p in check(f)]
    if problems:
        print("Context lookups during dispose():")
        print("\n".join(problems))
        return 1
    print("No context lookups during dispose() in lib/.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
