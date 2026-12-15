#!/bin/sh
# nut-manager-fix-acl.sh - rende visibili a rpcd (ACL) e a uhttpd (caricamento moduli Lua) i
# file che opkg installa con dest-root /usr/local, e forza rpcd a rileggere l'ACL.
#
# STORIA DEL BUG (confermato via SSH su router dopo factory reset: readlink -f, mount, logread,
# ubus -v list session, ispezione bytecode Lua di dispatcher.lua/session.lua):
#
# 1) acl.d ("/usr/share/rpcd/acl.d"): "/usr/share" e' un VERO SYMLINK verso "/usr/local/share"
#    (confermato: readlink -f /usr/share -> /usr/local/share). opkg (dest-root /usr/local)
#    installa pero' i nostri file sotto "/usr/local/usr/share/..." (path originale concatenato
#    al dest-root) - un percorso FISICAMENTE DIVERSO da "/usr/local/share/...". Quindi i file
#    installati non sono mai visti da chi scansiona "/usr/share/...". FIX: un symlink dentro
#    "/usr/local/share/rpcd/acl.d/" che punta al file vero in "/usr/local/usr/share/rpcd/acl.d/".
#    (Un overlay mount qui sarebbe SBAGLIATO: lowerdir e target si risolvono via symlink alla
#    STESSA directory reale, overlay auto-referenziale degenere, confermato con "ls" che
#    restituiva "total 0" anche di "." e "..".)
#
# 2) path.d ("/usr/share/vuci/path.d"): NESSUN bridge necessario. uhttpd/vuci-dispatcher
#    scansiona GIA' nativamente anche "/usr/local/usr/share/vuci/path.d" (il path dest-root)
#    come funzionalita' di compatibilita' integrata nel firmware. Un simlink qui causa
#    "Add routes error: Duplicate route handler" (confermato nei log), quindi va evitato.
#
# 3) /usr/lib/lua/api/services/<nome>.lua: uhttpd cerca i moduli lua al path LETTERALE scritto
#    dentro path.d, e fallisce con "Add routes error: File not foud" perche' opkg li installa
#    sotto dest-root. Ma qui "/usr/lib" NON e' un symlink (confermato: readlink -f /usr/lib ->
#    /usr/lib, invariato) - e' squashfs read-only vero e proprio, senza indirezione. Qui la
#    tecnica del mount overlay E' quella giusta: lowerdir e target sono letteralmente lo stesso
#    path fin dall'inizio (nessun symlink di mezzo), lo stesso meccanismo con cui /etc e
#    /usr/local stessi sono montati su questo firmware. Il file installato da opkg sotto
#    "/usr/local/usr/lib/lua/api/services/<nome>.lua" e' fisicamente lo STESSO file di
#    "/overlay/root/upper/usr/lib/lua/api/services/<nome>.lua" (upperdir del mount), quindi
#    basta il mount: il file e' gia' li' prima ancora di montare.
#
#    rev.1.0.67: il MOMENTO in cui si monta questo overlay si e' rivelato critico - farlo
#    durante la finestra di boot "attiva" (anche a START=69, il piu' tardivo possibile nella
#    sequenza init.d) causa lo stesso blocco totale di rete gia' visto per /etc/hotplug.d (vedi
#    "--lua-bridge-only" in fondo al file per i dettagli completi e la soluzione: mount
#    posticipato di 60s, in background, dall'init script).
#
# 3bis) BUG SCOPERTO SUCCESSIVAMENTE (confermato dall'utente via SSH): bridgeavamo solo il
#    sottopercorso "/usr/lib/lua/api/services", non l'intera "/usr/lib". "upsc"/"upscmd" (tab
#    Comandi/Webhook) falliscono con "Error loading shared library libupsclient.so.6: No such
#    file or directory" nonostante il file esista davvero (confermato: find mostra
#    "/usr/local/usr/lib/libupsclient.so.6*" E "/overlay/root/upper/usr/lib/libupsclient.so.6*"
#    gia' presenti) - "libupsclient" non e' un pacchetto opkg a se stante in questo feed (opkg
#    list non trova nulla), e' un file condiviso installato da uno dei pacchetti nut-*.
#    TENTATIVO SBAGLIATO (rev.1.0.48/1.0.49, REVERTITO): avevamo allargato bridge_dir a tutta
#    "/usr/lib" per coprire anche i file di libreria. Confermato dall'utente via SSH che questo
#    rompe "opkg remove"/reinstall per QUALUNQUE pacchetto ("pkg_get_installed_files: Failed to
#    open //usr/lib/opkg/info/<pkg>.list: No such file or directory") - "/usr/lib/opkg/info" e'
#    esattamente la directory dove opkg tiene i PROPRI metadati (.list/.control) per ogni
#    pacchetto, scritta attraverso l'overlay GIA' ESISTENTE del firmware su /usr/local (che
#    condivide la stessa upperdir fisica /overlay/root/upper). Montare un SECONDO overlay con
#    upperdir=/overlay/root/upper/usr/lib esattamente sulla stessa directory crea due viste
#    overlayfs indipendenti sullo stesso albero fisico, e la cache dentry di una delle due resta
#    inconsistente dopo scritture fatte attraverso l'altra - risultato: i file .list di opkg
#    diventano invisibili attraverso /usr/lib anche se esistono fisicamente. Il bridge e' quindi
#    tornato scoped SOLO a lua/api/services (mai causa di problemi, nessun overlay annidato su
#    /usr/lib/opkg). "libupsclient.so.6" e' risolto invece via LD_LIBRARY_PATH nei pochi script
#    che lanciano upsc/upscmd (vedi nut-manager-list-commands.sh, nut-manager-exec-command.sh,
#    nut-manager-webhook-dispatch.sh, e GET_TYPE_status in function_nut_manager.lua) - zero
#    modifiche al filesystem, zero rischio di collisione con qualunque altra directory.
#
# 4) ACL mai caricata nonostante tutto corretto (file valido, permessi ok anche per l'utente
#    non privilegiato "rpcd", simlink o copia indifferentemente): "rpcd" (binario e plugin in
#    /usr/lib/rpcd/*.so) non contiene NESSUNA stringa "acl" ne' pattern URL di alcuna app -
#    conferma che non scansiona mai acl.d da solo, ne' all'avvio ne' al restart del processo.
#    La scansione va DICHIARATA esplicitamente: "ubus -v list session" rivela un metodo
#    dedicato "reload_acls":{} sull'oggetto "session". Senza questa chiamata, acl.d/nut_manager
#    non viene MAI incluso nelle sessioni, qualunque cosa si faccia (confermato anche iniettando
#    uno scope di test in un file OEM gia' funzionante: zero effetto senza reload_acls).
#    IMPORTANTE: le sessioni GIA' APERTE non vengono aggiornate retroattivamente da reload_acls;
#    serve un login NUOVO dopo la chiamata perche' il browser veda il nuovo scope.
#
# 5) upsd/upsmon/usbhid-ups in crash loop ISTANTANEO (0 secondi tra un crash e l'altro, nessun
#    errore applicativo nei log - procd non logga lo stderr dei demoni NUT): confermato via SSH
#    eseguendo a mano "/usr/sbin/upsd -D -u nut" -> "-ash: /usr/sbin/upsd: not found". Stesso
#    identico bug dest-root di acl.d/lua-services, ma sui BINARI stessi:
#    - "/usr/sbin" (upsd, upsmon, upsdrvctl, nutshutdown di nut-server/nut-upsmon): NON e' un
#      symlink (confermato readlink -f /usr/sbin -> /usr/sbin invariato), e' squashfs reale come
#      /usr/lib - quindi qui la tecnica giusta e' l'overlay mount, non il symlink.
#    - driver NUT (es. usbhid-ups): /etc/init.d/nut-server cerca il binario in "/lib/nut/<nome>"
#      (path letterale nello script), ma il pacchetto "nut-driver-<nome>" lo installa in
#      "/usr/lib/nut/<nome>" (confermato: find su /usr/local mostra solo
#      "/usr/local/usr/lib/nut/usbhid-ups", MAI "/usr/local/lib/nut/..."). Questo e' un
#      disallineamento "/lib" vs "/usr/lib" del firmware stesso, indipendente dal dest-root -
#      un overlay mount su /usr/lib/nut non basterebbe, perche' lo script non guarda li'. Qui
#      serve un symlink diretto da "/lib/nut/<nome>" al binario reale sotto dest-root, per
#      OGNI driver nut-driver-* effettivamente installato (non solo usbhid-ups).
log() { logger -t nut-manager-fix-acl "$1"; }

