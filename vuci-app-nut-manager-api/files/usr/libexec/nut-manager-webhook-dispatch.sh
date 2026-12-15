#!/bin/sh
# nut-manager-webhook-dispatch.sh - dispacciatore webhook, eseguito ogni minuto da cron
# (installato idempotente da nut-manager-apply.sh).
#
# SCELTA ARCHITETTURALE (vedi anche commento in testa a nut-manager-apply.sh): niente demone
# dedicato a precisione di secondi (granularita' minuti/ore, come confermato dall'utente) e
# niente dipendenza dal meccanismo NOTIFYCMD di upsmon (mai verificato come nut-monitor lo
# mappi da UCI, e per lo stesso motivo del bug "actions/instcmds" di upsd.users risolto per il
# tab Comandi, rischiamo di scrivere un'opzione che lo script ignora silenziosamente). Gli
# eventi li rileviamo qui per polling su "upsc", confrontando lo stato corrente con l'ultimo
# stato noto salvato su file (rilevamento "a fronte": scatta SOLO al cambio di stato, non ad
# ogni poll mentre lo stato resta invariato).
log() { logger -t nut-manager-webhook-dispatch "$1"; }
STATE_DIR="/var/run/nut-manager"
mkdir -p "$STATE_DIR"

# vedi nut-manager-list-commands.sh per il motivo (libupsclient.so.6 mai bridgeata a /usr/lib).
export LD_LIBRARY_PATH="/usr/local/usr/lib:${LD_LIBRARY_PATH}"

find_libexec() {
	for base in "" "/usr/local"; do
		[ -x "${base}/usr/libexec/$1" ] && echo "${base}/usr/libexec/$1" && return 0
	done; return 1
}
SEND_SCRIPT=$(find_libexec nut-manager-send-webhook.sh)
if [ -z "$SEND_SCRIPT" ]; then
	log "ERRORE: nut-manager-send-webhook.sh non trovato"
	exit 1
fi

UPS_NAME=$(uci -q get nut_manager.driver.name); UPS_NAME="${UPS_NAME:-ups}"
NOW=$(date +%s)

UPS_RAW=$(upsc "${UPS_NAME}@localhost" 2>/dev/null)
# rev.1.0.74: oltre ai dati UPS (upsc), i webhook possono ora includere anche dati di
# sistema/SIM (vedi NutManager:GET_TYPE_router_fields/GET_TYPE_sim_fields in
# function_nut_manager.lua per la stessa logica lato WebUI). Accodiamo semplicemente le righe
# "chiave: valore" di questi due script al RAW gia' usato per l'UPS - get_val() in
# nut-manager-send-webhook.sh cerca una chiave ovunque nel RAW, quindi non serve nessuna
# modifica li'. Costo trascurabile (chiamate ubus locali) anche se nessun webhook attivo le usa.
# rev.1.0.75: tenute anche separate (ROUTER_RAW/SIM_RAW) per poter rilevare gli eventi
# REBOOT/MOBILE_UP/MOBILE_DOWN/SIGNAL_LOW senza dover ri-eseguire gli script lua.
ROUTER_SCRIPT=$(find_libexec nut-manager-collect-router-info.lua)
ROUTER_RAW=""
[ -n "$ROUTER_SCRIPT" ] && ROUTER_RAW=$(lua "$ROUTER_SCRIPT" 2>/dev/null)
SIM_SCRIPT=$(find_libexec nut-manager-collect-sim-info.lua)
SIM_RAW=""
[ -n "$SIM_SCRIPT" ] && SIM_RAW=$(lua "$SIM_SCRIPT" 2>/dev/null)
RAW="${UPS_RAW}
${ROUTER_RAW}
${SIM_RAW}"
# NB: lo stato di comunicazione UPS (NOCOMM) si giudica SOLO su UPS_RAW - se lo giudicassimo
# sul RAW combinato, un router/SIM che rispondono farebbero sembrare l'UPS raggiungibile anche
# quando "upsc" non ha restituito nulla.
if [ -z "$UPS_RAW" ]; then
	CUR_STATUS="NOCOMM"
