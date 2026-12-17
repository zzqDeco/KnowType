#!/usr/bin/env bash

knowtype_inputsource_tool() {
  local root_dir="$1"
  local scripts_dir="${2:-}"
  local configuration="${CONFIGURATION:-debug}"
  local tool_path="${KNOWTYPE_INPUTSOURCE_TOOL:-}"

  if [[ -z "$tool_path" ]]; then
    if [[ -n "$scripts_dir" && -x "$scripts_dir/bin/knowtype-inputsource-tool" ]]; then
      tool_path="$scripts_dir/bin/knowtype-inputsource-tool"
    elif [[ -x "$root_dir/Scripts/bin/knowtype-inputsource-tool" ]]; then
      tool_path="$root_dir/Scripts/bin/knowtype-inputsource-tool"
    elif [[ -x "$root_dir/scripts/bin/knowtype-inputsource-tool" ]]; then
      tool_path="$root_dir/scripts/bin/knowtype-inputsource-tool"
    fi
  fi

  if [[ -z "$tool_path" ]]; then
    swift build --package-path "$root_dir" --configuration "$configuration" --product knowtype-inputsource-tool >&2 || return 1
    local bin_dir
    bin_dir="$(swift build --package-path "$root_dir" --configuration "$configuration" --show-bin-path 2>/dev/null)" || return 1
    if [[ -z "$bin_dir" ]]; then
      echo "error: swift build --show-bin-path returned an empty path" >&2
      return 1
    fi
    tool_path="$bin_dir/knowtype-inputsource-tool"
    if [[ ! -x "$tool_path" ]]; then
      echo "error: KnowType input-source helper is missing or not executable: $tool_path" >&2
      return 1
    fi
    if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
      codesign --force --sign "$CODESIGN_IDENTITY" "$tool_path" >/dev/null || return 1
    fi
  elif [[ ! -x "$tool_path" ]]; then
    echo "error: KnowType input-source helper is missing or not executable: $tool_path" >&2
    return 1
  fi

  printf '%s\n' "$tool_path"
}
