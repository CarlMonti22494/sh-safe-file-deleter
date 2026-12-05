# sh-safe-file-deleter

A small Bash library that moves files into a trash directory with metadata so they can be restored instead of permanently removed.

## Usage

```bash
source /path/to/sh_safe_file_deleter.sh

# Optional: choose where trashed files live.
sfd_set_trash_dir "$HOME/.trash"

# Delete a file (moves it to the trash and prints an id).
id="$(sfd_delete ./notes.txt)"

# List what is in the trash.
sfd_list

# Inspect where an item came from.
sfd_original_path "$id"

# Restore it to its original location.
sfd_restore "$id"

# Or restore it somewhere else.
sfd_restore "$id" ./recovered/notes.txt

# Remove it permanently.
sfd_purge "$id"
```

## Why this exists

`rm` is final. Recovering a file after an accidental `rm` requires filesystem forensics or a backup that may not exist. This library gives you a middle ground: it moves the file into a trash directory and records enough metadata to put it back. The trade-off is that deleted files still occupy disk space until purged, and the metadata format is intentionally minimal (a single-line JSON object) rather than a general-purpose serialization format. That keeps the library dependency-free and readable, at the cost of not handling arbitrary nested JSON.

## Edge cases

- If the destination of a restore already exists, `sfd_restore` fails and leaves the trashed item untouched. It does not overwrite.
- Restoring recreates missing parent directories, which is convenient but means a typo in an explicit destination can create a directory tree.
- Item ids are derived from a timestamp plus the original basename. If two files with the same basename are deleted in the same nanosecond, a counter is appended to keep ids unique.
- The metadata file is written next to the payload and is removed on restore or purge. If you delete a metadata file by hand, the payload becomes unreachable through this library.

## API

- `sfd_set_trash_dir DIR` — set the trash directory.
- `sfd_trash_dir` — print the current trash directory.
- `sfd_delete PATH` — move PATH to the trash and print its id.
- `sfd_list` — print one id per line for every trashed item.
- `sfd_original_path ID` — print the original absolute path for ID.
- `sfd_restore ID [DEST]` — move ID back to its original path or to DEST.
- `sfd_purge ID` — permanently remove ID.
