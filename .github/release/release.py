#!/usr/bin/env python3
"""Helper for the LoxBerry release workflows (.github/workflows/release-*.yml).

All logic that decides something lives here as plain functions, so it can be
tested without GitHub (see tests/test_release.py). The workflows only fetch
data with `gh`, call the sub commands below and act on the result.

Sub commands print `key=value` lines meant for $GITHUB_OUTPUT. On a problem
they print the reason to stderr and exit with 1.
"""
import argparse
import json
import re
import sys

WARNING = ("> ⚠️ **NEVER EVER install this upgrade if you do not have a "
           "WORKING BACKUP of your installation!**")
HINT = ('> **This is a pre-release.** It is offered only to LoxBerrys set to '
        '"Pre-Release" in the update settings.')
HINT_RE = re.compile(r"^> (🧪 )?\*\*This is a pre-release\.\*\*")
HEADING_RE = re.compile(r"^## 🆕 What's New in (\S+) \((.+) Release\)$")
WHATSNEW_RE = re.compile(r"^## .*What['’]s New in ", re.I)
OWN_HEADING_RE = re.compile(r"^## 🆕 What's New in (\S+).*$")
TAIL_RE = re.compile(r"^## (Known Issues|Migration Notes)", re.I)
VERSION_LINE_RE = re.compile(r'^(\s*"Version"\s*:\s*")([^"]*)(")', re.M)
SEPARATOR = "\n\n---\n\n"
BOM = chr(0xFEFF)


# --- versions -----------------------------------------------------------

def parse_version(s):
    """Lax parser for existing tags: '4.0.1.7', 'v3.0.0' -> tuple, else None."""
    m = re.fullmatch(r"v?(\d+(?:\.\d+)*)", (s or "").strip())
    return tuple(int(p) for p in m.group(1).split(".")) if m else None


def parse_strict(s):
    """Strict parser for a new version: a.b.c.d, or a.b.c for the start of a series.

    LoxBerry numbering (wiki "Die Versionen des LoxBerry"): a = major,
    b = minor (even: stable, odd: testing), c = bugfix series, d = build.
    """
    if not re.fullmatch(r"\d+\.\d+\.\d+(\.\d+)?", s or ""):
        raise ValueError(f"Version must look like 4.0.1.8 or 4.1.0 (got '{s}')")
    return tuple(int(p) for p in s.split("."))


def vkey(s):
    """Comparable key; missing parts count as 0 (4.0.1 == 4.0.1.0)."""
    v = parse_version(s)
    if v is None:
        raise ValueError(f"Not a version: '{s}'")
    return v + (0,) * max(0, 4 - len(v))


def _versioned(releases):
    for r in releases:
        if parse_version(r.get("tag_name")) is not None:
            yield r


def check_new_version(new, releases, tags):
    parse_strict(new)
    newkey = vkey(new)
    replace = None
    hint = f" - the next build would be {suggest_next(releases, tags)}"
    for r in _versioned(releases):
        key = vkey(r["tag_name"])
        if r.get("draft") and key == newkey:
            replace = r["id"]
        elif key >= newkey:
            kind = "draft" if r.get("draft") else "release"
            raise ValueError(f"{new} is not higher than existing {kind} {r['tag_name']}{hint}")
    for t in tags:
        if parse_version(t) is not None and vkey(t) >= newkey:
            raise ValueError(f"{new} is not higher than existing tag {t}{hint}")
    return {"replace_draft_id": replace}


def pick_previous(new, releases):
    newkey = vkey(new)
    candidates = [r for r in _versioned(releases)
                  if not r.get("draft") and vkey(r["tag_name"]) < newkey]
    return max(candidates, key=lambda r: vkey(r["tag_name"]), default=None)


def _vstr(key):
    return ".".join(str(n) for n in key)


def suggest_next(releases, tags=()):
    """Next build after the highest existing version (drafts and tags count)."""
    keys = [vkey(r["tag_name"]) for r in _versioned(releases)]
    keys += [vkey(t) for t in tags if parse_version(t) is not None]
    if not keys:
        return None
    a, b, c, d = max(keys)[:4]
    return _vstr((a, b, c, d + 1))


