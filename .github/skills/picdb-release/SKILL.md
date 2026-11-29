---
name: picdb-release
description: 'Release management, version bumping and macOS app packaging for PicDB. Use when releasing a new version with make bump, building and installing PicDB.app, or changing Info.plist, signing or the version file.'
user-invocable: true
---

# PicDB Release

## Version
- Single source: `swift/Config/Version.xcconfig`, with `MARKETING_VERSION`
  (x.y.z) and `CURRENT_PROJECT_VERSION` (build number).
- `make bump` (default patch), `make bump PART=minor|major` or
  `make bump VERSION=x.y.z` runs `swift/Scripts/bump_version.sh`:
  - sets the version and raises the build number
  - commits and tags `swift-vX.Y.Z`
  - refuses a dirty working tree
- Push the tag with the branch when publishing:
  `git push github master --tags`.

## Packaging
- `make app` runs `swift/Scripts/build_app.sh`:
  - release build of the `PicDB` product
  - `Info.plist` from `swift/Packaging/Info.plist`, with the versions from
    the xcconfig
  - `resrc/Icon.icns` and the default `config_app.yaml` into
    `Contents/Resources`
  - ad-hoc `codesign` and `codesign --verify --strict`
- `make install` copies it to `~/Applications/PicDB.app`, and
  `make uninstall` removes it.
- The app reads its version from `Info.plist` (`PicDBVersion`); unpackaged
  runs show "dev".
- Distributing beyond this Mac needs a Developer ID certificate and
  notarization (not set up).

## Checklist
1. `make test` passes.
2. `make bump ...`
3. `make install`; start it once and check the version in the status bar
   and the start line in `~/.picdb/picdb_swift.log`.
4. Push branch and tag.
