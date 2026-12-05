#!/usr/bin/env bash
# sh_safe_file_deleter.sh
#
# A small library for moving files into a trash directory with metadata so they
# can be restored later. It avoids permanent deletion and keeps a simple JSON
# metadata file next to each trashed file.
#
# The trash root defaults to "$HOME/.local/share/sh_safe_file_deleter" but can be
# overridden by setting SFD_TRASH_DIR before sourcing or by calling
# sfd_set_trash_dir.
#
# All functions write to stdout only when they need to return data. Errors are
# written to stderr and cause a non-zero exit unless noted otherwise.

set -euo pipefail

# Default trash directory. Use XDG_DATA_HOME if set, else fall back to HOME.
if [[ -n "${XDG_DATA_HOME:-}" ]]; then
  SFD_TRASH_DIR="${XDG_DATA_HOME}/sh_safe_file_deleter"
else
  SFD_TRASH_DIR="${HOME:-.}/.local/share/sh_safe_file_deleter"
fi

# sfd_set_trash_dir DIR
#
# Override the trash directory. The directory is created on demand by sfd_delete.
sfd_set_trash_dir() {
  local dir="$1"
  if [[ -z "$dir" ]]; then
    echo "sfd_set_trash_dir: empty directory" >&2
    return 1
  fi
  SFD_TRASH_DIR="$dir"
}

# sfd_trash_dir
#
# Print the current trash directory.
sfd_trash_dir() {
  printf '%s\n' "$SFD_TRASH_DIR"
}

# _sfd_ensure_trash
#
# Create the trash directory if it does not exist. Internal helper.
_sfd_ensure_trash() {
  if [[ ! -d "$SFD_TRASH_DIR" ]]; then
    mkdir -p "$SFD_TRASH_DIR"
  fi
}

# _sfd_json_escape STRING
#
# Escape a string for inclusion in a JSON string literal. We only handle the
# characters that can appear in a filesystem path on common systems: backslash,
# double quote, and control characters. This is deliberately minimal because the
# metadata file is read back by this same library, not by a general JSON parser.
_sfd_json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# _sfd_json_unescape STRING
#
# Reverse of _sfd_json_escape for the subset we produce.
_sfd_json_unescape() {
  local s="$1"
  s="${s//\\n/$'\n'}"
  s="${s//\\r/$'\r'}"
  s="${s//\\t/$'\t'}"
  s="${s//\\\"/\"}"
  s="${s//\\\\/\\}"
  printf '%s' "$s"
}

# _sfd_metadata_path ID
#
# Print the path to the metadata file for a given id.
_sfd_metadata_path() {
  printf '%s/%s.json\n' "$SFD_TRASH_DIR" "$1"
}

# _sfd_payload_path ID
#
# Print the path to the stored file for a given id.
_sfd_payload_path() {
  printf '%s/%s\n' "$SFD_TRASH_DIR" "$1"
}

