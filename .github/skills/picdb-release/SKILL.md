---
name: picdb-release
description: 'Release management, version bumping, macOS app packaging and GitHub releases for PicDB. Use when releasing a new version with make bump, building and installing PicDB.app, publishing a GitHub release, or changing Info.plist, signing or the version file.'
user-invocable: true
---

# PicDB Release

## Version
- Single source: `swift/Config/Version.xcconfig`, with `MARKETING_VERSION`
  (x.y.z) and `CURRENT_PROJECT_VERSION` (build number).
- `make bump` (default patch), `make bump PART=minor|major` or
  `make bump VERSION=x.y.z` runs `swift/Scripts/bump_version.sh`:
  - sets the version and raises the build number
  - commits and tags `vX.Y.Z` (releases before 2.2.0: `swift-vX.Y.Z`)
  - refuses a dirty working tree
- Push the branch and only the new tag when publishing:
  `git push github master "vX.Y.Z"`. Not `--tags`: it would also push old
  local tags that are not on GitHub.

## Packaging
- `make app` runs `swift/Scripts/build_app.sh`:
  - release build of the `PicDB` product
  - `Info.plist` from `swift/Packaging/Info.plist`, with the versions from
    the xcconfig
  - `resrc/Icon.icns` into `Contents/Resources`
  - `codesign --options runtime` (hardened runtime) with
    `PICDB_SIGN_IDENTITY`, or ad hoc without it, then
    `codesign --verify --strict` and a check for the runtime flag; macOS
    enforces the hardened runtime only with a certificate
- `make install` copies it to `~/Applications/PicDB.app` and builds
  `picdb-tool` into `~/.local/bin`; `make uninstall` removes both.
- The app reads its version from `Info.plist` (`PicDBVersion`); unpackaged
  runs show "dev".
- Distributing beyond this Mac needs a Developer ID certificate and
  notarization (not set up).

## GitHub release
- Never attach or bundle the face recognition model (non-commercial
  license) or the content models. Name new `scripts/migrate_*.sql` and
  other scripts users must run (e.g. `create_app_role.sql`) in the notes.
- Publish a release for the pushed tag `vX.Y.Z` in `stbraun/picdb`
  (remote `github`), titled `PicDB X.Y.Z`, with the zipped app attached.
- Release notes: for people browsing the repository, from
  `git log --oneline v<previous>..vX.Y.Z`. Sections *New*,
  *Changed* and *Installing*. The Installing section names the
  requirements (macOS 15+, PostgreSQL), the prebuilt zip with the Gatekeeper
  step (ad-hoc signed, not notarized: Control-click › Open on first start,
  or allow it in System Settings › Privacy & Security), and `make install`.
- Zip the app built by `make install` with `ditto`, which keeps the
  signature intact (`zip` can break it), and check the unpacked copy:

  ```bash
  V=X.Y.Z
  ditto -c -k --sequesterRsrc --keepParent swift/dist/PicDB.app "PicDB-$V.zip"
  mkdir ziptest && ditto -x -k "PicDB-$V.zip" ziptest \
      && codesign --verify --strict ziptest/PicDB.app
  ```

  Keep the zip and notes out of the repository (temporary directory).
- Create the release on the existing tag, attach the zip, then check that
  the downloaded asset has the same SHA-256 as the local zip:

  ```bash
  gh release create "v$V" --repo stbraun/picdb --verify-tag --latest \
      --title "PicDB $V" --notes-file notes.md
  gh release upload "v$V" --repo stbraun/picdb \
      "PicDB-$V.zip#PicDB.app for macOS 15+ (ad-hoc signed)"
  gh release download "v$V" --repo stbraun/picdb --pattern "PicDB-$V.zip" \
      --output downloaded.zip && shasum -a 256 "PicDB-$V.zip" downloaded.zip
  ```

- Fix the notes later with `gh release edit "v$V" --notes-file notes.md`.

## Checklist
1. `make test` passes.
2. Docs are updated for all changes since the last release
   (`git log --oneline v<previous>..HEAD`): `README.md`, `CLAUDE.md`,
   `.github/copilot-instructions.md`, `.github/skills/*`, the Help text
   (`swift/Sources/PicDBUI/HelpContent.swift`) and stale notes in `docs/`.
   If the schema changed (`scripts/setup_db.sql`, new `scripts/migrate_*.sql`),
   update all three ER diagrams: the Mermaid diagram in the README's
   *Database* section, the one in `docs/db_er.md`, and the hand-drawn
   `docs/db_er.svg` (render it to check the layout, e.g. `qlmanage -t`).
   Compare their tables and columns with `setup_db.sql`.
   Commit them before bumping, so the tag includes them.
3. `make bump ...`
4. `make install`; start it once and check the version in the status bar
   and the start line in `~/.picdb/picdb_swift.log`.
5. Push branch and the new tag (`git push github master "vX.Y.Z"`).
6. GitHub release with notes and `PicDB-X.Y.Z.zip` (see above).
