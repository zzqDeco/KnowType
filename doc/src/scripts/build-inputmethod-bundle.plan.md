# scripts/build-inputmethod-bundle.sh

## Responsibility

Builds the local `dist/KnowType.app` InputMethodKit bundle from SwiftPM
products and repository resources.

## Boundaries

- It packages the development bundle; it is not a notarized installer.
- Input-source selection and installation are handled by separate scripts.

## Behavior Notes

- The bundle explicitly copies only the required production SwiftPM resource
  bundles (`KnowType_KnowTypeCore.bundle` and `KnowType_KnowTypeSettingsUI.bundle`)
  via `copy_swiftpm_resource_bundle` and fails if either is missing, preventing
  test resource bundles such as `KnowType_KnowTypeInputMethodTests.bundle` from
  entering `dist/KnowType.app/Contents/Resources/`.
- Signing identity lookup guards `security find-identity` with `|| true` so
  locked or absent keychains fall back cleanly to ad-hoc signing under
  `set -euo pipefail`.
- Bundle metadata should match the IMK frontend shape documented in local
  acceptance docs.
- `--version` and `--build` override the copied `Info.plist` before signing so
  release artifacts can carry tag and CI build metadata without mutating source
  plists. Local `--with-prefpane` installs pass the same resolved values to this
  builder and `build-preference-pane.sh`.
- If `Vendor/Rime` exists, the script copies `librime.1.dylib`, Rime plugins,
  and shared data into the app bundle before signing. `KnowTypeInputMethodApp`
  is linked with `@loader_path/../Frameworks` in SwiftPM so packaging does not
  depend on mutating the Mach-O executable with `install_name_tool`.
- The required Rime rpath is verified before signing. A missing rpath aborts
  packaging instead of producing a bundle that cannot load native Rime.
- CI smoke checks this script without installing the bundle.

## Tests

- `scripts/smoke-inputmethod-install.sh`
- `swift test` for bundle metadata tests
