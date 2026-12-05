#!/usr/bin/env bash
# test_sh_safe_file_deleter.sh
#
# Tests for sh_safe_file_deleter.sh. Run with: bash test_sh_safe_file_deleter.sh

set -euo pipefail

# Locate the library relative to this test script.
SCRIPT_DIR="$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sh_safe_file_deleter.sh
source "$SCRIPT_DIR/sh_safe_file_deleter.sh"

# assert_eq EXPECTED ACTUAL LABEL
assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok - %s\n' "$label"
  else
    printf 'not ok - %s\n' "$label"
    printf '  expected: %q\n' "$expected"
    printf '  actual:   %q\n' "$actual"
    exit 1
  fi
}

# assert_true COMMAND...
assert_true() {
  local label="$1"
  shift
  if "$@"; then
    printf 'ok - %s\n' "$label"
  else
    printf 'not ok - %s\n' "$label"
    exit 1
  fi
}

# assert_false COMMAND...
assert_false() {
  local label="$1"
  shift
  if "$@"; then
    printf 'not ok - %s\n' "$label"
    exit 1
  else
    printf 'ok - %s\n' "$label"
  fi
}

# Create a temporary workspace and point the library at an isolated trash dir.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
sfd_set_trash_dir "$WORK/trash"

# Test: trash dir starts absent and sfd_trash_dir reports it.
assert_eq "$WORK/trash" "$(sfd_trash_dir)" "trash dir is configurable"
assert_false "trash dir does not exist yet" test -d "$WORK/trash"

# Test: deleting a file moves it and prints an id.
printf 'hello\n' > "$WORK/a.txt"
id_a="$(sfd_delete "$WORK/a.txt")"
assert_true "delete returns non-empty id" test -n "$id_a"
assert_false "source file is gone after delete" test -e "$WORK/a.txt"
assert_true "trash dir now exists" test -d "$WORK/trash"
assert_true "payload exists in trash" test -e "$WORK/trash/$id_a"
assert_true "metadata exists in trash" test -e "$WORK/trash/$id_a.json"
assert_eq "hello" "$(cat "$WORK/trash/$id_a")" "payload content preserved"

# Test: sfd_list shows the id.
assert_eq "$id_a" "$(sfd_list)" "list shows one id"

# Test: sfd_original_path returns the absolute original path.
assert_eq "$WORK/a.txt" "$(sfd_original_path "$id_a")" "original path recorded"

# Test: restore puts the file back.
sfd_restore "$id_a"
assert_true "file restored" test -e "$WORK/a.txt"
assert_eq "hello" "$(cat "$WORK/a.txt")" "restored content matches"
assert_false "payload removed after restore" test -e "$WORK/trash/$id_a"
assert_false "metadata removed after restore" test -e "$WORK/trash/$id_a.json"
assert_eq "" "$(sfd_list)" "list empty after restore"

# Test: restore to an explicit destination.
printf 'world\n' > "$WORK/b.txt"
id_b="$(sfd_delete "$WORK/b.txt")"
sfd_restore "$id_b" "$WORK/restored_b.txt"
assert_true "explicit destination restored" test -e "$WORK/restored_b.txt"
assert_eq "world" "$(cat "$WORK/restored_b.txt")" "explicit destination content"
assert_false "original b.txt not recreated" test -e "$WORK/b.txt"

# Test: deleting a nonexistent file fails.
assert_false "delete missing file fails" sfd_delete "$WORK/nope.txt"

# Test: restoring an unknown id fails.
assert_false "restore unknown id fails" sfd_restore "no_such_id"

# Test: restoring when destination exists fails and leaves trash intact.
printf 'keep\n' > "$WORK/c.txt"
id_c="$(sfd_delete "$WORK/c.txt")"
printf 'blocker\n' > "$WORK/c.txt"
assert_false "restore over existing file fails" sfd_restore "$id_c"
assert_eq "blocker" "$(cat "$WORK/c.txt")" "existing file untouched"
assert_true "trash payload still present" test -e "$WORK/trash/$id_c"
# Clean up the blocker so purge can be tested.
rm -f "$WORK/c.txt"

# Test: purge removes the item permanently.
sfd_purge "$id_c"
assert_false "payload gone after purge" test -e "$WORK/trash/$id_c"
assert_false "metadata gone after purge" test -e "$WORK/trash/$id_c.json"
assert_false "purge unknown id fails" sfd_purge "$id_c"

# Test: deleting a file with spaces and quotes in its name.
printf 'special\n' > "$WORK/weird \"name\".txt"
id_w="$(sfd_delete "$WORK/weird \"name\".txt")"
assert_eq "$WORK/weird \"name\".txt" "$(sfd_original_path "$id_w")" "special characters in path preserved"
sfd_restore "$id_w"
assert_true "special file restored" test -e "$WORK/weird \"name\".txt"
assert_eq "special" "$(cat "$WORK/weird \"name\".txt")" "special file content"

# Test: two deletions in quick succession get distinct ids even with same basename.
printf 'one\n' > "$WORK/dup.txt"
id1="$(sfd_delete "$WORK/dup.txt")"
printf 'two\n' > "$WORK/dup.txt"
id2="$(sfd_delete "$WORK/dup.txt")"
assert_true "ids differ for same basename" test "$id1" != "$id2"
assert_eq "one" "$(cat "$WORK/trash/$id1")" "first payload"
assert_eq "two" "$(cat "$WORK/trash/$id2")" "second payload"

# Test: list is sorted and contains both ids.
expected_list="$(printf '%s\n' "$id1" "$id2" | sort)"
assert_eq "$expected_list" "$(sfd_list)" "list sorted with two entries"

printf '1..%d\n' 25
printf '# all tests passed\n'
