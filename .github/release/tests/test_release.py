"""Tests for .github/release/release.py

Run from the repository root:
    python3 -m unittest discover -s .github/release/tests -v
"""
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import release  # noqa: E402

WARNING = release.WARNING
HINT = release.HINT


def fixture(name):
    with open(os.path.join(HERE, "fixtures", name), encoding="utf-8") as f:
        return f.read()


def rel(tag, draft=False, prerelease=False, rid=1, name="", body=""):
    return {"id": rid, "tag_name": tag, "name": name, "body": body,
            "draft": draft, "prerelease": prerelease}


NOTES_4018 = (
    "## 🆕 What's New in 4.0.1.8 (Bugfix Release)\n"
    "\n"
    "This bugfix release does things. It also contains all changes of 4.0.1.7 "
    "and the releases before, listed further below.\n"
    "\n"
    "### UI (LoxBerry Design System)\n"
    "\n"
    "- **Theme color**: the browser bar follows the theme (#1636)\n"
)


class ParseVersion(unittest.TestCase):
    def test_parse_strict_rejects(self):
        for bad in ("4.0", "v4.0.1.8", "v4.1.0", "4.0.1.8-beta", "", "4.0.1.8.1"):
            with self.assertRaises(ValueError, msg=bad):
                release.parse_strict(bad)
        self.assertEqual(release.parse_strict("4.0.1.8"), (4, 0, 1, 8))

    def test_parse_strict_three_parts(self):
        # wiki: "mindestens drei Bloecke"; new series started as 4.0.0, 2.2.1
        self.assertEqual(release.parse_strict("4.1.0"), (4, 1, 0))

    def test_parse_version_lax(self):
        self.assertEqual(release.parse_version("v3.0.0"), (3, 0, 0))
        self.assertEqual(release.parse_version("4.0.1.7"), (4, 0, 1, 7))
        self.assertIsNone(release.parse_version("pr-assets"))
        self.assertIsNone(release.parse_version("latest"))

    def test_compare_different_length(self):
        # 4.0.1 (three parts) counts as 4.0.1.0
        self.assertTrue(release.vkey("4.0.1.1") > release.vkey("4.0.1"))
        self.assertTrue(release.vkey("4.0.1") == release.vkey("4.0.1.0"))


class CheckNewVersion(unittest.TestCase):
    def test_versions_skip_non_numeric(self):
        tags = ["pr-assets", "latest", "v3.0.0", "4.0.1.7"]
        self.assertEqual(release.check_new_version("4.0.1.8", [], tags),
                         {"replace_draft_id": None})
        with self.assertRaises(ValueError):
            release.check_new_version("4.0.1.7", [], tags)

    def test_check_lower_than_release(self):
        releases = [rel("4.0.1.7", prerelease=True)]
        with self.assertRaises(ValueError):
            release.check_new_version("4.0.1.6", releases, [])

    def test_check_lower_than_draft(self):
        releases = [rel("4.0.1.9", draft=True)]
        with self.assertRaises(ValueError):
            release.check_new_version("4.0.1.8", releases, [])

    def test_check_rejects_bad_format(self):
        with self.assertRaises(ValueError):
            release.check_new_version("4.0", [], [])

    def test_rerun_same_version_draft(self):
        releases = [rel("4.0.1.7"), rel("4.0.1.8", draft=True, rid=42)]
        self.assertEqual(release.check_new_version("4.0.1.8", releases, ["4.0.1.7"]),
                         {"replace_draft_id": 42})

    def test_rerun_same_version_published(self):
        releases = [rel("4.0.1.8", prerelease=True, rid=42)]
        with self.assertRaises(ValueError):
            release.check_new_version("4.0.1.8", releases, ["4.0.1.8"])


class PickPrevious(unittest.TestCase):
    def test_pick_previous(self):
        releases = [rel("4.0.1.5", rid=5), rel("4.0.1.7", prerelease=True, rid=7),
                    rel("4.0.1.9", draft=True, rid=9), rel("pr-assets", rid=99)]
        self.assertEqual(release.pick_previous("4.0.1.8", releases)["id"], 7)
        self.assertIsNone(release.pick_previous("4.0.1.8", []))

    def test_pick_previous_across_series(self):
        releases = [rel("4.0.1.7", prerelease=True, rid=7)]
        self.assertEqual(release.pick_previous("4.0.2.0", releases)["id"], 7)