link_one() {
	SRC="$1"   # file reale installato da opkg (dest-root /usr/local)
	DST="$2"   # path dentro la vera directory scansionata (risolta via symlink /usr/share)
	[ ! -f "$SRC" ] && { log "ERRORE: sorgente non trovata: $SRC"; return 1; }
	mkdir -p "$(dirname "$DST")"
	if [ -L "$DST" ] && [ "$(readlink "$DST")" = "$SRC" ]; then
		return 0
	fi
	rm -f "$DST" 2>/dev/null
	ln -s "$SRC" "$DST"
	if [ $? -eq 0 ]; then
		log "collegato: $DST -> $SRC"
		return 0
	else
		log "ERRORE: symlink fallito: $DST -> $SRC"
		return 1
	fi
}

# 6) Librerie condivise mancanti per QUALUNQUE binario lanciato da processi che NON
#    controlliamo (es. il driver NUT "usbhid-ups" lanciato da procd via
#    /etc/init.d/nut-server, non dai nostri script): stesso bug dest-root di
#    libupsclient.so.6 (risolto con LD_LIBRARY_PATH nei NOSTRI script), ma qui non possiamo
#    iniettare una variabile d'ambiente nel processo di qualcun altro. Confermato dall'utente
#    via SSH: "usbhid-ups -a ups -D" lanciato a mano muore all'istante con "Error loading
#    shared library libudev.so.1: No such file or directory" (dipendenza di libusb-1.0.so.0),
#    file reale e presente sotto dest-root in /usr/local/usr/lib/libudev.so.1 ma mai risolto
#    perche' li' non cerca nessuno. FIX GLOBALE: musl (confermato: /lib/ld-musl-armhf.so.1
#    presente) legge /etc/ld-musl-<arch>.path ad OGNI avvio di processo (nessuna cache, a
#    differenza di ldconfig/glibc) per le directory di libreria aggiuntive - gia' esistente
#    su questo firmware con "/lib","/usr/lib","/usr/local/lib" (confermato via cat), ma MANCA
#    "/usr/local/usr/lib" (dove finiscono i file il cui path originale era sotto /usr/lib,
#    come libupsclient/libudev - pattern dest-root gia' noto). Aggiungere una riga qui vale
#    per OGNI processo del sistema, non serve LD_LIBRARY_PATH ne' overlay mount su /usr/lib
#    (che abbiamo gia' revertito perche' rompeva opkg, vedi punto 3bis). Il file e' sotto /etc,
#    NON sotto dest-root (e' un file del firmware, non installato da un pacchetto), quindi un
#    factory reset lo ripristina da /rom/etc/ld-musl-armhf.path (confermato stesso contenuto
#    SENZA la nostra riga) - va quindi riapplicato ad ogni boot come tutto il resto qui.
ensure_ld_musl_path() {
	LD_PATH_FILE=$(ls /etc/ld-musl-*.path 2>/dev/null | head -n1)
	if [ -z "$LD_PATH_FILE" ]; then
		log "ERRORE: nessun /etc/ld-musl-*.path trovato su questo firmware"
		return 1
	fi
	if grep -qxF "/usr/local/usr/lib" "$LD_PATH_FILE" 2>/dev/null; then
		return 0
	fi
	echo "/usr/local/usr/lib" >> "$LD_PATH_FILE"
	if [ $? -eq 0 ]; then
		log "aggiunta /usr/local/usr/lib a $LD_PATH_FILE"
		return 0
	else
		log "ERRORE: scrittura fallita su $LD_PATH_FILE"
		return 1
	fi
}

