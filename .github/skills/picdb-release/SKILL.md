---
name: picdb-release
description: 'Release management, version bumping, documentation updates, and macOS app bundling for PicDB. Use when releasing new versions with bumpversion, updating release notes, or packaging PyInstaller app bundles.'
user-invocable: true
---

# PicDB Release, Packaging & Documentation

## When to Use
- Bumping version numbers for a new release.
- Packaging macOS application bundle via PyInstaller.
- Building and updating Sphinx documentation.

## Version Management with `bumpversion`

`.bumpversion.cfg` holds the source of truth (`current_version`) and lists
the files bumpversion rewrites:
1. `setup.py`
2. `docs/source/conf.py`
3. `PicDB.spec`

### Workflow
Always use `pipenv run bumpversion`:

```bash
# Bump patch version (e.g. 1.9.0 -> 1.9.1)
pipenv run bumpversion patch --tag

# Bump minor version (e.g. 1.9.0 -> 1.10.0)
pipenv run bumpversion minor --tag

# Bump major version (e.g. 1.9.0 -> 2.0.0)
pipenv run bumpversion major --tag
```

After bumping, update `docs/source/release-notes.rst` with the release notes and push the Git tag:

```bash
git push --tags
```

## Packaging Metadata (`setup.py`)

- `install_requires` must match the `[packages]` section of the `Pipfile`
  (runtime dependencies only; build and test tools stay in `[dev-packages]`).
- `scripts=` may only list files that exist; update it when a script is
  added or removed.
- Do not use the deprecated `requires=` field: it only accepts module names,
  rejects distributions like `psd-tools`, and makes `setup.py` unusable.
- Verify before releasing:

```bash
pipenv run python setup.py --version
pipenv run pytest -q && psql -U sb -d pictest -p 5432 -f test/cleardb.sql
```

- If the release includes schema changes, list the `scripts/migrate_*.sql`
  files to run in the release notes.

## macOS Application Bundling

PyInstaller scripts build the macOS `.app` bundle:

- `./create_app.sh`: builds the application bundle using `PicDB.spec`.
- `./create_app.sh -n`: generates a fresh `PicDB.spec` from `start_picdb.py`.
- `./builder.sh build`: runs the full build workflow.
- `./builder.sh doc`: generates Sphinx HTML documentation under `docs/build/`.

## Building Sphinx Documentation

```bash
sphinx-build -b html docs/source docs/build
```
