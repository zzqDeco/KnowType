#!/usr/bin/env bash

knowtype_inputsource_tool() {
  local root_dir="$1"
  local scripts_dir="${2:-}"
  local bundle_path="${3:-${KNOWTYPE_BUNDLE_PATH:-}}"
  local configuration="${CONFIGURATION:-debug}"
  local tool_path="${KNOWTYPE_INPUTSOURCE_TOOL:-}"

  if [[ -z "$tool_path" ]]; then
    if [[ -n "$bundle_path" && -x "$bundle_path/Contents/Helpers/knowtype-inputsource-tool" ]]; then
      tool_path="$bundle_path/Contents/Helpers/knowtype-inputsource-tool"
    elif [[ -x "$root_dir/Contents/Helpers/knowtype-inputsource-tool" ]]; then
      tool_path="$root_dir/Contents/Helpers/knowtype-inputsource-tool"
    elif [[ -n "$scripts_dir" && -x "$scripts_dir/bin/knowtype-inputsource-tool" ]]; then
      tool_path="$scripts_dir/bin/knowtype-inputsource-tool"
    elif [[ -x "$root_dir/scripts/bin/knowtype-inputsource-tool" ]]; then
      tool_path="$root_dir/scripts/bin/knowtype-inputsource-tool"
    fi
  fi

  if [[ -z "$tool_path" && -f "$root_dir/Package.swift" ]]; then
    if swift build --package-path "$root_dir" --configuration "$configuration" --product knowtype-inputsource-tool >&2; then
      local bin_dir
      bin_dir="$(swift build --package-path "$root_dir" --configuration "$configuration" --show-bin-path 2>/dev/null)" || bin_dir=""
      if [[ -n "$bin_dir" && -x "$bin_dir/knowtype-inputsource-tool" ]]; then
        tool_path="$bin_dir/knowtype-inputsource-tool"
        if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
          codesign --force --sign "$CODESIGN_IDENTITY" "$tool_path" >/dev/null || return 1
        fi
      fi
    fi
  fi

  if [[ -z "$tool_path" ]]; then
    if [[ -x "/Library/Input Methods/KnowType.app/Contents/Helpers/knowtype-inputsource-tool" ]]; then
      tool_path="/Library/Input Methods/KnowType.app/Contents/Helpers/knowtype-inputsource-tool"
    elif [[ -x "$HOME/Library/Input Methods/KnowType.app/Contents/Helpers/knowtype-inputsource-tool" ]]; then
      tool_path="$HOME/Library/Input Methods/KnowType.app/Contents/Helpers/knowtype-inputsource-tool"
    fi
  fi

  if [[ -z "$tool_path" || ! -x "$tool_path" ]]; then
    echo "error: KnowType input-source helper is missing or not executable: ${tool_path:-<not found>}" >&2
    return 1
  fi

  printf '%s\n' "$tool_path"
}