bridge_dir() {
	REAL_DIR="$1"   # directory reale read-only (es. /usr/lib/lua/api/services)
	[ ! -d "$REAL_DIR" ] && { log "ERRORE: $REAL_DIR non esiste"; return 1; }

	# BUG STORICO GRAVE (rev.1.0.61, confermato via SSH dopo mesi di funzionamento apparente):
	# le revisioni precedenti usavano upperdir="/overlay/root/upper${REAL_DIR}" - la STESSA,
	# IDENTICA porzione di storage fisico gia' usata dall'overlay di sistema su /usr/local
	# (quel mount ha upperdir=/overlay/root/upper, senza alcun suffisso: un file scritto sotto
	# /usr/local/X e' fisicamente lo stesso file di /overlay/root/upper/X). Due overlay
	# INDIPENDENTI montati sulla stessa porzione fisica (il nostro su REAL_DIR, quello di sistema
	# su /usr/local) mantengono cache delle dentry SEPARATE e INCONSISTENTI: confermato due volte,
	# in due forme diverse:
	#   1) simlink/file creati da NOI dentro REAL_DIR (es. /lib/nut/<driver>) restavano invisibili
	#      o fallivano con "ln: Stale file handle";
	#   2) PIU' GRAVE: scritture fatte da OPKG stesso attraverso /usr/local (es. installazione di
	#      nut-server) fallivano silenziosamente con errori non fatali tipo
	#      "Warning when extracting archive entry '/usr/local/usr/sbin/upsd': Failed to create
	#      dir '/usr/local/usr/sbin' (errno=116 ESTALE / errno=2)" - opkg segnava comunque il
	#      pacchetto come installato con successo (exit 0), ma il file NON veniva mai scritto su
	#      disco. upsd/upsdrvctl risultavano quindi "installati" per opkg ma assenti dal
	#      filesystem, causando un crash-loop istantaneo (fallimento di exec, non un crash a
	#      runtime) ogni volta che procd provava ad avviarli.
	# FIX: upperdir isolato in una porzione di storage dedicata, mai condivisa con NESSUN altro
	# overlay del firmware. Di conseguenza non c'e' piu' "visibilita' gratuita" per coincidenza
	# fisica: ogni file deve essere reso visibile con un symlink esplicito (vedi link_tree sotto).
	UPPER_DIR="/overlay/nut-manager-bridge${REAL_DIR}"
	WORK_DIR="/overlay/nut-manager-bridge${REAL_DIR}.work"
	if mount | grep -q "workdir=${WORK_DIR}"; then
		return 0
	fi

	# Un overlay QUALSIASI gia' montato su REAL_DIR con un workdir diverso dal nostro (tipicamente
	# la vecchia versione, difettosa, con upperdir condiviso) va smontato PRIMA di montare il
	# nostro: altrimenti si impilano overlay su overlay senza mai sostituire quello difettoso
	# (confermato via SSH: "mount" mostrava DUE overlay indipendenti impilati sulla stessa
	# REAL_DIR dopo un opkg upgrade senza pulizia esplicita).
	while mount | grep -qE "on ${REAL_DIR} type overlay"; do
		umount "${REAL_DIR}" 2>/dev/null || umount -l "${REAL_DIR}" 2>/dev/null || break
	done

	mkdir -p "$UPPER_DIR" "$WORK_DIR"
	mount -t overlay overlay -o lowerdir="${REAL_DIR}",upperdir="${UPPER_DIR}",workdir="${WORK_DIR}" "${REAL_DIR}"
	if [ $? -eq 0 ]; then
		log "overlay isolato montato su ${REAL_DIR}"
		return 0
	else
		log "ERRORE: mount overlay fallito su ${REAL_DIR}"
		return 1
	fi
}