class BumpVersionLine(unittest.TestCase):
    TEXT = ('{\n   "Base" : {\n      "Clouddnsuri" : "dns.loxonecloud.com",\n'
            '      "Version" : "4.0.1.7"\n   },\n   "Mqtt" : {\n'
            '      "Gatewayversion" : 1\n   }\n}\n')

    def test_bump_line(self):
        out, changed = release.bump_version_line(self.TEXT, "4.0.1.8")
        self.assertTrue(changed)
        self.assertEqual(out, self.TEXT.replace('"4.0.1.7"', '"4.0.1.8"'))
        again, changed2 = release.bump_version_line(out, "4.0.1.8")
        self.assertFalse(changed2)
        self.assertEqual(again, out)

    def test_bump_needs_exactly_one_line(self):
        doubled = self.TEXT.replace('"Gatewayversion" : 1', '"Version" : "1.0"')
        with self.assertRaises(ValueError):
            release.bump_version_line(doubled, "4.0.1.8")
        with self.assertRaises(ValueError):
            release.bump_version_line("{}\n", "4.0.1.8")

    def test_bump_real_file(self):
        path = os.path.join(HERE, "..", "..", "..", "config", "system",
                            "general.json.default")
        with open(path, encoding="utf-8", newline="") as f:
            text = f.read()
        out, changed = release.bump_version_line(text, "9.9.9.9")
        self.assertTrue(changed)
        diff = [(a, b) for a, b in zip(text.split("\n"), out.split("\n")) if a != b]
        self.assertEqual(len(diff), 1)
        self.assertEqual(diff[0][1], '      "Version" : "9.9.9.9"')


class ValidateNotes(unittest.TestCase):
    def test_validate_notes_crlf_bom(self):
        raw = release.BOM + "## 🆕 What's New in 4.0.1.8 (Bugfix Release)\r\n\r\nText\r\n\r\n"
        out = release.validate_notes(raw, "4.0.1.8")
        self.assertEqual(out, "## 🆕 What's New in 4.0.1.8 (Bugfix Release)\n\nText")

    def test_validate_notes_leading_blank_lines(self):
        out = release.validate_notes("\n\n" + NOTES_4018, "4.0.1.8")
        self.assertTrue(out.startswith("## 🆕 What's New in 4.0.1.8"))

    def test_validate_notes_wrong_heading(self):
        with self.assertRaises(ValueError):
            release.validate_notes(NOTES_4018, "4.0.1.9")
        with self.assertRaises(ValueError):
            release.validate_notes("## What's New in 4.0.1.8\n\nx", "4.0.1.8")
        with self.assertRaises(ValueError):
            release.validate_notes("", "4.0.1.8")


