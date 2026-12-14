# ManagedLexiconPack

`ManagedLexiconPack.swift` owns license-aware local dictionary pack installation.

- `ManagedLexiconPack` describes a pinned source URL, SHA256, output filename, license, and source format.
- `RimeDictionaryConverter` strips UTF-8 BOM, normalizes CRLF/CR line endings, filters weights to finite positive values so `inf`/`NaN`/`<= 0` rows cannot collapse confidence normalization, and converts Rime `.dict.yaml` rows into KnowType TSV without importing the source dictionary into the repository.
- `ManagedLexiconPackInstaller` validates single-segment distinct filenames (rejecting traversal, separators, and duplicate output/metadata names), rejects active/dangling symlinks and directories via `attributesOfItem(atPath:)`, downloads, verifies SHA256, converts, and transactionally stages and publishes TSV plus `*.metadata.json` with backup and rollback on publish failure.
- `InstalledLexiconPackMetadata` records source, version, checksum, license, entry count, output file, and install date for settings display.

The installer is explicit-user-action infrastructure. It should not silently download dictionaries during input-method startup.
