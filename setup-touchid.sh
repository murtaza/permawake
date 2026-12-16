#!/bin/bash
# One-time setup: lets PermaWake toggle sleep after a Touch ID check instead of a password prompt.
# Installs a sudoers rule that only allows `pmset -a disablesleep 0|1` without a password.
set -euo pipefail

RULE_FILE=/etc/sudoers.d/permawake
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

echo "$(whoami) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1" > "$TMP"

sudo visudo -cf "$TMP"
sudo install -m 0440 -o root -g wheel "$TMP" "$RULE_FILE"
echo "Installed $RULE_FILE. PermaWake will now use Touch ID."
echo "To undo: sudo rm $RULE_FILE"