class AssembleBody(unittest.TestCase):
    def test_assemble_prerelease_from_4017(self):
        body = release.assemble_body(NOTES_4018, fixture("body_4.0.1.7.md"), True)
        lines = body.split("\n")
        self.assertEqual(lines[0], WARNING)
        self.assertEqual(lines[1:4], ["", "---", ""])
        self.assertEqual(lines[4], "## 🆕 What's New in 4.0.1.8 (Bugfix Release)")
        self.assertEqual(lines[5:7], ["", HINT])
        self.assertEqual(body.count("This is a pre-release"), 1)
        self.assertIn("\n## What's New in 4.0.1.7\n", body)
        self.assertNotIn("What's New in 4.0.1.7 (", body)
        self.assertIn("\n## What's New in 4.0.1.6\n", body)
        self.assertEqual(body.count("## Known Issues"), 1)
        self.assertEqual(body.count("## Migration Notes"), 1)
        self.assertLess(body.index("## What's New in 4.0.1.0"), body.index("## Known Issues"))
        self.assertTrue(body.endswith("\n"))
        self.assertFalse(body.endswith("\n\n"))
        self.assertEqual(body.count("NEVER EVER"), 1)

    def test_assemble_release_no_hint(self):
        body = release.assemble_body(NOTES_4018, fixture("body_4.0.1.7.md"), False)
        self.assertNotIn("This is a pre-release", body)
        self.assertNotIn(HINT, body)

    def test_assemble_separators(self):
        body = release.assemble_body(NOTES_4018, fixture("body_4.0.1.7.md"), False)
        self.assertIn("(#1636)\n\n---\n\n## What's New in 4.0.1.7\n", body)
        self.assertNotIn("---\n\n---", body)

    def test_previous_without_known_issues(self):
        prev = (WARNING + "\n\n---\n\n## 🆕 What's New in 4.0.1.7 (Bugfix Release)\n\n"
                + HINT + "\n\nOld text.\n\n---\n")
        body = release.assemble_body(NOTES_4018, prev, False)
        self.assertNotIn("Known Issues", body)
        self.assertTrue(body.endswith("Old text.\n"))
        self.assertNotIn("This is a pre-release", body)

    def test_assemble_without_previous(self):
        body = release.assemble_body(NOTES_4018, None, True)
        self.assertEqual(body, WARNING + "\n\n---\n\n"
                         + NOTES_4018.split("\n", 1)[0] + "\n\n" + HINT + "\n"
                         + NOTES_4018.split("\n", 1)[1])

    def test_assemble_4015(self):
        body = release.assemble_body(
            NOTES_4018.replace("4.0.1.8", "4.0.0.16"), fixture("body_4.0.0.15.md"), False)
        self.assertNotIn("See what's new", body)
        self.assertNotIn("This is a major release with significant changes", body)
        self.assertIn("\n## What's New in 4.0.0.15\n", body)
        self.assertIn("\n## 🚀 What's New in V4.0.0\n", body)
        self.assertEqual(body.count("## Known Issues"), 1)

    def test_previous_only_known_issues_kept(self):
        prev = "## Known Issues\n\n- issue a\n\n---\n\n## Migration Notes\n\n- note b\n"
        body = release.assemble_body(NOTES_4018, prev, False)
        self.assertIn("(#1636)\n\n---\n\n## Known Issues\n\n- issue a", body)
        self.assertIn("## Migration Notes\n\n- note b\n", body)

    def test_previous_migration_notes_without_known_issues(self):
        prev = "## 🆕 What's New in 4.0.1.7 (Bugfix Release)\n\nOld.\n\n---\n\n## Migration Notes\n\n- b\n"
        body = release.assemble_body(NOTES_4018, prev, False)
        self.assertIn("\n## What's New in 4.0.1.7\n\nOld.\n\n---\n\n## Migration Notes\n\n- b\n", body)

    def test_whatsnew_curly_apostrophe_lowercase(self):
        prev = "## What’s new in 4.0.1.7\n\nOld text.\n\n## Known Issues\n\n- x\n"
        body = release.assemble_body(NOTES_4018, prev, False)
        self.assertIn("Old text.", body)
        self.assertIn("## Known Issues\n\n- x", body)

    def test_previous_has_blocks(self):
        self.assertTrue(release.previous_has_blocks(fixture("body_4.0.1.7.md")))
        self.assertFalse(release.previous_has_blocks("## Known Issues\n\n- a\n"))
        self.assertFalse(release.previous_has_blocks(""))

    def test_assemble_crlf_previous(self):
        prev = fixture("body_4.0.1.7.md").replace("\n", "\r\n")
        body = release.assemble_body(NOTES_4018, prev, False)
        self.assertNotIn("\r", body)


class StripHint(unittest.TestCase):
    def test_strip_hint_both_variants(self):
        text = ("## A\n\n" + HINT + "\n\nText\n\n"
                "> 🧪 **This is a pre-release.** Old wording.\n\nMore\n"
                "> Keep this quote\n")
        out = release.strip_prerelease_hint(text)
        self.assertEqual(out, "## A\n\nText\n\nMore\n> Keep this quote\n")


class PickTitle(unittest.TestCase):
    def test_pick_title(self):
        prev = rel("4.0.1.7", name="V4.0.1 Bugfix Release")
        self.assertEqual(release.pick_title("4.0.1.8", prev, ""), "V4.0.1 Bugfix Release")
        self.assertEqual(release.pick_title("4.0.1.8", prev, "  Custom  "), "Custom")
        self.assertEqual(release.pick_title("4.1.0.0", None, "V4.1.0 Testing Release"),
                         "V4.1.0 Testing Release")

    def test_pick_title_new_bugfix_series(self):
        # wiki: third number = bugfix series -> title follows from the version
        prev = rel("4.0.1.7", name="V4.0.1 Bugfix Release")
        self.assertEqual(release.pick_title("4.0.2.0", prev, ""), "V4.0.2 Bugfix Release")
        self.assertEqual(release.pick_title("4.0.2", None, " "), "V4.0.2 Bugfix Release")

    def test_pick_title_new_major_minor_series_needs_title(self):
        prev = rel("4.0.1.7", name="V4.0.1 Bugfix Release")
        for new in ("4.1.0.0", "4.1.0", "5.0.0.0"):
            with self.assertRaises(ValueError, msg=new):
                release.pick_title(new, prev, "")