def numbering_hints(new, releases, kind, prerelease):
    """Hints (never errors) on how `new` fits the LoxBerry numbering a.b.c.d.

    a = major, b = minor (even: stable, odd: testing), c = bugfix series,
    d = build within the series (wiki "Die Versionen des LoxBerry").
    """
    key = vkey(new)
    a, b, c, d = key[:4]
    others = [vkey(r["tag_name"]) for r in _versioned(releases)]
    others = [k for k in others if k != key]
    hints = []
    series = [k for k in others if k[:3] == key[:3]]
    if series:
        last = max(series)
        if d != last[3] + 1:
            hints.append(f"Build number: the last build of series {_vstr(key[:3])} is "
                         f"{_vstr(last)}; the next build would be {_vstr(last[:3] + (last[3] + 1,))}.")
    else:
        if d != 0:
            hints.append(f"A new series usually starts with build 0: "
                         f"{_vstr(key[:3] + (0,))} (or {_vstr(key[:3])}).")
        same_minor = [k[2] for k in others if k[:2] == key[:2]]
        if same_minor and c > max(same_minor) + 1:
            skipped = _vstr((a, b, max(same_minor) + 1))
            hints.append(f"Series {skipped} is skipped; the next bugfix series would be {skipped}.0.")
    if b % 2 == 1:
        text = (f"Odd minor number ({a}.{b}): a testing series in the LoxBerry numbering, "
                f"usually published as pre-release only.")
        if not prerelease:
            text += " This run prepares a full release for everybody."
        hints.append(text)
    if c > 0 and kind and kind != "Bugfix":
        hints.append(f"Builds of a bugfix series (third number > 0) are usually "
                     f"\"(Bugfix Release)\"; the notes say \"({kind} Release)\".")
    return hints


def pick_title(new, previous, given):
    given = (given or "").strip()
    if given:
        return given
    if previous and vkey(previous["tag_name"])[:3] == vkey(new)[:3] and previous.get("name"):
        return previous["name"]
    series = ".".join(str(n) for n in vkey(new)[:3])
    if vkey(new)[2] > 0:
        return f"V{series} Bugfix Release"
    raise ValueError(f"{new} starts a new major/minor series: set the title field "
                     f"(e.g. 'V{series} Major Release')")


def promote_check(version, releases):
    parse_strict(version)
    key = vkey(version)
    found = [r for r in _versioned(releases)
             if not r.get("draft") and vkey(r["tag_name"]) == key]
    if not found:
        raise ValueError(f"No published release {version} (a draft must be published first)")
    target = found[0]
    if not target.get("prerelease"):
        raise ValueError(f"{version} is already a full release")
    for r in _versioned(releases):
        if (not r.get("draft") and not r.get("prerelease")
                and vkey(r["tag_name"]) > key):
            raise ValueError(f"A higher full release exists already: {r['tag_name']}")
    return target["id"]


# --- files and text -----------------------------------------------------

def bump_version_line(text, new):
    parse_strict(new)
    matches = VERSION_LINE_RE.findall(text)
    if len(matches) != 1:
        raise ValueError(f'Expected exactly one "Version" line, found {len(matches)}')
    out = VERSION_LINE_RE.sub(lambda m: m.group(1) + new + m.group(3), text)
    return out, out != text


def _lf(text):
    return text.lstrip(BOM).replace("\r\n", "\n").replace("\r", "\n")


def validate_notes(text, version):
    text = _lf(text).strip()
    first = text.split("\n", 1)[0]
    m = HEADING_RE.match(first)
    if not m or m.group(1) != version:
        raise ValueError(
            f"The notes must start with \"## 🆕 What's New in {version} (<Kind> Release)\""
            f" — found: \"{first}\"")
    return text


def strip_prerelease_hint(body):
    out = []
    skip_blank = False
    for line in body.split("\n"):
        if HINT_RE.match(line):
            skip_blank = True
            continue
        if skip_blank and line.strip() == "":
            skip_blank = False
            continue
        skip_blank = False
        out.append(line)
    return "\n".join(out)


def _trim_end(lines):
    while lines and lines[-1].strip() in ("", "---"):
        lines.pop()
    return lines


def _split_previous(previous_body):
    """-> (cumulative lines, tail lines) of a previous release text.

    cumulative: from its first "What's New" heading up to the tail.
    tail: from "## Known Issues" / "## Migration Notes" to the end.
    """
    lines = _lf(previous_body or "").split("\n")
    t = next((i for i, l in enumerate(lines) if TAIL_RE.match(l)), len(lines))
    start = next((i for i in range(t) if WHATSNEW_RE.match(lines[i])), None)
    cumulative = []
    if start is not None:
        cumulative = lines[start:t]
        cumulative[0] = OWN_HEADING_RE.sub(r"## What's New in \1", cumulative[0])
        cumulative = _trim_end(strip_prerelease_hint("\n".join(cumulative)).split("\n"))
    return cumulative, _trim_end(lines[t:])


