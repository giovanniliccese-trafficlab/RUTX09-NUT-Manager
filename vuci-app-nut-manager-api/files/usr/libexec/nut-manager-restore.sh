#!/bin/sh
log() { logger -t nut-manager-restore "$1"; }
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER=$(uci -q get nut_manager.driver.driver)
[ -z "$DRIVER" ] && log "nessun driver in config" && echo "NO_DRIVER_IN_CONFIG" && exit 1
"$SCRIPT_DIR/nut-manager-fix-acl.sh"
"$SCRIPT_DIR/nut-manager-install.sh" "$DRIVER" || { echo "INSTALL_FAILED"; exit 1; }
"$SCRIPT_DIR/nut-manager-apply.sh"   || { echo "APPLY_FAILED"; exit 1; }
echo "OK"; exit 0