REAL_LIKE = [rel("4.0.0.15", rid=15), rel("4.0.1.0", prerelease=True, rid=10),
             rel("4.0.1.5", rid=5), rel("4.0.1.7", prerelease=True, rid=7),
             rel("4.0.1.9", draft=True, rid=9), rel("pr-assets", rid=99)]


class Numbering(unittest.TestCase):
    def test_suggest_next_build(self):
        self.assertEqual(release.suggest_next(REAL_LIKE[:4]), "4.0.1.8")
        self.assertEqual(release.suggest_next(REAL_LIKE), "4.0.1.10")  # drafts count
        self.assertEqual(release.suggest_next([rel("4.1.0")]), "4.1.0.1")
        self.assertIsNone(release.suggest_next([]))

    def test_check_error_names_suggestion(self):
        with self.assertRaises(ValueError) as cm:
            release.check_new_version("4.0.1.6", REAL_LIKE[:4], [])
        self.assertIn("4.0.1.8", str(cm.exception))

    def hints(self, new, kind="Bugfix", prerelease=True, releases=None):
        return release.numbering_hints(new, REAL_LIKE[:4] if releases is None else releases,
                                       kind, prerelease)

    def test_hints_none_for_next_build(self):
        self.assertEqual(self.hints("4.0.1.8"), [])

    def test_hints_none_for_clean_new_series(self):
        self.assertEqual(self.hints("4.0.2.0"), [])
        self.assertEqual(self.hints("4.0.2"), [])
        self.assertEqual(self.hints("4.2.0.0", kind="Minor"), [])
        self.assertEqual(self.hints("5.0.0", kind="Major"), [])

    def test_hint_build_gap(self):
        h = self.hints("4.0.1.9")
        self.assertEqual(len(h), 1)
        self.assertIn("4.0.1.7", h[0])
        self.assertIn("4.0.1.8", h[0])

    def test_hint_new_series_not_at_zero(self):
        h = self.hints("4.0.2.3")
        self.assertEqual(len(h), 1)
        self.assertIn("4.0.2.0", h[0])

    def test_hint_skipped_bugfix_series(self):
        h = self.hints("4.0.3.0")
        self.assertEqual(len(h), 1)
        self.assertIn("4.0.2", h[0])

    def test_hint_odd_minor(self):
        pre = self.hints("4.1.0.0", kind="Minor", prerelease=True)
        full = self.hints("4.1.0.0", kind="Minor", prerelease=False)
        self.assertEqual(len(pre), 1)
        self.assertIn("testing", pre[0].lower())
        self.assertEqual(len(full), 1)
        self.assertIn("full release", full[0])

    def test_hint_kind_mismatch(self):
        h = self.hints("4.0.1.8", kind="Feature")
        self.assertEqual(len(h), 1)
        self.assertIn("Bugfix", h[0])

    def test_hints_first_release_ever(self):
        self.assertEqual(self.hints("1.0.0.0", kind="Major", releases=[]), [])


class PromoteCheck(unittest.TestCase):
    def test_promote_check_ok(self):
        releases = [rel("4.0.1.5", rid=5), rel("4.0.1.7", prerelease=True, rid=7)]
        self.assertEqual(release.promote_check("4.0.1.7", releases), 7)

    def test_promote_check_draft_only(self):
        with self.assertRaises(ValueError):
            release.promote_check("4.0.1.8", [rel("4.0.1.8", draft=True, prerelease=True)])

    def test_promote_check_already_stable(self):
        with self.assertRaises(ValueError):
            release.promote_check("4.0.1.5", [rel("4.0.1.5")])

    def test_promote_check_missing(self):
        with self.assertRaises(ValueError):
            release.promote_check("4.0.1.8", [rel("4.0.1.7")])

    def test_promote_check_higher_stable(self):
        releases = [rel("4.0.1.6", prerelease=True, rid=6), rel("4.0.1.7", rid=7)]
        with self.assertRaises(ValueError):
            release.promote_check("4.0.1.6", releases)

    def test_promote_check_higher_prerelease_ok(self):
        releases = [rel("4.0.1.7", prerelease=True, rid=7),
                    rel("4.0.1.8", prerelease=True, rid=8)]
        self.assertEqual(release.promote_check("4.0.1.7", releases), 7)