# sfd_delete PATH
#
# Move PATH into the trash directory and write metadata. Prints the generated id
# on success. The id is a timestamp plus the basename, which is unique enough for
# interactive use and keeps the metadata human-readable. If PATH does not exist,
# returns 1.
sfd_delete() {
  local src="$1"
  if [[ -z "$src" ]]; then
    echo "sfd_delete: missing path" >&2
    return 1
  fi
  if [[ ! -e "$src" ]]; then
    echo "sfd_delete: no such file or directory: $src" >&2
    return 1
  fi
  _sfd_ensure_trash

  local base
  base="$(basename -- "$src")"
  # Use nanoseconds when available for uniqueness; otherwise seconds.
  local stamp
  stamp="$(date +%s%N 2>/dev/null || date +%s)"
  local id="${stamp}_${base}"

  # Avoid collision if the same file is deleted twice in the same nanosecond
  # (unlikely but possible in tests). Append a counter.
  local counter=0
  while [[ -e "$(_sfd_payload_path "$id")" || -e "$(_sfd_metadata_path "$id")" ]]; do
    counter=$((counter + 1))
    id="${stamp}_${counter}_${base}"
  done

  local dest
  dest="$(_sfd_payload_path "$id")"
  local meta
  meta="$(_sfd_metadata_path "$id")"

  mv -- "$src" "$dest"

  local abs_src
  # Resolve to an absolute path before the move so restore can return it.
  # realpath is not guaranteed to exist, so we use pwd and manual joining.
  if [[ "$src" = /* ]]; then
    abs_src="$src"
  else
    abs_src="$(pwd)/$src"
  fi

  local esc_src esc_id
  esc_src="$(_sfd_json_escape "$abs_src")"
  esc_id="$(_sfd_json_escape "$id")"

  printf '{"id":"%s","original_path":"%s"}\n' "$esc_id" "$esc_src" > "$meta"

  printf '%s\n' "$id"
}

# sfd_list
#
# Print one id per line for every item currently in the trash. Sorted for
# deterministic output. If the trash directory does not exist, prints nothing.
sfd_list() {
  if [[ ! -d "$SFD_TRASH_DIR" ]]; then
    return 0
  fi
  local f
  # Only metadata files are considered entries; payload files without metadata
  # are ignored because they cannot be restored.
  for f in "$SFD_TRASH_DIR"/*.json; do
    [[ -e "$f" ]] || continue
    local id
    id="$(basename -- "$f" .json)"
    printf '%s\n' "$id"
  done | sort
}

# _sfd_read_original ID
#
# Print the original_path field from the metadata for ID. Returns 1 if the
# metadata is missing or malformed.
_sfd_read_original() {
  local id="$1"
  local meta
  meta="$(_sfd_metadata_path "$id")"
  if [[ ! -f "$meta" ]]; then
    echo "_sfd_read_original: no metadata for $id" >&2
    return 1
  fi
  local content
  content="$(cat -- "$meta")"
  # Extract the value of "original_path". The metadata is generated by this
  # library, so the format is predictable: {"id":"...","original_path":"..."}
  local prefix='{"id":"'
  local middle='","original_path":"'
  local suffix='"}'
  if [[ "$content" != "$prefix"*"$middle"*"$suffix" ]]; then
    echo "_sfd_read_original: malformed metadata for $id" >&2
    return 1
  fi
  local rest="${content#"$prefix"}"
  rest="${rest%"$suffix"}"
  local escaped="${rest#*"$middle"}"
  _sfd_json_unescape "$escaped"
}

# sfd_restore ID [DEST]
#
# Move the trashed item ID back to its original path, or to DEST if given. The
# metadata file is removed. Returns 1 if ID is unknown or the destination already
# exists.
sfd_restore() {
  local id="$1"
  local dest="${2:-}"
  if [[ -z "$id" ]]; then
    echo "sfd_restore: missing id" >&2
    return 1
  fi
  local payload
  payload="$(_sfd_payload_path "$id")"
  if [[ ! -e "$payload" ]]; then
    echo "sfd_restore: unknown id: $id" >&2
    return 1
  fi
  local original
  original="$(_sfd_read_original "$id")" || return 1
  if [[ -z "$dest" ]]; then
    dest="$original"
  fi
  if [[ -e "$dest" ]]; then
    echo "sfd_restore: destination exists: $dest" >&2
    return 1
  fi
  # Ensure parent directory exists. This mirrors the common expectation that
  # restoring recreates missing directories rather than failing.
  local parent
  parent="$(dirname -- "$dest")"
  if [[ ! -d "$parent" ]]; then
    mkdir -p "$parent"
  fi
  mv -- "$payload" "$dest"
  rm -f -- "$(_sfd_metadata_path "$id")"
}

# sfd_purge ID
#
# Permanently remove the trashed item ID. Returns 1 if ID is unknown.
sfd_purge() {
  local id="$1"
  if [[ -z "$id" ]]; then
    echo "sfd_purge: missing id" >&2
    return 1
  fi
  local payload
  payload="$(_sfd_payload_path "$id")"
  local meta
  meta="$(_sfd_metadata_path "$id")"
  if [[ ! -e "$payload" && ! -e "$meta" ]]; then
    echo "sfd_purge: unknown id: $id" >&2
    return 1
  fi
  rm -f -- "$payload" "$meta"
}

# sfd_original_path ID
#
# Print the original path recorded for ID. Useful for scripts that want to
# inspect before restoring.
sfd_original_path() {
  local id="$1"
  if [[ -z "$id" ]]; then
    echo "sfd_original_path: missing id" >&2
    return 1
  fi
  _sfd_read_original "$id"
}
