#!/bin/sh
# nut-manager-list-webhooks.sh - elenca le sezioni UCI "webhook" di nut_manager come array JSON.
# Stesso approccio (FunctionService + script shell) gia' usato e confermato funzionante per il
# tab Comandi, invece di una ConfigService "typed section" mai verificata su questo framework.
# "last_send_ts"/"last_send_rc" (colonna "Ultimo invio" della UI): letti dal file di stato scritto
# da nut-manager-send-webhook.sh in /var/run/nut-manager/last_send_<id> (vuoto/assente se il
# webhook non e' mai ancora partito).

json_escape() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

SECTION_IDS=$(uci show nut_manager 2>/dev/null | awk -F'=' '/=webhook$/{split($1,a,"."); print a[2]}')

printf '['
FIRST=1
for SID in $SECTION_IDS; do
	NAME=$(uci -q get "nut_manager.$SID.name")
	URL=$(uci -q get "nut_manager.$SID.url")
	ENABLED=$(uci -q get "nut_manager.$SID.enabled"); ENABLED="${ENABLED:-1}"
	MODE=$(uci -q get "nut_manager.$SID.trigger_mode"); MODE="${MODE:-time}"
	IVAL=$(uci -q get "nut_manager.$SID.interval_value"); IVAL="${IVAL:-15}"
	IUNIT=$(uci -q get "nut_manager.$SID.interval_unit"); IUNIT="${IUNIT:-minutes}"
	EVENTS=$(uci -q get "nut_manager.$SID.events")
	FIELDS=$(uci -q get "nut_manager.$SID.fields")
	SIGNAL_THRESHOLD=$(uci -q get "nut_manager.$SID.signal_threshold"); SIGNAL_THRESHOLD="${SIGNAL_THRESHOLD:-10}"
	DATALIMIT_MB=$(uci -q get "nut_manager.$SID.datalimit_mb"); DATALIMIT_MB="${DATALIMIT_MB:-0}"
	DATALIMIT_PERIOD=$(uci -q get "nut_manager.$SID.datalimit_period"); DATALIMIT_PERIOD="${DATALIMIT_PERIOD:-month}"
	LAST_TS=""; LAST_RC=""
	STATE_FILE="/var/run/nut-manager/last_send_${SID}"
	if [ -f "$STATE_FILE" ]; then
		LAST_LINE=$(cat "$STATE_FILE")
		LAST_TS="${LAST_LINE%%|*}"
		LAST_RC="${LAST_LINE#*|}"
		[ "$LAST_RC" = "$LAST_LINE" ] && LAST_RC=""
	fi
	if [ "$FIRST" = "1" ]; then FIRST=0; else printf ','; fi
	printf '{"id":"%s","name":"%s","url":"%s","enabled":"%s","trigger_mode":"%s","interval_value":"%s","interval_unit":"%s","events":"%s","fields":"%s","signal_threshold":"%s","datalimit_mb":"%s","datalimit_period":"%s","last_send_ts":"%s","last_send_rc":"%s"}' \
		"$(json_escape "$SID")" "$(json_escape "$NAME")" "$(json_escape "$URL")" "$(json_escape "$ENABLED")" \
		"$(json_escape "$MODE")" "$(json_escape "$IVAL")" "$(json_escape "$IUNIT")" "$(json_escape "$EVENTS")" "$(json_escape "$FIELDS")" \
		"$(json_escape "$SIGNAL_THRESHOLD")" "$(json_escape "$DATALIMIT_MB")" "$(json_escape "$DATALIMIT_PERIOD")" \
		"$(json_escape "$LAST_TS")" "$(json_escape "$LAST_RC")"
done
printf ']\n'