def previous_has_blocks(previous_body):
    return bool(_split_previous(previous_body)[0])


def assemble_body(notes, previous_body, prerelease):
    new = notes.rstrip("\n")
    if prerelease:
        first, _, rest = new.partition("\n")
        new = first + "\n\n" + HINT + ("\n" + rest if rest else "")
    body = WARNING + "\n\n---\n\n" + new
    cumulative, tail = _split_previous(previous_body)
    if cumulative:
        body += SEPARATOR + "\n".join(cumulative)
    if tail:
        body += SEPARATOR + "\n".join(tail)
    return body + "\n"


# --- command line -------------------------------------------------------

def _read(path):
    with open(path, encoding="utf-8", newline="") as f:
        return f.read()


def _write(path, text):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def _releases(path):
    return [json.loads(l) for l in _read(path).splitlines() if l.strip()]


def _tags(path):
    return [l.strip() for l in _read(path).splitlines() if l.strip()]


def _previous(path):
    return json.loads(_read(path))


def main(argv=None):
    p = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("check-version")
    s.add_argument("--new", required=True)
    s.add_argument("--releases", required=True)
    s.add_argument("--tags", required=True)

    s = sub.add_parser("previous")
    s.add_argument("--new", required=True)
    s.add_argument("--releases", required=True)
    s.add_argument("--out", required=True)

    s = sub.add_parser("bump")
    s.add_argument("--version", required=True)
    s.add_argument("--file", required=True)

    s = sub.add_parser("title")
    s.add_argument("--version", required=True)
    s.add_argument("--previous", required=True)
    s.add_argument("--given", default="")

    s = sub.add_parser("assemble")
    s.add_argument("--version", required=True)
    s.add_argument("--notes", required=True)
    s.add_argument("--previous", required=True)
    s.add_argument("--prerelease", choices=("true", "false"), required=True)
    s.add_argument("--out", required=True)

    s = sub.add_parser("promote-check")
    s.add_argument("--version", required=True)
    s.add_argument("--releases", required=True)

    s = sub.add_parser("strip-hint")
    s.add_argument("--in", dest="inp", required=True)
    s.add_argument("--out", required=True)

    s = sub.add_parser("hints", help="numbering hints as a Markdown list (never fails on hints)")
    s.add_argument("--version", required=True)
    s.add_argument("--releases", required=True)
    s.add_argument("--notes", required=True)
    s.add_argument("--prerelease", choices=("true", "false"), required=True)

    a = p.parse_args(argv)
    try:
        if a.cmd == "check-version":
            r = check_new_version(a.new, _releases(a.releases), _tags(a.tags))
            print(f"replace_draft_id={r['replace_draft_id'] or ''}")
        elif a.cmd == "previous":
            prev = pick_previous(a.new, _releases(a.releases))
            _write(a.out, json.dumps(prev, ensure_ascii=False))
            print(f"previous={prev['tag_name'] if prev else ''}")
        elif a.cmd == "bump":
            out, changed = bump_version_line(_read(a.file), a.version)
            if changed:
                _write(a.file, out)
            print(f"changed={'true' if changed else 'false'}")
        elif a.cmd == "title":
            print(f"title={pick_title(a.version, _previous(a.previous), a.given)}")
        elif a.cmd == "assemble":
            notes = validate_notes(_read(a.notes), a.version)
            prev = _previous(a.previous)
            prev_body = prev["body"] if prev else None
            if prev_body and not previous_has_blocks(prev_body):
                print(f"::warning::No \"What's New\" heading found in the text of "
                      f"{prev['tag_name']} - older versions are not carried over. "
                      f"Check the draft.")
            body = assemble_body(notes, prev_body, a.prerelease == "true")
            _write(a.out, body)
        elif a.cmd == "promote-check":
            print(f"release_id={promote_check(a.version, _releases(a.releases))}")
        elif a.cmd == "strip-hint":
            _write(a.out, strip_prerelease_hint(_lf(_read(a.inp))))
        elif a.cmd == "hints":
            notes = validate_notes(_read(a.notes), a.version)
            kind = HEADING_RE.match(notes.split("\n", 1)[0]).group(2)
            for h in numbering_hints(a.version, _releases(a.releases), kind,
                                     a.prerelease == "true"):
                print(f"- {h}")
    except (ValueError, OSError) as e:
        print(f"Error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