# Con l'upperdir isolato (vedi sopra), un file installato da opkg sotto dest-root
# (/usr/local<percorso originale> - semplice concatenazione, confermato via "opkg files" per
# nut-server/nut-upsmon/nut-driver-riello_usb: NON esiste alcuna vera regola "doppia usr", e'
# solo che molti pacchetti hanno percorso originale che inizia gia' per "/usr/...") non e' piu'
# visto automaticamente dentro REAL_DIR. link_tree ricrea un symlink esplicito per OGNI file
# trovato sotto /usr/local<REAL_DIR>, preservando eventuali sottodirectory (es. hotplug.d/usb/).
link_tree() {
	REAL_DIR="$1"
	SRC_DIR="/usr/local${REAL_DIR}"
	[ -d "$SRC_DIR" ] || return 0
	TMPLIST="/tmp/.nut-manager-link-tree.$$"
	( cd "$SRC_DIR" && find . -type f ) > "$TMPLIST" 2>/dev/null
	while IFS= read -r rel; do
		rel="${rel#./}"
		[ -z "$rel" ] && continue
		mkdir -p "$(dirname "${REAL_DIR}/${rel}")"
		link_one "${SRC_DIR}/${rel}" "${REAL_DIR}/${rel}" || FAILED=1
	done < "$TMPLIST"
	rm -f "$TMPLIST"
}

