#!/usr/bin/env python3
"""P90 - repair mixed tab/space indentation in GDScript (.gd) files.

What it does
------------
* Walks the project (or a path you give it), finds .gd files whose leading
  indentation mixes tabs and spaces, and converts the MINORITY style to the
  MAJORITY style of that file.
* tabs -> spaces is deterministic (1 tab = 4 spaces, Godot default).
* spaces -> tabs converts a contiguous block only when it is provably safe:
    - every line's space count is a multiple of 4, and
    - the block does not start more than one level deeper than the line
      before it.
  Anything it cannot prove safe is LEFT UNTOUCHED and reported, because a
  wrong-but-consistent indent in GDScript parses fine and silently changes
  program flow - loud errors are better than quiet bugs.
* Never touches: blank lines, comment-only lines, lines inside triple-quoted
  strings, lines inside unclosed brackets, lines after a '\\' continuation,
  and mixed tab+space leading whitespace (reported instead).
* addons/ is scanned for reporting only - third-party code is never modified.

Usage
-----
    python tools/fix_indent.py             # fix + report (writes files)
    python tools/fix_indent.py --check     # report only, no writes
    python tools/fix_indent.py scripts/    # limit to one file or dir

Exit code: 0 = nothing left mixed, 1 = something needs manual attention.
Run it from anywhere; it finds the repo root relative to this file.
"""

import os
import sys

GODOT_INDENT = 4  # spaces per tab (Godot editor default)
SKIP_DIRS = {".git", ".godot", ".idea", "__pycache__"}
REPORT_ONLY_DIRS = {"addons"}


# --------------------------------------------------------------------------
# char-level mini-lexer: tracks triple-quoted strings, single-line strings,
# comments, bracket depth and line continuations across the file.
# --------------------------------------------------------------------------
def scan_line(body, state, depth):
    """Scan one logical line. Returns (new_state, new_depth, is_continuation)."""
    i, n = 0, len(body)
    while i < n:
        c = body[i]
        if state == "normal":
            if c == "#":  # comment: rest of the line is ignored
                break
            if c == "\\":
                i += 2
                continue
            if c == "'":
                state = "squote"
            elif c == '"':
                if body.startswith('"""', i):
                    state = "triple"
                    i += 3
                    continue
                state = "dquote"
            elif c in "([{":
                depth += 1
            elif c in ")]}":
                depth = max(0, depth - 1)
        elif state in ("squote", "dquote"):
            if c == "\\":
                i += 2
                continue
            if (state == "squote" and c == "'") or (
                state == "dquote" and c == '"'
            ):
                state = "normal"
        elif state == "triple":
            if c == "\\":
                i += 2
                continue
            if body.startswith('"""', i):
                state = "normal"
                i += 3
                continue
        i += 1

    # single-line strings never span rows
    if state in ("squote", "dquote"):
        state = "normal"

    # a trailing odd number of backslashes (outside a string) = continuation
    cont = False
    if state == "normal":
        t = 0
        while t < n and body[n - 1 - t] == "\\":
            t += 1
        cont = t % 2 == 1
    return state, depth, cont


def classify(lines):
    """One pass over the file. Returns a list of per-line dicts."""
    out = []
    state, depth, cont = "normal", 0, False
    for raw in lines:
        body = raw.rstrip("\r\n")
        j = 0
        while j < len(body) and body[j] in " \t":
            j += 1
        lead, rest = body[:j], body[j:]

        if state == "triple" or cont or depth > 0:
            kind = "skip"  # leading whitespace here is alignment/content
        elif j == len(body):
            kind = "blank"
        elif rest.startswith("#"):
            kind = "comment"  # comment-only lines are ignored by Godot's indenter
        else:
            has_t, has_s = "\t" in lead, " " in lead
            if has_t and has_s:
                kind = "mixed"
            elif has_t:
                kind = "tab"
            elif has_s:
                kind = "space"
            else:
                kind = "none"

        state, depth, cont = scan_line(body, state, depth)
        out.append({"kind": kind, "lead": lead, "rest": rest, "raw": raw})
    return out


