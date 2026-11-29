# Retiring the Python app

*Status: **done**. The Python app was removed on 2026-11-29; the tag
`python-final` marks its last state. The checklist below is kept as the
record of what the Swift app took over. Make targets were renamed when the
Python ones went away (`make swift-install` is now `make install`, and so on).*

The Swift app (`swift/`) replaces the Python/Tkinter app. Both use the same
PostgreSQL schema, so they can run side by side until the switch. This
document lists what the Swift app covers, what is still open, and how the
Python code is removed once you decide to.

**Decision so far:** prepare, don't remove. The Python code stays until the
Swift app has been used on `npix` for a while. The functional gaps are
closed; what remains is checking things by hand (below).

## 1. Parity checklist

✅ done · ⚠️ different on purpose · ❌ gap · 🧪 still to try by hand

### Pictures

| Python feature | Swift | Notes |
|---|:-:|---|
| Filter: path, description, max. records | ✅ | |
| Filter: required / excluded tags and groups (subtrees) | ✅ | One click cycles each entry |
| Load pictures, reset (⌘R) | ✅ | |
| Find missing pictures | ✅ | |
| Find duplicate pictures (by hash) | ✅ | Hash column; sortable |
| Find pictures without tags | ✅ | |
| Find new pictures (import) | ✅ | Parallel hashing with progress |
| Editor: name, path, description | ✅ | |
| Tags and groups of one picture | ✅ | Checkboxes. Fixed in Python too (c7b1669): deselecting a child keeps a selected parent |
| Mass assignment for several pictures | ✅ | Mixed state for partly assigned entries |
| Delete records | ✅ | |
| Delete files too | ⚠️ | Moves files to the Trash instead of removing them |
| Show in external viewer, reveal in Finder | ✅ | Plus Copy Path |
| Recalculate hash | ✅ | |
| Preview: EXIF orientation, ICC profiles | ✅ | ImageIO |
| Preview: PSD/PSB | ✅ | All 87 PSDs in npix match the Python preview (§9.2) |
| Preview: video | ⚠️ | New: MP4/MOV play inline; MPG opens externally |
| Unsaved edits on selection change | ✅ | Dropped, as in Python |

### Groups and tags

| Python feature | Swift | Notes |
|---|:-:|---|
| List as hierarchy, with description column | ✅ | Plus a quick substring search |
| Filter on name pattern, description, max. records | ✅ | "Filter" section: LIKE patterns, as in Python; shows matches with their ancestors |
| Groups: filter by tags | ✅ | "Required tags" in the group filter: a group must have all of them |
| Add, edit, save, delete | ✅ 🧪 | Delete refuses entries with children (tags too now) |
| Move by drag and drop, with confirmation | ✅ 🧪 | Plus "Move to Top Level" |
| Tags of a group (saved at once) | ✅ | |
| Pictures of a tag or group | ✅ | Count plus the first 200 |

### Application

| Python feature | Swift | Notes |
|---|:-:|---|
| `--db --user --host --port` | ✅ | |
| `--passwd` | ⚠️ | Dropped on purpose: password from the settings (Keychain) or `PGPASSWORD` |
| `--title`, `--geometry`, `ui.geometry` | ⚠️ | macOS restores window size and position |
| Config search path (`./picdb_app.yaml`, `~/.picdb/…`, bundled) | ✅ | Replaced by PicDB > Settings (defaults domain, Keychain); the YAML file is imported once |
| Logging config (`config_log.yaml`, log file) | ✅ | `~/.picdb/picdb_swift.log`, rotated at 10 MB with 3 backups, same line format; warnings to stderr. Level and file in PicDB > Settings (formerly the `log:` section of `picdb_app.yaml`) |
| Method tracing (`trace.*`) | ⚠️ | Dropped; use Instruments |
| Clear caches, cache statistics | ⚠️ | No entity caches (§10) |
| Status: version, database, counts, memory | ✅ | |
| Packaging and install (`make build/install`) | ✅ | `make swift-app` / `swift-install`, ad-hoc signed |
| Versioning | ✅ | `swift/Config/Version.xcconfig`, `make swift-bump` |

### Scripts and tools

| Item | Status | Notes |
|---|:-:|---|
| `scripts/*.sql` (setup, migrations, repair) | ✅ | Plain SQL; they stay |
| `test/cleardb.sql` | ✅ | Used by the Swift tests; stays |
| `scripts/update_picture_hashes.py` | ✅ | `picdb-tool hash-all [DATABASE] [--path PATTERN] [--jobs N]` (`make swift-hash-all DB=…`), hashing in parallel |
| `scripts/start_npix.sh` | ✅ | `swift/Scripts/open_picdb.sh [DATABASE]` (`make swift-open DB=…`), default `npix`; the default database is set in PicDB > Settings (formerly `~/.picdb/picdb_app.yaml`) |

### Still to verify by hand

1. Drag and drop, and create / move / delete in the tags and groups tabs.
   These are the only features without an automated check.
2. A few days of normal use on `npix`, especially preview speed with large
   originals and the picture list with high max. records.

## 2. Removal plan (carried out on 2026-11-29)

Done in this order. Steps 1 to 6 are complete; step 7 (moving `swift/` to
the root) was left out. The by-hand checks above were not completed before
removal.

1. **Merge `swift-port` into `master`.** Both apps then live on `master`.
2. **Gaps:** none left (all ❌ closed on 2026-11-29). Re-check the
   checklist if the Python app gains features before removal.
3. **Switch:** use the Swift app only. `make swift-install` already installs
   it as `~/Applications/PicDB.app`; `make install` would put the Python
   app back.
4. **Tag the last Python state** on `master`: `git tag python-final`. Do it
   right before removal, so later Python fixes are included.
5. **Remove the Python app:**
   - Code and tests: `picdb/`, `start_picdb.py`, `test/*.py` and
     `test/__init__.py` (keep `test/cleardb.sql`)
   - Packaging: `Pipfile`, `Pipfile.lock` (untracked), `setup.py`,
     `MANIFEST.in`, `PicDB.spec`, `builder.sh`, `create_app.sh`,
     `.bumpversion.cfg`
   - Docs and resources: `docs/source/` and `docs/Makefile` (Sphinx API
     docs), `README.rst`, `resrc/pylintrc`
   - Scripts: `scripts/update_picture_hashes.py`, `scripts/set_pypath.sh`,
     `scripts/start_npix.sh`
   - Logging: once the Python app is gone, the Swift app may take over
     `~/.picdb/picdb.log` (set `log.file`); `picdb_log.yaml` and the old
     `config_app.yaml` in `~/.picdb` are no longer read by anything
   - Makefile: the Python targets (`deps run test lint build install
     uninstall docs bump`); rename the `swift-*` targets to the plain names
6. **Rewrite the docs:** `README.md`, `CLAUDE.md`, and
   `.github/copilot-instructions.md` with `.github/skills/*`, which all
   describe the Python code. Fold `swift/README.md` into `README.md`.
7. **Optional:** move `swift/` to the repository root. Only
   `swift/Scripts/build_app.sh`, `bump_version.sh` and the Makefile refer
   to the `swift/` paths.

Keep: `scripts/*.sql`, `test/cleardb.sql`, `docs/db_er.*`,
`docs/swift_migration_assessment.md`, `resrc/Icon.icns`, `LICENSE.txt`.