# rev.1.0.67 - BUG CRITICO RISOLTO (secondo colpevole indipendente, dopo /etc/hotplug.d in
# rev.1.0.66): bisecando ulteriormente (DIAGNOSTICA7, 8, 9) con l'overlay su /etc/hotplug.d gia'
# rimosso, il blocco di rete al riavvio fisico si ripresentava IDENTICO con SOLO l'overlay su
# "/usr/lib/lua/api/services" attivo (DIAGNOSTICA8, confermato dall'utente), anche a START=69
# (gia' tardissimo - quindi non e' una questione di ordine rispetto agli altri init.d script).
# Causa probabile: come /etc/hotplug.d, anche questa directory viene letta da un demone di
# sistema (uhttpd, per i moduli Lua API VUCI) durante una finestra di avvio che resta "attiva"
# anche oltre la sola sequenza init.d. CONFERMATO (DIAGNOSTICA9): montando questo overlay in
# background, ritardato di 60 secondi e staccato dal ritorno di start_service(), il router resta
# raggiungibile. "/usr/sbin" e "/lib" restano invece sicuri montati SUBITO (mai usati da nessun
# processo prima che nut-server li usi, a START=70, dopo di noi) - vedi "--lua-bridge-only" sotto
# per la funzione dedicata, invocata dall'init script 60s dopo il boot.
# === BUILD DIAGNOSTICA15 (non una release): DIAGNOSTICA14 (/lib+lua/services insieme, entrambi
# immediati) e' FALLITO, confutando l'ipotesi del "genitore /usr condiviso" (/lib e
# /usr/lib/lua/api/services hanno genitori diversi eppure il blocco si e' ripresentato). Nuova
# ipotesi: non e' la COPPIA di directory che conta, ma il TEMPO - /usr/lib/lua/api/services e'
# incompatibile con QUALUNQUE altro overlay simultaneo SOLO se montato nella finestra di boot
# "attiva". Questo test ritarda ENTRAMBI gli overlay della coppia gia' nota come fallimentare
# (sbin+lua/services, DIAGNOSTICA13) di 60s insieme, in sequenza, nello stesso subshell in
# background - se questo e' SICURO, il problema e' di finestra temporale, non di combinazione.
# DIAGNOSTICA15 e' FALLITO anch'esso (60s insieme non basta). DIAGNOSTICA16 (questa build):
# stesso identico meccanismo, ma l'init script ritarda la chiamata di 120s invece di 60s (su
# richiesta esplicita dell'utente, ipotesi: 60s potrebbe non essere quiescenza sufficiente).
# DIAGNOSTICA18: test dal vivo via SSH (senza alcun riavvio, sistema gia' assestato da minuti)
# confermato dall'utente che TUTTI E 3 gli overlay insieme (/usr/sbin, /usr/lib/lua/api/services,
# /lib) sono sicuri quando montati a sistema assestato - quindi il problema e' davvero la
# finestra di avvio, non le directory in se'. Questa build ritarda il bridge COMPLETO (tutti e 3
# gli overlay + i symlink driver) di 300s (5 minuti) dal boot, invece dei 60s/120s gia' falliti.
if [ "$1" = "--delayed-bridge" ]; then
	FAILED=0
	bridge_dir "/usr/sbin" || FAILED=1
	link_tree "/usr/sbin"
	bridge_dir "/usr/lib/lua/api/services" || FAILED=1
	link_tree "/usr/lib/lua/api/services"
	bridge_dir "/lib" || FAILED=1
	mkdir -p /lib/nut
	link_tree "/lib/nut"
	log "bridge ritardato (sbin+lua/services+lib insieme, invocato dall'init script) completato, exit=$FAILED"
	exit $FAILED
