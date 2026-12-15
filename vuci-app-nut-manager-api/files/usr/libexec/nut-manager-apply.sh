#!/bin/sh
# nut-manager-apply.sh - genera /etc/config/nut_server e /etc/config/nut_monitor e riavvia i demoni.
#
# STORIA DEL BUG (confermato via SSH su router dopo factory reset, vedi anche nut-manager-fix-acl.sh
# per la storia del bug ACL):
#
# Le revisioni precedenti scrivevano direttamente /etc/nut/ups.conf, upsd.conf, upsd.users,
# upsmon.conf. Il nostro script li scriveva correttamente (il log confermava sempre
# "configurazione rigenerata driver=usbhid-ups"), ma upsd restava in crash loop continuo
# (logread: "Instance nut-server::upsd is in a crash loop") e /etc/nut/ups.conf si ritrovava
# con SOLO il commento "# Config file automatically generated from UCI config" - una stringa
# che non scriviamo da nessuna parte nel nostro script.
#
# Causa: /etc/init.d/nut-server e /etc/init.d/nut-monitor (gli script UFFICIALI dei pacchetti NUT,
# non i nostri) hanno ciascuno una propria funzione build_config() che AD OGNI start/restart/reload
# (anche quelli innescati da procd, es. respawn) cancella e rigenera ups.conf/upsd.conf/upsd.users
# (per nut-server) e upsmon.conf (per nut-monitor) leggendo rispettivamente "config_load nut_server"
# e "config_load nut_monitor" - due sezioni UCI COMPLETAMENTE SEPARATE dalla nostra "nut_manager",
# sempre vuote finora. Il nostro script scriveva i file giusti, e la riga finale dello script
# stesso ("$INITD" restart) faceva ripartire nut-server, che a sua volta li sovrascriveva subito
# con lo stub vuoto, perche' "nut_server"/"nut_monitor" non contenevano nulla.
#
# FIX: non scriviamo piu' /etc/nut/*.conf direttamente. Scriviamo invece /etc/config/nut_server e
# /etc/config/nut_monitor nello schema UCI che quegli script si aspettano (verificato leggendo per
# intero i due init.d), e lasciamo che siano LORO a generare i file reali - esattamente cio' che
# fanno comunque ad ogni restart, quindi niente puo' piu' sovrascriverci.
#
# RESTYLING UI (tab Comandi/Webhook): per lo stesso identico motivo sopra, il meccanismo di
# dispatch webhook NON passa dal NOTIFYCMD di upsmon (mai verificato come nut-monitor lo mappi
# da UCI - vedi nut-manager-webhook-dispatch.sh per l'alternativa a polling).
#
# BUG utente "cmduser" senza permessi comandi (confermato via SSH: upscmd rispondeva
# "ACCESS-DENIED" nonostante /etc/nut/upsd.users avesse "actions = SET" scritto correttamente,
# ma NESSUNA riga "instcmds = ..."): letto /etc/init.d/nut-server per intero, la sezione "user"
# genera "actions = $a" iterando una STRINGA spazio-separata nell'opzione UCI "actions" (va bene
# cosi' com'e'), ma per i comandi istantanei usa "config_list_foreach "$cfg" instcmd instcmd" -
# cioe' si aspetta una vera e propria LISTA UCI chiamata "instcmd" (singolare, non "instcmds"),
# con una entry "list instcmd '<nome comando>'" per ogni comando concesso (o "list instcmd
# 'ALL'" per concederli tutti, come upsd.users supporta nativamente). La revisione precedente
# usava "option instcmds 'ALL'" (nome sbagliato E tipo sbagliato: option invece di list), quindi
# veniva ignorata silenziosamente da "config_list_foreach" senza nessun errore.
log() { logger -t nut-manager-apply "$1"; }

