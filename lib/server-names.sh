#!/bin/sh
# Pure helpers for SERVER_NAMES sync (safe to source in unit tests).
# Compatible with Alpine /bin/sh and BusyBox tools.

# Merge SERVER_NAMES into a JSON env array (stdin -> stdout).
# Usage: printf '%s' '["A=1","SERVER_NAMES=old"]' | merge_env_server_names "newserver"
merge_env_server_names() {
  new_server="$1"
  if ! command -v jq >/dev/null 2>&1; then
    echo "jq is required for merge_env_server_names" >&2
    return 1
  fi
  jq -c --arg s "$new_server" '
    (map(select(startswith("SERVER_NAMES=") | not)))
    + (if ($s | length) > 0 then ["SERVER_NAMES=\($s)"] else [] end)
  '
}

# Update SERVER_NAMES in an Unraid DockerMan template XML.
# Updates Type="Variable" Config nodes whose Target or Name is SERVER_NAMES:
# - element text content (current value)
# - Default attribute when present
# Usage: update_unraid_template_server_names "/path/to/my-GluetunVPN.xml" "amsterdam441"
update_unraid_template_server_names() {
  template_path="$1"
  new_server="$2"

  if [ -z "$template_path" ] || [ -z "$new_server" ]; then
    return 1
  fi
  if [ ! -f "$template_path" ]; then
    echo "Unraid template not found: $template_path" >&2
    return 1
  fi

  # Reject characters that would break XML attribute/text replacement
  case "$new_server" in
    *[\<\>\"\'\&]*)
      echo "SERVER_NAMES contains XML-unsafe characters: $new_server" >&2
      return 1
      ;;
  esac

  # The template is usually a single-file bind mount, which cannot be replaced
  # by rename (EBUSY). Build in /tmp and write back in place to keep the inode.
  tmp=$(mktemp "${TMPDIR:-/tmp}/unraid-template.XXXXXX") || return 1
  updated=0

  # Process line-by-line with POSIX tools (BusyBox-safe).
  # Unraid Variable configs are typically a single line:
  # <Config Name="SERVER_NAMES" Target="SERVER_NAMES" Default="old" Type="Variable" ...>old</Config>
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *Type=\"Variable\"*)
        case "$line" in
          *Target=\"SERVER_NAMES\"*|*Name=\"SERVER_NAMES\"*)
            # Update Default="..."
            case "$line" in
              *Default=\"*)
                line=$(printf '%s\n' "$line" | sed "s/Default=\"[^\"]*\"/Default=\"$new_server\"/")
                ;;
            esac
            # Update >value</Config>
            case "$line" in
              *\</Config\>*)
                line=$(printf '%s\n' "$line" | sed "s/>[^<]*<\/Config>/>$new_server<\/Config>/")
                ;;
            esac
            updated=1
            ;;
        esac
        ;;
    esac
    printf '%s\n' "$line"
  done < "$template_path" > "$tmp"

  if [ "$updated" -eq 0 ]; then
    rm -f "$tmp"
    echo "No SERVER_NAMES Variable found in template: $template_path" >&2
    return 1
  fi

  if ! cat "$tmp" > "$template_path"; then
    rm -f "$tmp"
    echo "Failed to write Unraid template: $template_path" >&2
    return 1
  fi
  rm -f "$tmp"
  return 0
}
