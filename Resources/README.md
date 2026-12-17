# KnowType Resources

This directory contains repository-level resources that are packaged into local
macOS development artifacts.

## Current Resources

- `InputMethod/Info.plist`: InputMethodKit bundle metadata used by
  `scripts/build-inputmethod-bundle.sh`.
- `InputMethod/KnowTypeInputMethodIcon.icns` and `.tiff`: local input-source
  icons.
- `InputMethod/en.lproj/InfoPlist.strings` and
  `InputMethod/zh-Hans.lproj/InfoPlist.strings`: localized input-source display
  metadata.

Rime shared schemas and dictionaries are prepared outside git under
`Vendor/Rime/share` via `scripts/prepare-rime-artifacts.sh` (the earlier
clean-room `seed.tsv` lexicon has been retired).

## Rules

- Do not commit third-party bulk dictionary data here.
- Input-method resources should remain small and auditable.
- When resource packaging changes, update the build scripts, acceptance docs,
  and source notes together.