# rev.1.0.70: lock semplice (mkdir e' atomico su qualunque filesystem POSIX, nessuna dipendenza
# da "flock" - non detto sia presente su ogni variante busybox di questo firmware). Protegge da
# esecuzioni sovrapposte dello stesso script: sia un click manuale "Apply & Restart NUT" dalla
# WebUI mentre e' in corso l'auto-provisioning al boot (vedi nut-manager-acl-bridge), sia due
# avvii automatici ravvicinati. Senza, due istanze potrebbero scrivere /etc/config/nut_server
# e riavviare upsd/upsmon contemporaneamente, con esito imprevedibile.
LOCK_DIR="/var/run/nut-manager-apply.lock"
i=0
while ! mkdir "$LOCK_DIR" 2>/dev/null; do
	i=$((i + 1))
	if [ $i -ge 30 ]; then
		log "ERRORE: lock /var/run/nut-manager-apply.lock occupato da troppo tempo, esco senza fare nulla"
		exit 1
	fi
	sleep 1
done
trap 'rmdir "$LOCK_DIR" 2>/dev/null' EXIT

# Tab "Comandi": "nut-upscmd" e' stato aggiunto alla lista pacchetti base DOPO che qualcuno ha
# gia' completato il setup (packages_installed=true), quindi per chi ha gia' installato non
# scatta mai piu' nut-manager-install.sh (i bottoni "Install" spariscono dalla checklist).
# Controllo difensivo qui, che gira ad ogni Apply & Restart NUT indipendentemente dallo stato
# del checklist, cosi' chi ha installato PRIMA di questo fix lo ottiene comunque al prossimo
# Apply, senza dover disinstallare/reinstallare nulla a mano.
if ! opkg list-installed 2>/dev/null | grep -q "^nut-upscmd "; then
	opkg install --force-depends --force-checksum nut-upscmd >/tmp/nut-manager-apply-upscmd.log 2>&1
	if [ $? -eq 0 ]; then log "nut-upscmd installato (fix retroattivo tab Comandi)"
	else log "ERRORE: installazione nut-upscmd fallita, vedi /tmp/nut-manager-apply-upscmd.log"; fi
fi

# BUG "unknown user nut" / crash loop silenzioso (confermato via SSH): /etc/init.d/nut-server
# avvia il driver (es. usbhid-ups) e upsd con "-u nut" (letteralmente hardcoded in
# start_driver_instance per il driver, configurabile ma di default "nut" per upsd), e
# /etc/init.d/nut-monitor scrive "RUN_AS_USER nutmon" in upsmon.conf (upsmon fa poi il setuid
# internamente). Gli utenti di sistema "nut"/"nutmon" normalmente li crea il postinst dei
# pacchetti NUT - ma il Puffin SDK con dest-root (vedi nut-manager-fix-acl.sh) non esegue MAI
# alcun postinst, quindi questi utenti non esistono mai su un router fresh/factory-reset: id/
# chown falliscono ("unknown user nut"), upsd/driver/upsmon escono subito, procd li marca in
# crash loop. Fix: creiamo noi gli utenti/gruppi di sistema mancanti, in modo idempotente, con
# fallback manuale su /etc/passwd e /etc/group se adduser/addgroup di busybox non sono
# disponibili o non supportano le opzioni usate.
ensure_group() {
	NAME="$1"
	if ! grep -q "^${NAME}:" /etc/group 2>/dev/null; then
		command -v addgroup >/dev/null 2>&1 && addgroup "$NAME" 2>/dev/null
	fi
	if ! grep -q "^${NAME}:" /etc/group 2>/dev/null; then
		GID=$(awk -F: '{print $3}' /etc/group 2>/dev/null | sort -n | tail -1)
		GID=$((${GID:-999} + 1))
		echo "${NAME}:x:${GID}:" >> /etc/group
	fi
}
ensure_user() {
	NAME="$1"
	ensure_group "$NAME"
	GID=$(awk -F: -v n="$NAME" '$1==n{print $3}' /etc/group 2>/dev/null)
	if grep -q "^${NAME}:" /etc/passwd 2>/dev/null; then
		return 0
	fi
	command -v adduser >/dev/null 2>&1 && adduser -D -H -h /var/run/nut -s /bin/false -G "$NAME" "$NAME" 2>/dev/null
	if ! grep -q "^${NAME}:" /etc/passwd 2>/dev/null; then
		UID_=$(awk -F: '{print $3}' /etc/passwd 2>/dev/null | sort -n | tail -1)
		UID_=$((${UID_:-999} + 1))
		echo "${NAME}:x:${UID_}:${GID}:${NAME}:/var/run/nut:/bin/false" >> /etc/passwd
	fi
}
for u in nut nutmon; do
	grep -q "^${u}:" /etc/passwd 2>/dev/null || { ensure_user "$u"; log "utente di sistema creato: $u"; }