else
	CUR_STATUS=$(printf '%s\n' "$UPS_RAW" | awk -F': ' '$1=="ups.status"{ $1=""; sub(/^: /,""); print; exit }')
	[ -z "$CUR_STATUS" ] && CUR_STATUS="UNKNOWN"
fi

get_field() { printf '%s\n' "$1" | awk -F': ' -v k="$2" '$1==k { sub(/^[^:]*: /,""); print; exit }'; }

# --- rev.1.0.75: eventi "router" (globali, non dipendono dal webhook) -----------------------
CUR_UPTIME=$(get_field "$ROUTER_RAW" "router.uptime_s")
PREV_UPTIME_FILE="$STATE_DIR/sys_last_uptime"
HAD_PREV_UPTIME=0
PREV_UPTIME=0
[ -f "$PREV_UPTIME_FILE" ] && { HAD_PREV_UPTIME=1; PREV_UPTIME=$(cat "$PREV_UPTIME_FILE"); }
[ -n "$CUR_UPTIME" ] && echo "$CUR_UPTIME" > "$PREV_UPTIME_FILE"
# "riavviato" solo se avevamo gia' un uptime precedente piu' alto di quello attuale (mai al
# primissimo avvio del dispatcher, es. appena dopo l'installazione del pacchetto).
REBOOT_DETECTED=0
if [ "$HAD_PREV_UPTIME" = "1" ] && [ -n "$CUR_UPTIME" ] && [ "$CUR_UPTIME" -lt "$PREV_UPTIME" ] 2>/dev/null; then
	REBOOT_DETECTED=1
fi

MOB1_UP=$(get_field "$SIM_RAW" "sim.mob1.up")
MOB2_UP=$(get_field "$SIM_RAW" "sim.mob2.up")
CUR_MOBILE_UP="false"
if [ "$MOB1_UP" = "true" ] || [ "$MOB2_UP" = "true" ]; then CUR_MOBILE_UP="true"; fi
PREV_MOBILE_FILE="$STATE_DIR/sys_last_mobile_up"
HAD_PREV_MOBILE=0
PREV_MOBILE_UP=""
[ -f "$PREV_MOBILE_FILE" ] && { HAD_PREV_MOBILE=1; PREV_MOBILE_UP=$(cat "$PREV_MOBILE_FILE"); }
echo "$CUR_MOBILE_UP" > "$PREV_MOBILE_FILE"
MOBILE_UP_DETECTED=0; MOBILE_DOWN_DETECTED=0
if [ "$HAD_PREV_MOBILE" = "1" ]; then
	[ "$CUR_MOBILE_UP" = "true" ] && [ "$PREV_MOBILE_UP" = "false" ] && MOBILE_UP_DETECTED=1
	[ "$CUR_MOBILE_UP" = "false" ] && [ "$PREV_MOBILE_UP" = "true" ] && MOBILE_DOWN_DETECTED=1
fi