fi

FAILED=0
ensure_ld_musl_path || FAILED=1
link_one "/usr/local/usr/share/rpcd/acl.d/nut_manager.json" "/usr/local/share/rpcd/acl.d/nut_manager.json" || FAILED=1

# path.d NON va bridgeato (vedi punto 2 sopra): uhttpd lo trova gia' da solo sotto dest-root.
# Se un vecchio symlink residuo di una revisione precedente dello script fosse ancora presente,
# lo rimuoviamo per evitare "Duplicate route handler".
if [ -L "/usr/local/share/vuci/path.d/nut_manager.json" ]; then
	case "$(readlink "/usr/local/share/vuci/path.d/nut_manager.json")" in
		/usr/local/usr/*) rm -f "/usr/local/share/vuci/path.d/nut_manager.json"; log "rimosso vecchio symlink path.d non piu' necessario" ;;
	esac
fi

# DIAGNOSTICA15: /usr/sbin e /usr/lib/lua/api/services NON vengono montati qui (immediato) - sono
# entrambi spostati nel ramo "--delayed-bridge" sopra, invocato 60s dopo il boot dall'init script.
# /lib disattivato per questo test (isolare SOLO la coppia sbin+lua/services, gia' nota come
# fallimentare se immediata - DIAGNOSTICA13 - testando ora se ritardarla insieme la rende sicura).
# bridge_dir "/lib" || FAILED=1
# mkdir -p /lib/nut
# link_tree "/lib/nut"

# /etc/hotplug.d - rev.1.0.69: NON VIENE PIU' TOCCATA, IN NESSUN MODO (ne' overlay, ne' symlink,
# ne' subito ne' ritardato). Causa reale, confermata dopo un mese di bisezione (DIAGNOSTICA1..20,
# vedi storia completa nell'init script): qualunque entry nostra dentro questa directory, se
# presente durante la finestra attiva di boot in cui hotplug2/procd la usa (eventi USB/rete),
# causa un blocco totale di rete recuperabile solo con un factory reset. Peggio ancora, essendo
# "/etc" nel root-overlay PERSISTENTE, un symlink ritardato (DIAGNOSTICA20: creato a +120s) non
# risolve nulla: protegge solo il primo boot dopo la creazione, poi resta scritto su disco e
# ricompare gia' presente fin dall'inizio di OGNI riavvio successivo, riproducendo il blocco
# sempre. L'unico motivo per cui bridgeavamo questa directory era rendere visibile lo script
# ufficiale di NUT "30-libhid-ups" (fix permessi USB on "add" event) - ma quel fix e' GIA'
# ottenuto in modo persistente e indipendente dal timing hotplug da add_to_group() in
# nut-manager-apply.sh (utente "nut" nel gruppo "dialout", vedi commento li' per i dettagli).
# Nessun'altra funzionalita' dipende da /etc/hotplug.d. Quindi: zero rischio residuo, perche'
# zero azioni su questa directory, per sempre.

# 7) BUG SCOPERTO rev.1.0.62 (confermato dall'utente via SSH dopo un factory reset + opkg install
#    manuale SENZA riavvio del router nel mezzo): la WebUI restituiva "fix_acl: Endpoint not
#    implemented" (code 122) nonostante questo script fosse gia' girato con successo (bridge
#    montato, file collegati correttamente su disco, trace log con exit=0). Causa reale
#    (confermata empiricamente: un restart di SOLO rpcd non risolveva nulla - "ubus list"
#    restava senza l'endpoint - mentre un restart di uhttpd si'): i moduli Lua API di VUCI
#    vengono caricati da uhttpd stesso (non da rpcd/ubus), che li legge una sola volta al
#    proprio avvio - se uhttpd e' gia' partito PRIMA che il nostro file diventi visibile sotto
#    /usr/lib/lua/api/services (es. router acceso da tempo, poi si installa il pacchetto a mano
#    senza riavviare), l'endpoint resta invisibile a tempo indeterminato finche' uhttpd non
#    viene riavviato esplicitamente.
#
# REGRESSIONE GRAVE rev.1.0.62 (confermata dall'utente: dopo un riavvio FISICO reale, il router
# e' rimasto completamente inaccessibile in rete - "nessuna porta aperta" - risolta solo con un
# hard reset): la revisione precedente chiamava QUI (incondizionatamente, anche durante il boot
# automatico via start_service() nel nostro init script, che ha START=05 - prestissimo nella
# sequenza di avvio) un "/etc/init.d/rpcd restart" sincrono. Se quella chiamata si blocca o
# impiega troppo cosi' presto nel boot (prima che ubus/rete/altri servizi siano pienamente
# pronti), l'intero start_service() del nostro init script resta bloccato in attesa, e procd -
# che aspetta il ritorno di start_service() prima di proseguire con il resto della sequenza di
# init.d - blocca l'INTERO boot con esso: nessun servizio successivo (dropbear/ssh, uhttpd
# stesso, firewall) arriva mai a partire. Un riavvio di un demone di sistema (rpcd O uhttpd) e'
# quindi vietato durante il boot automatico - va fatto SOLO quando invocato manualmente dalla
# WebUI (il sistema e' gia' provatamente avviato e in rete in quel momento, dato che l'utente ci
# sta proprio navigando sopra), MAI dentro start_service(). FIX: il riavvio avviene solo se lo
# script riceve esplicitamente l'argomento "--web-restart" (passato da FixAclAction in
# function_nut_manager.lua quando l'utente preme "Fix" dalla WebUI - il boot automatico non lo
# passa mai), ed e' comunque lanciato COMPLETAMENTE in background e distaccato (mai in attesa del
# suo completamento), cosi' anche un eventuale blocco di uhttpd non puo' mai bloccare questo
# script ne' chi lo ha chiamato.
if [ "$1" = "--web-restart" ]; then
	( /etc/init.d/uhttpd restart >/dev/null 2>&1 & )
	log "riavvio di uhttpd richiesto (invocazione manuale da WebUI), lanciato in background"
fi

# Forza rpcd a rileggere acl.d: senza questa chiamata il nuovo scope "services/nut_manager" non
# viene mai incluso in NESSUNA sessione, nemmeno dopo un restart completo di rpcd.
ubus call session reload_acls '{}' >/dev/null 2>&1
log "reload_acls chiamato - fare logout/login per ottenere una sessione con i nuovi permessi"

exit $FAILED