done

# BUG "Access denied (insufficient permissions)" dal driver usbhid-ups (confermato via SSH,
# eseguendo il driver a mano in foreground): i device USB (/dev/bus/usb/*/*) sono di gruppo
# "dialout" mode 0660. Lo script hotplug ufficiale di NUT che normalmente sistema i permessi al
# collegamento del device (/usr/local/etc/hotplug.d/usb/30-libhid-ups, chmod/chown su ogni
# "add" event) e' invisibile al sistema hotplug reale per lo stesso identico motivo dest-root di
# tutto il resto (/etc/hotplug.d non e' un symlink, vedi nut-manager-fix-acl.sh), quindi non
# viene mai eseguito. Fix piu' robusto: aggiungere l'utente "nut" al gruppo "dialout" (pratica
# standard raccomandata da NUT stesso per device USB/seriali) - funziona subito anche sul device
# gia' collegato, senza dipendere dal timing dell'hotplug.
add_to_group() {
	USERNAME="$1"; GROUPNAME="$2"
	LINE=$(grep "^${GROUPNAME}:" /etc/group 2>/dev/null)
	[ -z "$LINE" ] && return 1
	case ",$(echo "$LINE" | cut -d: -f4)," in
		*",${USERNAME},"*) return 0 ;;
	esac
	MEMBERS=$(echo "$LINE" | cut -d: -f4)
	if [ -z "$MEMBERS" ]; then NEWLINE="${LINE}${USERNAME}"; else NEWLINE="${LINE},${USERNAME}"; fi
	PREFIX="${LINE%%:*}"
	sed -i "s|^${PREFIX}:.*|${NEWLINE}|" /etc/group
}
add_to_group nut dialout && log "utente nut aggiunto al gruppo dialout (accesso device USB/seriali)"

mkdir -p /etc/nut
MONUSER="monuser"
MONPASS_FILE="/etc/nut/.monpass"

gen_pass() {
	# Ne' "tr -dc" (prima revisione) ne' /proc/sys/kernel/random/uuid + od (seconda revisione)
	# funzionano in questo ambiente di esecuzione (confermato su router: entrambi restituiscono
	# stringa vuota, log "impossibile generare/leggere la password"). Usiamo solo utility
	# robustissime e presenti ovunque su busybox (head, md5sum/sha1sum, cut), senza opzioni
	# elaborate ne' classi di caratteri con escape. Ultimo fallback senza dipendenze esterne:
	# timestamp+PID (non crittograficamente forte, ma non e' mai vuoto).
	P=$(head -c 64 /dev/urandom 2>/dev/null | md5sum 2>/dev/null | cut -c1-20)
	[ -z "$P" ] && P=$(head -c 64 /dev/urandom 2>/dev/null | sha1sum 2>/dev/null | cut -c1-20)
	[ -z "$P" ] && P="p$(date +%s 2>/dev/null)$$"
	echo "$P"
}

MONPASS=""
[ -f "$MONPASS_FILE" ] && MONPASS=$(cat "$MONPASS_FILE")
# "-s" (file non vuoto) non basta: un run precedente fallito puo' aver lasciato un file da 1
# byte contenente solo "\n" (es. "echo" di una variabile vuota) - ha dimensione > 0 ma, dopo
# che "$(cat ...)" strip i newline finali, la stringa e' comunque vuota. Controlliamo quindi
# la STRINGA letta, non la dimensione del file.
if [ -z "$MONPASS" ]; then
	MONPASS=$(gen_pass)
	echo "$MONPASS" > "$MONPASS_FILE"; chmod 600 "$MONPASS_FILE"
fi
if [ -z "$MONPASS" ]; then
	log "ERRORE: impossibile generare/leggere la password di monitoraggio"
	exit 1
