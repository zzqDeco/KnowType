#!/usr/bin/env bash

knowtype_diagnostics_tool() {
  local root_dir="$1"
  local scripts_dir="${2:-$root_dir/scripts}"
  local configuration="${CONFIGURATION:-debug}"
  local tool_path="${KNOWTYPE_DIAGNOSTICS_TOOL:-}"

  if [[ -z "$tool_path" && -x "$scripts_dir/bin/knowtype-diagnostics-tool" ]]; then
    tool_path="$scripts_dir/bin/knowtype-diagnostics-tool"
  fi

  if [[ -z "$tool_path" ]]; then
    swift build --package-path "$root_dir" --configuration "$configuration" --product knowtype-diagnostics-tool >&2
    local bin_dir
    bin_dir="$(swift build --package-path "$root_dir" --configuration "$configuration" --show-bin-path 2>/dev/null)"
    tool_path="$bin_dir/knowtype-diagnostics-tool"
    if [[ ! -x "$tool_path" ]]; then
      echo "error: KnowType diagnostics helper is missing or not executable: $tool_path" >&2
      return 1
    fi
    if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
      codesign --force --sign "$CODESIGN_IDENTITY" "$tool_path" >/dev/null
    fi
  elif [[ ! -x "$tool_path" ]]; then
    echo "error: KnowType diagnostics helper is missing or not executable: $tool_path" >&2
    return 1
  fi

  printf '%s\n' "$tool_path"
}