CUR_SIGNAL=$(get_field "$SIM_RAW" "sim.signal_quality")
# rx+tx del periodo scelto dal singolo webhook (vedi evento DATALIMIT per-SID piu' sotto) -
# qui leggiamo solo quella di default "month" per evitare chiamate ubus ripetute quando piu'
# webhook usano lo stesso periodo; se un webhook usa un periodo diverso lo rileggiamo apposta.
MDCOLLECT_CACHE_PERIOD=""
MDCOLLECT_CACHE_MB=""
get_datalimit_usage_mb() {
	# $1 = periodo (day/week/month) - "ubus call mdcollect get '{\"period\":\"...\"}'" ritorna
	# rx/tx cumulati in byte per quel periodo (confermato dall'utente via SSH: senza "period"
	# torna il totale storico, non quello del periodo - qui lo passiamo sempre esplicitamente).
	local period="$1"
	if [ "$period" = "$MDCOLLECT_CACHE_PERIOD" ] && [ -n "$MDCOLLECT_CACHE_MB" ]; then
		echo "$MDCOLLECT_CACHE_MB"; return 0
	fi
	local json rx tx
	json=$(ubus call mdcollect get "{\"period\":\"$period\"}" 2>/dev/null)
	rx=$(printf '%s' "$json" | sed -n 's/.*"rx":[[:space:]]*\([0-9]*\).*/\1/p')
	tx=$(printf '%s' "$json" | sed -n 's/.*"tx":[[:space:]]*\([0-9]*\).*/\1/p')
	[ -z "$rx" ] && rx=0
	[ -z "$tx" ] && tx=0
	MDCOLLECT_CACHE_PERIOD="$period"
	MDCOLLECT_CACHE_MB=$(( (rx + tx) / 1048576 ))
	echo "$MDCOLLECT_CACHE_MB"
}

PREV_STATE_FILE="$STATE_DIR/last_status"
PREV_STATUS=""
[ -f "$PREV_STATE_FILE" ] && PREV_STATUS=$(cat "$PREV_STATE_FILE")
echo "$CUR_STATUS" > "$PREV_STATE_FILE"

# $1 = nome evento scelto dall'utente in UI, confrontato sullo stato PRIMA/DOPO del poll -
# scatta solo sul fronte di salita (il token compare ora e non c'era prima), tranne COMMBAD/
# COMMOK che si basano sull'intera stringa di stato essendo "NOCOMM" un nostro valore sentinella
# (upsc non raggiungibile), non un token NUT reale dentro ups.status.
event_matches() {
	# $1 = nome evento, $2 = SID del webhook (serve solo per gli eventi "router" con soglia
	# configurabile per-webhook: SIGNAL_LOW/DATALIMIT - gli altri sono globali).
	case "$1" in
		ONBATT)   printf '%s' "$CUR_STATUS" | grep -q 'OB' && ! printf '%s' "$PREV_STATUS" | grep -q 'OB' ;;
		ONLINE)   printf '%s' "$CUR_STATUS" | grep -q 'OL' && ! printf '%s' "$PREV_STATUS" | grep -q 'OL' ;;
		LOWBATT)  printf '%s' "$CUR_STATUS" | grep -q 'LB' && ! printf '%s' "$PREV_STATUS" | grep -q 'LB' ;;
		REPLBATT) printf '%s' "$CUR_STATUS" | grep -q 'RB' && ! printf '%s' "$PREV_STATUS" | grep -q 'RB' ;;
		COMMBAD)  [ "$CUR_STATUS" = "NOCOMM" ] && [ "$PREV_STATUS" != "NOCOMM" ] ;;
		COMMOK)   [ "$CUR_STATUS" != "NOCOMM" ] && [ "$PREV_STATUS" = "NOCOMM" ] ;;
		# rev.1.0.75: eventi "router" - REBOOT/MOBILE_UP/MOBILE_DOWN sono gia' calcolati una
		# volta sola (globali, non dipendono dal webhook). SIGNAL_LOW/DATALIMIT hanno una
		# soglia scelta dall'utente per-webhook, quindi lo stato "sopra/sotto soglia" va
		# tenuto per-SID (webhook diversi possono avere soglie diverse).
		REBOOT)       [ "$REBOOT_DETECTED" = "1" ] ;;
		MOBILE_UP)    [ "$MOBILE_UP_DETECTED" = "1" ] ;;
		MOBILE_DOWN)  [ "$MOBILE_DOWN_DETECTED" = "1" ] ;;
		SIGNAL_LOW)
			[ -z "$CUR_SIGNAL" ] && return 1
			local threshold state_file prev_low cur_low
			threshold=$(uci -q get "nut_manager.$2.signal_threshold"); threshold="${threshold:-10}"
			state_file="$STATE_DIR/evt_signal_$2"
			prev_low=0; [ -f "$state_file" ] && prev_low=$(cat "$state_file")
			cur_low=0; [ "$CUR_SIGNAL" -le "$threshold" ] 2>/dev/null && cur_low=1
			echo "$cur_low" > "$state_file"
			[ "$cur_low" = "1" ] && [ "$prev_low" = "0" ]
			;;
		DATALIMIT)
			local mb period state_file prev_over cur_over usage
			mb=$(uci -q get "nut_manager.$2.datalimit_mb"); mb="${mb:-0}"
			[ -z "$mb" ] || [ "$mb" = "0" ] && return 1
			period=$(uci -q get "nut_manager.$2.datalimit_period"); period="${period:-month}"
			usage=$(get_datalimit_usage_mb "$period")
			state_file="$STATE_DIR/evt_datalimit_$2"
			prev_over=0; [ -f "$state_file" ] && prev_over=$(cat "$state_file")
			cur_over=0; [ "$usage" -ge "$mb" ] 2>/dev/null && cur_over=1
			echo "$cur_over" > "$state_file"
			[ "$cur_over" = "1" ] && [ "$prev_over" = "0" ]
			;;
		*) return 1 ;;
	esac
}