fi

# Utente upsd dedicato per il tab "Comandi" (restyling UI): upsmon usa "monuser" solo per
# fsd/primary, qui serve un utente SEPARATO con diritti "actions"/"instcmds" per eseguire i
# comandi istantanei via upscmd. Stessa logica/robustezza di MONPASS sopra.
CMDUSER="cmduser"
CMDPASS_FILE="/etc/nut/.cmdpass"
CMDPASS=""
[ -f "$CMDPASS_FILE" ] && CMDPASS=$(cat "$CMDPASS_FILE")
if [ -z "$CMDPASS" ]; then
	CMDPASS=$(gen_pass)
	echo "$CMDPASS" > "$CMDPASS_FILE"; chmod 600 "$CMDPASS_FILE"
fi
if [ -z "$CMDPASS" ]; then
	log "ERRORE: impossibile generare/leggere la password del tab comandi"
	exit 1
fi

UPS_NAME=$(uci -q get nut_manager.driver.name)
UPS_NAME="${UPS_NAME:-ups}"
# taglia spazi iniziali/finali PRIMA di sanitizzare, altrimenti uno spazio finale (es. "ups ")
# diventerebbe un underscore finale (es. "ups_") invece di essere semplicemente rimosso.
# IMPORTANTE: usare "printf '%s'" e non "echo", perche' "echo" aggiunge sempre un newline
# finale, e quel newline NON fa parte del set ammesso in "tr -c 'A-Za-z0-9_' '_'" - quindi tr lo
# traduce in un underscore invece di lasciarlo passare, e la sostituzione di comando non ha piu'
# alcun newline finale da tagliare (e' gia' diventato "_"). Risultato: "ups" diventava "ups_"
# ANCHE SENZA alcuno spazio nel valore originale (confermato: /etc/config/nut_manager aveva gia'
# "ups" pulito). Con printf non viene aggiunto nessun newline, quindi il problema non si presenta.
UPS_NAME=$(printf '%s' "$UPS_NAME" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
UPS_NAME=$(printf '%s' "$UPS_NAME" | tr -c 'A-Za-z0-9_' '_')
[ -z "$UPS_NAME" ] && UPS_NAME="ups"
DRIVER=$(uci -q get nut_manager.driver.driver)
PORT=$(uci -q get nut_manager.driver.port);            PORT="${PORT:-auto}"
DESC=$(uci -q get nut_manager.driver.desc)
POLLINTERVAL=$(uci -q get nut_manager.driver.pollinterval); POLLINTERVAL="${POLLINTERVAL:-15}"
LISTEN_ADDR=$(uci -q get nut_manager.server.listen_address); LISTEN_ADDR="${LISTEN_ADDR:-0.0.0.0}"
LISTEN_PORT=$(uci -q get nut_manager.server.listen_port);   LISTEN_PORT="${LISTEN_PORT:-3493}"
SHUTDOWNCMD=$(uci -q get nut_manager.monitor.shutdowncmd);  SHUTDOWNCMD="${SHUTDOWNCMD:-/sbin/poweroff}"
MINSUPPLIES=$(uci -q get nut_manager.monitor.minsupplies);  MINSUPPLIES="${MINSUPPLIES:-1}"

if [ -z "$DRIVER" ]; then log "nessun driver configurato"; exit 1; fi

# --- /etc/config/nut_server: schema letto da /etc/init.d/nut-server (build_config/build_driver_config) ---
cat > /etc/config/nut_server << CONF
config driver '$UPS_NAME'
	option driver '$DRIVER'
	option port '$PORT'
	option desc '$DESC'

config driver_global 'global'
	option pollinterval '$POLLINTERVAL'
	option user 'nut'

config upsd 'upsd'
	option runas 'nut'
	option statepath '/var/run/nut'

config listen_address 'listen1'
	option address '$LISTEN_ADDR'
	option port '$LISTEN_PORT'

config user '$MONUSER'
	option username '$MONUSER'
	option password '$MONPASS'
	option upsmon 'master'

config user '$CMDUSER'
	option username '$CMDUSER'
	option password '$CMDPASS'
	option actions 'SET'
	list instcmd 'ALL'
CONF
chmod 600 /etc/config/nut_server

# --- /etc/config/nut_monitor: schema letto da /etc/init.d/nut-monitor (build_config/nut_upsmon_conf) ---
cat > /etc/config/nut_monitor << CONF
config upsmon 'upsmon'
	option runas 'nutmon'
	option minsupplies '$MINSUPPLIES'
	option shutdowncmd '$SHUTDOWNCMD'

config master '$UPS_NAME'
	option upsname '$UPS_NAME'
	option hostname 'localhost'
	option username '$MONUSER'
	option password '$MONPASS'
CONF
chmod 600 /etc/config/nut_monitor

log "UCI nut_server/nut_monitor rigenerati (driver=$DRIVER, ups=$UPS_NAME)"

# Cerca init.d in piu' posizioni (dest root /usr/local -> /usr/local/etc/init.d/)
find_initd() {
	for base in "" "/usr/local"; do
		[ -x "${base}/etc/init.d/$1" ] && echo "${base}/etc/init.d/$1" && return 0
	done; return 1
}
for svc in nut-server nut-monitor; do
	INITD=$(find_initd "$svc")
	if [ -n "$INITD" ]; then
		"$INITD" enable >/dev/null 2>&1; "$INITD" restart >/dev/null 2>&1
		log "riavviato: $svc ($INITD)"
	else
		log "init script non trovato: $svc"
	fi
done

# rev.1.0.72: alcuni UPS (es. Riello via riello_usb - problema noto e documentato anche a
# monte, https://github.com/networkupstools/nut/issues/2159, confermato con lo stesso identico
# UPS su piattaforme diverse) si connettono in modo intermittente: il driver a volte non si
# collega al primo avvio, ma un semplice riavvio di nut-server spesso risolve da solo, senza
# bisogno di toccare nient'altro. Numero di tentativi configurabile dall'utente (scheda
# Configurazione, "Tentativi di riconnessione") invece di un valore fisso - default 2.
#
# rev.1.0.73 FIX: la prima versione faceva questo ciclo IN LINEA, dentro la chiamata ubus
# sincrona scatenata dal click su "Apply & Restart NUT" (exec_privileged -> conn:call("file",
# "exec", ...)). Con 2+ tentativi da 7s di sleep ciascuno piu' i riavvii dei servizi, la
# chiamata ubus a volte superava il suo timeout interno (~30s) e ubus restituiva nil -> da li'
# l'errore "Apply failed: ubus call returned no result" visto dall'utente (il comando sul
# router continuava comunque a girare ed infine riusciva, ma la risposta HTTP non tornava mai
# alla WebUI). Ora il ciclo di retry gira in un subshell sganciato in background: la parte
# sincrona (rigenerazione config + primo riavvio nut-server/nut-monitor, sopra) ritorna subito,
# e il progresso dei tentativi viene scritto su file che la WebUI interroga via polling
# (vedi nut-manager-check-status.sh "retry_status" e NutManager.vue).
CONNECT_RETRIES=$(uci -q get nut_manager.server.connect_retries)
case "$CONNECT_RETRIES" in (''|*[!0-9]*) CONNECT_RETRIES=2 ;; esac
[ "$CONNECT_RETRIES" -lt 1 ] 2>/dev/null && CONNECT_RETRIES=1
[ "$CONNECT_RETRIES" -gt 10 ] 2>/dev/null && CONNECT_RETRIES=10

RETRY_STATUS_FILE="/tmp/.nut-manager-retry-status"
RETRY_PIDFILE="/tmp/.nut-manager-retry.pid"
# se un ciclo di retry precedente (es. un Apply precedente ancora in corso) e' vivo, lo
# fermiamo: non ha senso farne girare due in parallelo che si accavallano sui riavvii di
# nut-server.
if [ -f "$RETRY_PIDFILE" ]; then
	OLDPID=$(cat "$RETRY_PIDFILE" 2>/dev/null)
	[ -n "$OLDPID" ] && kill "$OLDPID" 2>/dev/null
fi
echo "checking:0:$CONNECT_RETRIES" > "$RETRY_STATUS_FILE"

(
	echo $$ > "$RETRY_PIDFILE"
	ATTEMPT=1
	CONNECTED=0
	while :; do
		# il driver riello_usb (e in generale UPS "stateful" simili) puo' impiegare fino a ~5-6
		# secondi per un vero tentativo di connessione USB (confermato nei log raccolti durante
		# il debug) - aspettiamo un margine superiore prima di giudicare l'esito del tentativo.
		sleep 7
		if LD_LIBRARY_PATH=/usr/local/usr/lib:$LD_LIBRARY_PATH upsc "$UPS_NAME" ups.status >/dev/null 2>&1; then
			CONNECTED=1
			echo "connected:$ATTEMPT:$CONNECT_RETRIES" > "$RETRY_STATUS_FILE"
			log "UPS connesso al tentativo $ATTEMPT/$CONNECT_RETRIES"
			break
		fi
		if [ "$ATTEMPT" -ge "$CONNECT_RETRIES" ]; then
			echo "failed:$ATTEMPT:$CONNECT_RETRIES" > "$RETRY_STATUS_FILE"
			log "UPS non raggiungibile dopo $ATTEMPT tentativo/i (connect_retries=$CONNECT_RETRIES)"
			break
		fi
		ATTEMPT=$((ATTEMPT + 1))
		echo "retrying:$ATTEMPT:$CONNECT_RETRIES" > "$RETRY_STATUS_FILE"
		log "Tentativo di riconnessione in corso... ($ATTEMPT/$CONNECT_RETRIES)"
		INITD=$(find_initd "nut-server")
		[ -n "$INITD" ] && "$INITD" restart >/dev/null 2>&1
	done
	rm -f "$RETRY_PIDFILE"
) >/dev/null 2>&1 &
disown 2>/dev/null

echo "Configurazione applicata e nut-server riavviato. Verifica della connessione UPS in corso in background (fino a $CONNECT_RETRIES tentativi) - lo stato si aggiorna da solo nella scheda Stato."

# --- Tab "Webhook" (restyling UI): installa l'entry cron che esegue il dispatcher ogni minuto.
# SCELTA: niente demone dedicato (granularita' minuti/ore scelta dall'utente) e niente dipendenza
# dal NOTIFYCMD di upsmon (la mappatura UCI->NOTIFYCMD di nut-monitor non e' mai stata verificata
# via SSH, e build_config() di quello script rigenera upsmon.conf ad ogni restart esattamente come
# gia' visto per ups.conf/upsd.conf - vedi storia del bug in testa al file). Il dispatcher
# (nut-manager-webhook-dispatch.sh) fa tutto da solo: tempificazione E rilevamento eventi via
# polling di "upsc", quindi basta una entry cron idempotente, mai duplicata.
find_libexec() {
	for base in "" "/usr/local"; do
		[ -x "${base}/usr/libexec/$1" ] && echo "${base}/usr/libexec/$1" && return 0
	done; return 1
}
DISPATCH_SCRIPT=$(find_libexec nut-manager-webhook-dispatch.sh)
if [ -n "$DISPATCH_SCRIPT" ]; then
	CRON_FILE="/etc/crontabs/root"
	CRON_MARK="# nut-manager-webhook-dispatch"
	mkdir -p /etc/crontabs
	touch "$CRON_FILE"
	if ! grep -q "$CRON_MARK" "$CRON_FILE" 2>/dev/null; then
		echo "* * * * * $DISPATCH_SCRIPT $CRON_MARK" >> "$CRON_FILE"
		CRON_INITD=$(find_initd "cron")
		if [ -n "$CRON_INITD" ]; then
			"$CRON_INITD" enable >/dev/null 2>&1
			"$CRON_INITD" restart >/dev/null 2>&1 || "$CRON_INITD" start >/dev/null 2>&1
		fi
		log "cron webhook dispatch installato ($DISPATCH_SCRIPT)"
	fi
else
	log "WARN: nut-manager-webhook-dispatch.sh non trovato, webhook disabilitati"
fi

exit 0
