#!/bin/sh
# Unit tests for lib/server-names.sh (no Docker required).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ROOT_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=lib/server-names.sh
. "$ROOT_DIR/lib/server-names.sh"

failed=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; failed=$((failed + 1)); }

# --- merge_env_server_names ---
if ! command -v jq >/dev/null 2>&1; then
  fail "jq" "jq is required for these tests"
  exit 1
fi

result=$(printf '%s' '["FOO=bar","SERVER_NAMES=oldserver"]' | merge_env_server_names "newserver")
expected='["FOO=bar","SERVER_NAMES=newserver"]'
if [ "$result" = "$expected" ]; then
  pass "merge_env_server_names replaces existing"
else
  fail "merge_env_server_names replaces existing" "got $result"
fi

result=$(printf '%s' '["FOO=bar"]' | merge_env_server_names "onlyserver")
expected='["FOO=bar","SERVER_NAMES=onlyserver"]'
if [ "$result" = "$expected" ]; then
  pass "merge_env_server_names appends missing"
else
  fail "merge_env_server_names appends missing" "got $result"
fi

# --- update_unraid_template_server_names ---
tmpdir=$(mktemp -d)
template="$tmpdir/my-GluetunVPN.xml"
cat > "$template" <<'EOF'
<?xml version="1.0"?>
<Container version="2">
  <Name>GluetunVPN</Name>
  <Config Name="VPN_SERVICE_PROVIDER" Target="VPN_SERVICE_PROVIDER" Default="custom" Type="Variable" Display="always">custom</Config>
  <Config Name="SERVER_NAMES" Target="SERVER_NAMES" Default="amsterdam441" Mode="" Description="PIA server hostname" Type="Variable" Display="always" Required="false" Mask="false">amsterdam441</Config>
  <Config Name="Other" Target="OTHER" Default="x" Type="Variable">x</Config>
</Container>
EOF

inode_before=$(ls -i "$template" | awk '{print $1}')
if update_unraid_template_server_names "$template" "Server-12642-7a"; then
  server_line=$(grep 'Target="SERVER_NAMES"' "$template")
  case "$server_line" in
    *Default=\"Server-12642-7a\"*\>Server-12642-7a\</Config\>*)
      pass "update_unraid_template_server_names updates Default and value"
      ;;
    *)
      fail "update_unraid_template_server_names updates Default and value" "line=$server_line"
      ;;
  esac
else
  fail "update_unraid_template_server_names updates Default and value" "helper returned error"
fi

# Single-file bind mounts cannot be renamed over, so the write must be in place
inode_after=$(ls -i "$template" | awk '{print $1}')
if [ "$inode_before" = "$inode_after" ]; then
  pass "update_unraid_template_server_names writes in place (bind-mount safe)"
else
  fail "update_unraid_template_server_names writes in place (bind-mount safe)" "inode $inode_before -> $inode_after"
fi

if [ "$(ls "$tmpdir")" = "my-GluetunVPN.xml" ]; then
  pass "update_unraid_template_server_names leaves no temp files beside template"
else
  fail "update_unraid_template_server_names leaves no temp files beside template" "dir=$(ls "$tmpdir")"
fi

# Ensure unrelated variable unchanged
if grep -q 'Target="OTHER"[^>]*>x</Config>' "$template"; then
  pass "update_unraid_template_server_names leaves other variables alone"
else
  fail "update_unraid_template_server_names leaves other variables alone" "template=$(cat "$template")"
fi

# Missing SERVER_NAMES should fail
cat > "$tmpdir/no-server.xml" <<'EOF'
<?xml version="1.0"?>
<Container version="2">
  <Config Name="FOO" Target="FOO" Default="bar" Type="Variable">bar</Config>
</Container>
EOF
if update_unraid_template_server_names "$tmpdir/no-server.xml" "x" 2>/dev/null; then
  fail "update_unraid_template_server_names missing var" "expected failure"
else
  pass "update_unraid_template_server_names missing var"
fi

rm -rf "$tmpdir"

if [ "$failed" -ne 0 ]; then
  printf '%s test(s) failed\n' "$failed" >&2
  exit 1
fi

printf 'All server-names tests passed\n'