# Elenca gli ID reali delle sezioni "webhook" in nut_manager (nomi anonimi auto-generati da UCI
# tipo "cfgXXXXXX" via "uci add nut_manager webhook" - vedi nut-manager-save-webhook.sh),
# leggendo "uci show" invece di indovinare un indice: gli indici anonimi di UCI non sono
# stabili/univoci per uno script esterno, i nomi di sezione si'.
SECTION_IDS=$(uci show nut_manager 2>/dev/null | awk -F'=' '/=webhook$/{split($1,a,"."); print a[2]}')

for SID in $SECTION_IDS; do
	ENABLED=$(uci -q get "nut_manager.$SID.enabled")
	[ "$ENABLED" = "0" ] && continue
	URL=$(uci -q get "nut_manager.$SID.url")
	[ -z "$URL" ] && continue
	NAME=$(uci -q get "nut_manager.$SID.name")
	MODE=$(uci -q get "nut_manager.$SID.trigger_mode"); MODE="${MODE:-time}"
	SHOULD_SEND=0

	if [ "$MODE" = "time" ] || [ "$MODE" = "both" ]; then
		IVAL=$(uci -q get "nut_manager.$SID.interval_value"); IVAL="${IVAL:-15}"
		IUNIT=$(uci -q get "nut_manager.$SID.interval_unit"); IUNIT="${IUNIT:-minutes}"
		case "$IUNIT" in
			hours) IVAL_SEC=$((IVAL * 3600)) ;;
			*)     IVAL_SEC=$((IVAL * 60)) ;;
		esac
		LAST_FILE="$STATE_DIR/last_sent_$SID"
		LAST=0
		[ -f "$LAST_FILE" ] && LAST=$(cat "$LAST_FILE")
		ELAPSED=$((NOW - LAST))
		if [ "$ELAPSED" -ge "$IVAL_SEC" ]; then
			SHOULD_SEND=1
			echo "$NOW" > "$LAST_FILE"
		fi
	fi

	if [ "$MODE" = "event" ] || [ "$MODE" = "both" ]; then
		EVENTS=$(uci -q get "nut_manager.$SID.events")
		OLDIFS="$IFS"; IFS=','
		for EV in $EVENTS; do
			EV=$(printf '%s' "$EV" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
			[ -z "$EV" ] && continue
			if event_matches "$EV" "$SID"; then SHOULD_SEND=1; fi
		done
		IFS="$OLDIFS"
	fi

	if [ "$SHOULD_SEND" = "1" ]; then
		FIELDS=$(uci -q get "nut_manager.$SID.fields")
		"$SEND_SCRIPT" "$URL" "$FIELDS" "$RAW" "$SID" >/dev/null 2>&1 &
		log "webhook inviato: ${NAME:-$SID} ($SID)"
	fi
done
exit 0
