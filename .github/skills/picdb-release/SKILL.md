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

PicDB tracks version metadata across several synchronized files:
1. `.bumpversion.cfg` (`current_version` source of truth)
2. `setup.py`
3. `docs/source/conf.py`
4. `PicDB.spec`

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
