# Release notes schema

Every LoxBerry release has notes in the same shape. They are written in
English, for LoxBerry users (not for developers).

## Who writes what

- **You (or Claude Code, see [PROMPT.md](PROMPT.md))** write only the block
  for the new version into `.github/release/notes/<version>.md`.
- **The workflow "Release vorbereiten"** builds the full release text around it:
  the backup warning on top, the pre-release hint (only for a pre-release),
  all blocks of the previous release below, and "Known Issues" and
  "Migration Notes" at the end, both taken from the previous release.
- **Known Issues and Migration Notes** are edited by hand in the release
  draft on GitHub. The next release takes them over from there. Edit them
  after the last run of "Release vorbereiten": running it again for the same
  version replaces the draft, and changes made in it are gone.

Do not put the warning, the pre-release hint, older versions, Known Issues or
Migration Notes into the notes file.

## Version numbers

LoxBerry numbers versions `a.b.c.d`
([wiki: Die Versionen des LoxBerry](https://wiki.loxberry.de/installation_von_loxberry/die_versionen_des_loxberry/start),
[LoxBerry Update](https://wiki.loxberry.de/haufig_gestellte_fragen_faq/loxberry_update)):

| Part | Meaning | Example |
|---|---|---|
| `a` | major release, new image | `5.0.0` |
| `b` | minor release, bigger features; even = stable, odd = testing | `4.2.0` |
| `c` | bugfix series, update only | `4.0.2` |
| `d` | build within the series, counts up from 0 | `4.0.1.0` … `4.0.1.8` |

- The first build of a series may also be written with three numbers (`4.1.0`).
- A pre-release becomes the release with the **same** number
  (workflow "Release freigeben"); there is no renumbering.
- The workflow "Release vorbereiten" checks only that the version is higher
  than everything before. It does not enforce the rest, but lists hints in
  its summary (build number skipped, new series not starting at 0, bugfix
  series skipped, odd minor number, heading kind) and names the next build
  when a version is too low.

## The notes file

```markdown
## 🆕 What's New in <version> (<Kind> Release)

<One paragraph: what this release is about, in two or three sentences.
End with: "It also contains all changes of <previous version> and the
releases before, listed further below.">

### <Area>

- **<Short title>**: <what was wrong or missing, and what is different now> (#<issue or PR>)
- ...

### <Next area>

- ...
```

Rules:

- **First line** exactly `## 🆕 What's New in <version> (<Kind> Release)`.
  The workflow refuses a file with any other first line.
  `<Kind>` follows the LoxBerry numbering `a.b.c.d`
  ([wiki: Die Versionen des LoxBerry](https://wiki.loxberry.de/installation_von_loxberry/die_versionen_des_loxberry/start)):
  `a` major, `b` minor (even = stable, odd = testing), `c` bugfix series,
  `d` build within the series. Every build of a bugfix series (`c` > 0,
  e.g. `4.0.1.0` … `4.0.1.8`) is a `Bugfix` release. For a new major or
  minor series (`5.0.0`, `4.2.0`) the owner says which (`Major`, `Minor`).
- **Areas** (`###`), most important for users first. Use these names:
  Security, Updates, PHP, Apache, Web server settings, MQTT Gateway V2,
  MQTT Gateway V1, MQTT Finder, System Time, Plugin System, Remote Connect,
  Web Terminal, Healthcheck, Network & Boot, Backup, Logging, Notifications,
  UI (LoxBerry Design System), Libraries.
  Add a new name only if none of them fits.
- **One bullet per change** a user can notice: bold short title, colon, then
  the effect. Describe what users see and what changed for them, not how the
  code works. Name settings and pages as they appear in the WebUI
  (e.g. *System → Services*).
- **References**: issue or PR numbers in brackets at the end, `(#1617)`.
  Several: `(#1617, #1627)`.
- **Leave out** changes users cannot notice: tests, CI, refactorings,
  comments, typos in code.
- If the release needs an update script (`sbin/loxberryupdate/update_v<version>.pl`),
  say in a bullet what it does on the LoxBerry.

## Example

```markdown
## 🆕 What's New in 4.0.1.7 (Bugfix Release)

This bugfix release repairs the PHP version on LoxBerrys where an update switched the command line to PHP 8.4, and keeps broken package sources of plugins from failing the LoxBerry update. It also contains all changes of 4.0.1.6 and the releases before, listed further below.

### PHP

- **Command line PHP switched to 8.4**: the PHP metapackages depend on the newest PHP at packages.sury.org. Upgrading them installed PHP 8.4, and the command line PHP switched to it - plugins running PHP scripts (e.g. Miniserver Backup) failed. Apache was not affected.
- **Repair**: the update sets the command line PHP back to the version Apache runs (7.4 if Apache runs none).

### Updates

- **Broken package sources of plugins no longer fail the update**: LoxBerry Update now counts an error only if a source LoxBerry needs is broken; a broken source of anybody else is logged as a warning (#1617).
```
