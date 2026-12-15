#!/bin/sh
# nut-manager-delete-webhook.sh <id>
log() { logger -t nut-manager-delete-webhook "$1"; }
ID="$1"
if [ -z "$ID" ]; then
	echo "ERRORE: id mancante"
	exit 1
fi
uci delete "nut_manager.${ID}" 2>/dev/null
uci commit nut_manager
rm -f "/var/run/nut-manager/last_send_${ID}" 2>/dev/null
log "webhook eliminato: $ID"
echo "OK"
exit 0
