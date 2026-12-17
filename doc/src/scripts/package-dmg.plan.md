# scripts/package-dmg.sh

## Responsibility

Builds the Developer Preview DMG used as KnowType's default GitHub Release
download while Developer ID notarization is unavailable.

## Behavior Notes

- The script builds `KnowType.app`, `knowtype-inputsource-tool`, and
  `knowtype-diagnostics-tool` (`KnowTypePreferencePane` is retired), serializes
  `release-manifest-dmg.json` with `python3` (`json.dump`), and stages them under a
  self-contained DMG root.
- The DMG contains `Install KnowType.command`, `Uninstall KnowType.command`,
  `Payload/`, `Resources/release-manifest.json`, `Scripts/`, and
  `README_FIRST.txt`.
- The packaged `Scripts/lib/` includes `diagnostics-tool.sh` alongside the
  prebuilt `knowtype-diagnostics-tool` binary so text and JSON diagnostics share
  the exact same Swift `InstallationDiagnosticsSnapshot` parsing and endpoint
  redaction outside the repo.
- The install command calls `scripts/install-inputmethod.sh --from-dmg-payload`
  from inside the mounted image and records `source=dmg-dev-preview`.
  This self-contained path reads version/provenance from the payload and release
  manifest rather than requiring source-tree plist files. Manifest `tag` prefers
  `KNOWTYPE_RELEASE_TAG` and normalizes `release/vX.Y.Z` branch refs to `vX.Y.Z`.
  It inherits the installer boundary: no input-method host launch, no automatic
  typing probe, and no Rime/user-profile initialization during install.
- The DMG is ad-hoc signed/not notarized. Gatekeeper rejection is expected for
  this preview channel and must not be described as a trusted production
  installer.
- The checksum file uses the DMG basename so `shasum -a 256 -c *.sha256` works
  in a normal download directory.

## Tests

- `scripts/package-dmg.sh --version 0.2.1 --build 1 --configuration release`
- `hdiutil verify dist/release/KnowType-v0.2.1-macos-dev-preview.dmg`
- `shasum -a 256 -c dist/release/KnowType-v0.2.1-macos-dev-preview.dmg.sha256`
- `./scripts/smoke-inputmethod-install.sh`