class Cli(unittest.TestCase):
    def test_cli_bump_and_error_exit(self):
        import subprocess
        import tempfile
        script = os.path.join(os.path.dirname(HERE), "release.py")
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "g.json")
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(BumpVersionLine.TEXT)
            r = subprocess.run([sys.executable, script, "bump", "--version", "4.0.1.8",
                                "--file", path], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout.strip(), "changed=true")
            with open(path, encoding="utf-8", newline="") as f:
                self.assertIn('"Version" : "4.0.1.8"', f.read())
            r = subprocess.run([sys.executable, script, "bump", "--version", "4.0",
                                "--file", path], capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn("4.0.1.8", r.stderr)  # error message shows expected format

    def _assemble_cli(self, prev_body, notes_text, env=None):
        import json
        import subprocess
        import tempfile
        script = os.path.join(os.path.dirname(HERE), "release.py")
        with tempfile.TemporaryDirectory() as tmp:
            ppath = os.path.join(tmp, "prev.json")
            npath = os.path.join(tmp, "n.md")
            with open(ppath, "w", encoding="utf-8") as f:
                json.dump(rel("4.0.1.7", body=prev_body), f)
            with open(npath, "w", encoding="utf-8", newline="\n") as f:
                f.write(notes_text)
            return subprocess.run(
                [sys.executable, script, "assemble", "--version", "4.0.1.8",
                 "--notes", npath, "--previous", ppath, "--prerelease", "false",
                 "--out", os.path.join(tmp, "b.md")],
                capture_output=True, env=env)

    def test_cli_assemble_warns_without_blocks(self):
        r = self._assemble_cli("Some text without any headings\n", NOTES_4018)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(b"::warning::", r.stdout)

    def test_cli_assemble_no_warning_normally(self):
        r = self._assemble_cli(fixture("body_4.0.1.7.md"), NOTES_4018)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn(b"::warning::", r.stdout)

    def test_cli_error_message_on_cp1252_console(self):
        env = dict(os.environ, PYTHONIOENCODING="cp1252")
        env.pop("PYTHONUTF8", None)
        r = self._assemble_cli("", "## wrong heading\n", env=env)
        self.assertEqual(r.returncode, 1)
        err = r.stderr.decode("utf-8", "replace")
        self.assertIn("Error:", err)
        self.assertNotIn("Traceback", err)

    def test_cli_hints(self):
        import json
        import subprocess
        import tempfile
        script = os.path.join(os.path.dirname(HERE), "release.py")
        with tempfile.TemporaryDirectory() as tmp:
            rpath = os.path.join(tmp, "r.ndjson")
            with open(rpath, "w", encoding="utf-8", newline="\n") as f:
                f.write("".join(json.dumps(r) + "\n" for r in REAL_LIKE[:4]))
            npath = os.path.join(tmp, "n.md")
            with open(npath, "w", encoding="utf-8", newline="\n") as f:
                f.write(NOTES_4018.replace("4.0.1.8", "4.0.1.9"))
            args = [sys.executable, script, "hints", "--version", "4.0.1.9",
                    "--releases", rpath, "--notes", npath, "--prerelease", "true"]
            r = subprocess.run(args, capture_output=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            out = r.stdout.decode("utf-8")
            self.assertTrue(out.startswith("- "), out)
            self.assertIn("4.0.1.8", out)

    def test_cli_previous_and_title(self):
        import json
        import subprocess
        import tempfile
        script = os.path.join(os.path.dirname(HERE), "release.py")
        with tempfile.TemporaryDirectory() as tmp:
            rpath = os.path.join(tmp, "r.ndjson")
            with open(rpath, "w", encoding="utf-8", newline="\n") as f:
                f.write(json.dumps(rel("4.0.1.7", prerelease=True, rid=7,
                                       name="V4.0.1 Bugfix Release")) + "\n\n")
            ppath = os.path.join(tmp, "prev.json")
            r = subprocess.run([sys.executable, script, "previous", "--new", "4.0.1.8",
                                "--releases", rpath, "--out", ppath],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            r = subprocess.run([sys.executable, script, "title", "--version", "4.0.1.8",
                                "--previous", ppath, "--given", ""],
                               capture_output=True, text=True)
            self.assertEqual(r.stdout.strip(), "title=V4.0.1 Bugfix Release")


if __name__ == "__main__":
    unittest.main()
