# TraditionalInputLexiconFileSource

`TraditionalInputLexiconFileSource` loads local lexicon resources from disk.

- It infers `.json` and `.tsv` formats case-insensitively.
- It can load an explicit file list or scan one directory.
- Directory scans are sorted by filename for deterministic resource order.
- Hidden files, directories, symlinks to directories, and broken symlinks are skipped during directory scans by resolving symlinks and confirming `isRegularFile == true` before calling `isLexiconResourceFile`. Symlinks pointing to regular lexicon files remain supported.
- Known managed-pack metadata filenames are skipped so installed pack metadata is not parsed as dictionary JSON.
- Unsupported extensions and unreadable files are reported as diagnostics.
- Valid resources remain active when another file fails.

This type is the filesystem boundary. Parsing remains in `TraditionalInputLexiconResourceLoader`; multi-resource composition remains in `TraditionalInputLexiconCatalogLoader`.