def fix_lines(info):
    """Rewrites info[*]['lead'] in place where safe.

    Returns (changed_line_count, notes) - notes are human-readable leftovers.
    """
    notes, changed = [], 0
    for idx, e in enumerate(info):
        if e["kind"] == "mixed":
            notes.append(
                "line %d: leading whitespace mixes tabs AND spaces -> manual fix"
                % (idx + 1)
            )

    n_tab = sum(1 for e in info if e["kind"] == "tab")
    n_space = sum(1 for e in info if e["kind"] == "space")
    if n_tab == 0 or n_space == 0:
        return changed, notes  # consistent style (or nothing indented)

    majority = "tab" if n_tab >= n_space else "space"

    if majority == "space":
        # deterministic direction: every tab becomes 4 spaces
        for e in info:
            if e["kind"] == "tab":
                e["lead"] = " " * (GODOT_INDENT * e["lead"].count("\t"))
                e["kind"] = "space"
                changed += 1
        return changed, notes

    # majority == tab: convert space blocks to tabs, one block at a time
    i, n = 0, len(info)
    while i < n:
        if info[i]["kind"] != "space":
            i += 1
            continue
        j = i
        while j < n and info[j]["kind"] in ("space", "blank"):
            j += 1
        end = j
        while end > i and info[end - 1]["kind"] == "blank":
            end -= 1  # trailing blanks belong to neither block
        block = [k for k in range(i, end) if info[k]["kind"] == "space"]
        spaces = [len(info[k]["lead"]) for k in block]

        bad = [k for k, s in zip(block, spaces) if s % GODOT_INDENT]
        if bad:
            notes.append(
                "lines %d-%d: space indents not multiples of %d "
                "(first offender: line %d has %d spaces) -> manual fix"
                % (block[0] + 1, block[-1] + 1, GODOT_INDENT, bad[0] + 1,
                   len(info[bad[0]]["lead"]))
            )
        else:
            # depth sanity: find the previous real code line's tab depth
            p = i - 1
            while p >= 0 and info[p]["kind"] in ("blank", "skip", "comment"):
                p -= 1
            prev_depth = info[p]["lead"].count("\t") if p >= 0 and info[p]["kind"] == "tab" else 0
            first_target = spaces[0] // GODOT_INDENT
            if first_target > prev_depth + 1:
                notes.append(
                    "lines %d-%d: block starts at depth %d under a depth-%d "
                    "parent -> manual fix" % (block[0] + 1, block[-1] + 1,
                                              first_target, prev_depth)
                )
            else:
                for k in block:
                    e = info[k]
                    e["lead"] = "\t" * (len(e["lead"]) // GODOT_INDENT)
                    e["kind"] = "tab"
                    changed += 1
        i = j
    return changed, notes


def process_file(path, write, report_only=False):
    """Returns a status string: clean / fixed / partial / manual / unreadable."""
    try:
        with open(path, "r", encoding="utf-8", newline="") as f:
            lines = f.readlines()
    except (OSError, UnicodeDecodeError) as e:
        print("UNREADABLE %s: %s" % (path, e))
        return "unreadable"

    info = classify(lines)
    changed, notes = fix_lines(info)

    if changed == 0 and not notes:
        return "clean"

    rel = os.path.relpath(path, ROOT)
    if rel.startswith(".."):
        rel = path  # target outside the repo: show the given path as-is
    tag = "%s%s" % (rel, " [addons: report only]" if report_only else "")

    if changed and not notes:
        if report_only or not write:
            print("WOULD FIX %s: %d line(s)" % (tag, changed))
            return "fixed-dry"
        _write(path, info, lines)
        print("FIXED %s: %d line(s)" % (tag, changed))
        return "fixed"

    for note in notes:
        print("MANUAL %s: %s" % (tag, note))
    if changed:
        if report_only or not write:
            print("WOULD FIX %s: %d line(s)" % (tag, changed))
            return "partial"
        _write(path, info, lines)
        print("FIXED %s: %d line(s) (plus leftovers above)" % (tag, changed))
        return "partial"
    return "manual"


def _write(path, info, lines):
    out = []
    for e, raw in zip(info, lines):
        ending = raw[len(raw.rstrip("\r\n")):]
        out.append(e["lead"] + e["rest"] + ending)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write("".join(out))


def iter_gd_files(start):
    if os.path.isfile(start):
        yield start, "addons" in start.replace(os.sep, "/").split("/")
        return
    for dirpath, dirnames, filenames in os.walk(start):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fn in sorted(filenames):
            if fn.endswith(".gd"):
                full = os.path.join(dirpath, fn)
                rel_parts = (
                    os.path.relpath(full, start).replace(os.sep, "/").split("/")
                )
                yield full, "addons" in rel_parts


def main(argv):
    write = "--check" not in argv
    targets = [a for a in argv[1:] if not a.startswith("--")]
    start = os.path.abspath(targets[0]) if targets else ROOT
    if not os.path.exists(start):
        print("path not found: %s" % start)
        return 2

    counts = {}
    total = 0
    for path, in_addons in iter_gd_files(start):
        total += 1
        status = process_file(path, write, report_only=in_addons)
        counts[status] = counts.get(status, 0) + 1

    print("-" * 60)
    print("scanned %d .gd file(s): %s" % (
        total,
        ", ".join("%d %s" % (v, k) for k, v in sorted(counts.items())) or "none",
    ))
    bad = counts.get("manual", 0) + counts.get("partial", 0) + counts.get("unreadable", 0)
    if write:
        bad += counts.get("fixed-dry", 0)
    return 1 if bad else 0


if __name__ == "__main__":
    ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    sys.exit(main(sys.argv))
