local FunctionService = require("api/FunctionService")
local ubus = require("ubus")

local NutManager = FunctionService:new()

local function find_script(name)
	local candidates = { "/usr/libexec/"..name, "/usr/local/usr/libexec/"..name }
	for _, path in ipairs(candidates) do
		local f = io.open(path, "r"); if f then f:close(); return path end
	end
	return candidates[1]
end

local function exec_privileged(command, params)
	local conn = ubus.connect()
	if not conn then return false, "", "ubus connect failed" end
	local result = conn:call("file", "exec", { command=command, params=params or {} })
	conn:close()
	if not result then return false, "", "ubus call returned no result" end
	return (result.code == 0), result.stdout or "", result.stderr or ""
end

-- I nostri script scrivono tutto l'output diagnostico su logger (syslog), non su
-- stdout/stderr: senza questo, il chiamante vede sempre "" anche quando qualcosa fallisce
-- davvero (es. pacchetto non trovato nel feed). Qui recuperiamo le ultime righe di syslog
-- per il tag dello script cosi' l'errore reale arriva fino alla UI invece di sparire nel nulla.
local function tail_syslog(tag, lines)
	local handle = io.popen("logread 2>/dev/null | grep -F '"..tag.."' | tail -n "..(lines or 15))
	local output = handle and handle:read("*a") or ""
	if handle then handle:close() end
	return (output:gsub("%s+$", ""))
end

-- rev.1.0.74: webhook "Dati Router"/"Dati SIM" - dati letti via ubus (non da upsc), per
-- permettere all'utente di includere nei webhook anche informazioni di sistema/SIM oltre a
-- quelle dell'UPS. Nomi oggetti/metodi/campi confermati dall'utente via SSH su questo RUTX09
-- (RUTOS, modem Quectel EG060K-EA, "ubus -v list system/gsm/gsm.modem0/network.interface.*" +
-- chiamate di prova - vedi sessione del 2026-12-14). "sim.iccid" e "sim.operator" sono best
-- effort: nessuna SIM era inserita durante il test quindi i nomi di campo del caso di
-- successo (get_iccid/get_service_provider) non sono stati confermati - restano vuoti finche'
-- non vengono verificati con una SIM reale inserita.
local function safe_tostring(v)
	if v == nil then return "" end
	if type(v) == "boolean" then return v and "true" or "false" end
	return tostring(v)
end

local function ubus_call(conn, obj, method, params)
	local ok, result = pcall(function() return conn:call(obj, method, params or {}) end)
	if not ok or type(result) ~= "table" then return nil end
	return result
end

function NutManager:GET_TYPE_router_fields()
	local out = {}
	local conn = ubus.connect()
	if conn then
		local board = ubus_call(conn, "system", "board", {})
		if board then
			out["router.hostname"] = safe_tostring(board.hostname)
			out["router.model"] = safe_tostring(board.model)
			out["router.kernel"] = safe_tostring(board.kernel)
			out["router.board_name"] = safe_tostring(board.board_name)
		end
		local info = ubus_call(conn, "system", "info", {})
		if info then
			out["router.uptime_s"] = safe_tostring(info.uptime)
			if type(info.load) == "table" then
				-- i valori "load" di ubus "system info" sono in virgola fissa, scala 65536
				-- (stessa convenzione del kernel Linux/sysinfo) - confermato coerente con un
				-- router inattivo: 5248/1408/1344 -> ~0.08/0.02/0.02.
				out["router.load_1min"] = string.format("%.2f", (tonumber(info.load[1]) or 0) / 65536)
				out["router.load_5min"] = string.format("%.2f", (tonumber(info.load[2]) or 0) / 65536)
				out["router.load_15min"] = string.format("%.2f", (tonumber(info.load[3]) or 0) / 65536)
			end
			if type(info.memory) == "table" then
				out["router.mem_total_kb"] = safe_tostring(math.floor((tonumber(info.memory.total) or 0) / 1024))
				out["router.mem_free_kb"] = safe_tostring(math.floor((tonumber(info.memory.free) or 0) / 1024))
				out["router.mem_available_kb"] = safe_tostring(math.floor((tonumber(info.memory.available) or 0) / 1024))
			end
		end

		-- rev.1.0.76: dati di "produzione" del dispositivo (seriale, batch, bootloader, MAC) -
		-- confermati dall'utente via "ubus call mnfinfo get" (plugin rpcd /usr/lib/rpcd/
		-- mnfinfo.so - NON /etc/board.json, che non li contiene). Esclusi DELIBERATAMENTE
		-- "sim1_pin"/"sim2_pin": un PIN SIM non deve mai finire in un webhook.
		local mnf = ubus_call(conn, "mnfinfo", "get", {})
		local m = (mnf and type(mnf.mnfinfo) == "table") and mnf.mnfinfo or nil
		if m then
			out["router.product_code"] = safe_tostring(m.name)
			out["router.serial"] = safe_tostring(m.serial)
			out["router.hw_revision"] = safe_tostring(m.hwver)
			out["router.batch"] = safe_tostring(m.batch)
			out["router.bootloader"] = safe_tostring(m.blver)
			out["router.branch"] = safe_tostring(m.branch)
			out["router.mac_lan"] = safe_tostring(m.mac)
			out["router.mac_wan"] = safe_tostring(m.macEth)
		end
		conn:close()
	end
	return self:ResponseOK(out)
end

-- Traffico per interfaccia mobile: il nome del device reale (es. "wwan0"/"rmnet_data0") si
-- legge da network.interface.<nome> status (campo "l3_device", o "device" a seconda del proto)
-- SOLO quando l'interfaccia e' up - altrimenti il device non esiste ancora e i contatori
-- restano vuoti (comportamento corretto, non un errore: nessuna SIM/connessione attiva).
local function collect_iface_traffic(conn, prefix, out, ifname)
	local status = ubus_call(conn, "network.interface."..ifname, "status", {})
	if not status then return end
	out[prefix..".up"] = safe_tostring(status.up)
	local devname = status.l3_device or status.device
	if type(devname) ~= "string" or devname == "" then return end
	local dev = ubus_call(conn, "network.device", "status", { name = devname })
	if dev and type(dev.statistics) == "table" then
		out[prefix..".rx_bytes"] = safe_tostring(dev.statistics.rx_bytes)
		out[prefix..".tx_bytes"] = safe_tostring(dev.statistics.tx_bytes)
	end
end

function NutManager:GET_TYPE_sim_fields()
	local out = {}
	local conn = ubus.connect()
	if conn then
		local info = ubus_call(conn, "gsm.modem0", "info", {})
		local cache = (info and type(info.cache) == "table") and info.cache or {}
		out["sim.imei"] = safe_tostring(cache.imei)
		out["sim.modem_serial"] = safe_tostring(cache.serial_num)
		out["sim.reg_status"] = safe_tostring(cache.reg_stat_str)
		if info then
			out["sim.modem_model"] = safe_tostring(info.model)
			out["sim.modem_manufacturer"] = safe_tostring(info.manuf)
		end
		if cache.temperature ~= nil then
			out["sim.modem_temperature_c"] = string.format("%.1f", (tonumber(cache.temperature) or 0) / 10)
		end

		-- rev.1.0.76: ICCID "di boot" per slot, da "ubus call mnfinfo get" (confermato
		-- dall'utente) - disponibile anche quando la SIM non e' fisicamente inserita ORA (e'
		-- l'ultimo ICCID noto a quello slot), a differenza di "sim.iccid" sotto che e' live e
		-- richiede una SIM inserita in questo momento. "N/A" quando non ancora noto.
		local mnf = ubus_call(conn, "mnfinfo", "get", {})
		local m = (mnf and type(mnf.mnfinfo) == "table") and mnf.mnfinfo or nil
		if m then
			out["sim.slot1_boot_iccid"] = safe_tostring(m.sim1_boot_iccid)
			out["sim.slot2_boot_iccid"] = safe_tostring(m.sim2_boot_iccid)
		end

		local slot = ubus_call(conn, "gsm.modem0", "get_sim_slot", {})
		if slot then out["sim.active_slot"] = safe_tostring(slot.index) end

		local pin = ubus_call(conn, "gsm.modem0", "get_pin_state", {})
		if pin then out["sim.pin_state"] = safe_tostring(pin.state) end

		local net = ubus_call(conn, "gsm.modem0", "get_network_info", {})
		if net then
			out["sim.net_mode"] = safe_tostring(net.net_mode)
			out["sim.band"] = safe_tostring(net.band)
		end

		local sig = ubus_call(conn, "gsm.modem0", "get_signal_quality_value", {})
		if sig then out["sim.signal_quality"] = safe_tostring(sig.signal_quality_value) end

		local iccid = ubus_call(conn, "gsm.modem0", "get_iccid", {})
		if iccid and not iccid.error then out["sim.iccid"] = safe_tostring(iccid.iccid) end

		-- rev.1.0.77: nomi campo confermati dall'utente con SIM reale inserita (Vodafone IT):
		-- {"plmn":22210,"full_name":"vodafone IT","short_name":"vodafone IT"} - NON "provider"/
		-- "name"/"operator" come ipotizzato prima (mai confermati, erano un guess).
		local provider = ubus_call(conn, "gsm.modem0", "get_service_provider", {})
		if provider and not provider.error then
			out["sim.operator"] = safe_tostring(provider.full_name or provider.short_name)
		end

		-- rev.1.0.77: cella servente - confermato dall'utente (LTE, lista con 1 elemento quando
		-- registrato). "earfcn" e' l'ARFCN per LTE.
		local cell = ubus_call(conn, "gsm.modem0", "get_serving_cell", {})
		local c = (cell and type(cell.list) == "table") and cell.list[1] or nil
		if c then
			out["sim.cell_id"] = safe_tostring(c.cellid)
			out["sim.tac"] = safe_tostring(c.tac)
			out["sim.mcc"] = safe_tostring(c.mcc)
			out["sim.mnc"] = safe_tostring(c.mnc)
			out["sim.arfcn"] = safe_tostring(c.earfcn)
			out["sim.access_technology"] = safe_tostring(c.access_technology)
		end

		-- rev.1.0.77: stato registrazione piu' descrittivo ("Registered, home") rispetto a
		-- "sim.reg_status" (da gsm.modem0 info cache.reg_stat_str) - confermato dall'utente.
		local regall = ubus_call(conn, "gsm.modem0", "get_net_reg_stat_all", {})
		if regall then
			out["sim.reg_status_detail"] = safe_tostring(regall.status)
			out["sim.access_technology_reg"] = safe_tostring(regall.act)
		end

		-- rev.1.0.77: modalita' d'uso del modem ("data"/etc.) - confermato dall'utente.
		local ue = ubus_call(conn, "gsm.modem0", "get_ue_usage_cfg", {})
		if ue then out["sim.ue_usage_mode"] = safe_tostring(ue.mode) end

		collect_iface_traffic(conn, "sim.mob1", out, "mob1s1a1")
		collect_iface_traffic(conn, "sim.mob2", out, "mob1s2a1")
		conn:close()
	end
	return self:ResponseOK(out)
end

function NutManager:GET_TYPE_status()
	-- LD_LIBRARY_PATH: libupsclient.so.6 (dipendenza di upsc) vive sotto dest-root in
	-- /usr/local/usr/lib, mai bridgeata a /usr/lib (vedi nut-manager-fix-acl.sh, punto 3bis:
	-- un bridge piu' ampio collideva con /usr/lib/opkg/info e rompeva opkg remove/install).
	local handle = io.popen("LD_LIBRARY_PATH=/usr/local/usr/lib:$LD_LIBRARY_PATH upsc $(LD_LIBRARY_PATH=/usr/local/usr/lib:$LD_LIBRARY_PATH upsc -l 2>/dev/null | head -n1) 2>/dev/null")
	local output = handle and handle:read("*a") or ""
	if handle then handle:close() end
	if output == "" then return self:ResponseOK({ connected=false, raw="" }) end
	return self:ResponseOK({ connected=true, raw=output })
end

function NutManager:GET_TYPE_drivers()
	local script = find_script("nut-manager-list-drivers.sh")
	local handle = io.popen(script.." 2>/dev/null")
	local output = handle and handle:read("*a") or "[]"
	if handle then handle:close() end
	return self:ResponseOK({ drivers_json=output })
end

function NutManager:GET_TYPE_install()
	local script = find_script("nut-manager-check-status.sh")
	local handle = io.popen(script.." 2>/dev/null")
	local output = handle and handle:read("*a") or "{}"
	if handle then handle:close() end
	return self:ResponseOK({ status_json=output })
end

-- Tab "Comandi" (restyling UI): elenco dinamico via upscmd -l (vedi
-- nut-manager-list-commands.sh). Scritto insieme agli script shell in una sessione
-- precedente, ma dimenticato qui lato Lua: "Endpoint for 'commands' not implemented"
-- confermato dall'utente - il framework risponde cosi' quando non esiste nessun metodo
-- GET_TYPE_<service_group> per un dato service_group, prima ancora di toccare il nostro
-- codice. Aggiunto ora insieme all'azione per eseguire il comando scelto.
function NutManager:GET_TYPE_commands()
	local script = find_script("nut-manager-list-commands.sh")
	local handle = io.popen(script.." 2>/dev/null")
	local output = handle and handle:read("*a") or "[]"
	if handle then handle:close() end
	return self:ResponseOK({ commands_json=output })
end

function NutManager:ExecCommandAction()
	-- Stessa convenzione {data:{...}} di InstallDriverAction sopra: self.arguments.data.
	local args = self.arguments.data or {}
	local command = args.command
	if not command then
		self:add_error(100, "command is required", "command")
		return self:ResponseOK({ success=false, detail="command is required" })
	end
	local script = find_script("nut-manager-exec-command.sh")
	local ok, stdout, stderr = exec_privileged(script, { command })
	local detail = stdout ~= "" and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-exec-command", 10) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local exec_command = NutManager:action("exec_command", NutManager.ExecCommandAction)
local command_opt = exec_command:option("command")
command_opt.require = true; command_opt.maxlength = 128

function NutManager:ApplyConfigAction()
	local script = find_script("nut-manager-apply.sh")
	local ok, stdout, stderr = exec_privileged(script, {})
	local detail = ok and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-apply", 15) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local apply_config = NutManager:action("apply_config", NutManager.ApplyConfigAction)

-- rev.1.0.78: richiesto dall'utente dopo aver osservato il driver riello_usb bloccarsi
-- occasionalmente (bug noto upstream networkupstools/nut#2159) in modo che "Apply & Restart NUT"
-- da solo non risolve, ma scollegare/ricollegare FISICAMENTE il cavo USB si'. Questo bottone fa
-- la stessa cosa in software (soft-disconnect/reconnect via sysfs "authorized"), vedi
-- nut-manager-usb-reset.sh per i dettagli. Risposta rapida (come ApplyConfigAction): il grosso
-- del lavoro (attesa ri-enumerazione + riavvio servizi) gira in background nello script stesso,
-- stesso meccanismo/status-file di nut-manager-apply.sh (lezione v1.0.73: mai un ciclo con sleep
-- multipli dentro la chiamata ubus sincrona).
function NutManager:UsbResetAction()
	local script = find_script("nut-manager-usb-reset.sh")
	local ok, stdout, stderr = exec_privileged(script, {})
	local detail = ok and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-usb-reset", 15) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local usb_reset = NutManager:action("usb_reset", NutManager.UsbResetAction)

function NutManager:RestoreInstallAction()
	local script = find_script("nut-manager-restore.sh")
	local ok, stdout, stderr = exec_privileged(script, {})
	local detail = stdout ~= "" and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-restore", 15) end
	return self:ResponseOK({ success=ok and detail:find("OK")~=nil, detail=detail })
end
local restore_install = NutManager:action("restore_install", NutManager.RestoreInstallAction)

function NutManager:InstallDriverAction()
	-- NB: self.arguments.data e' dove finiscono davvero i campi del body (stessa
	-- convenzione {data:{...}} di ConfigService). Confermato in produzione in due modi:
	-- 1) con body {data:{driver_pkg:"x"}}, self.arguments risultava {data=<tabella con
	--    driver_pkg>}, quindi "self.arguments.driver_pkg" (senza .data) era sempre nil;
	-- 2) rimuovendo il wrapper lato client (body {driver_pkg:"x"} senza "data"), il
	--    framework stesso rifiuta la richiesta PRIMA del nostro codice con "No arguments
	--    provided for action" (HTTP 422) - quindi il wrapper {data:{...}} e' obbligatorio
	--    e il codice qui sotto deve leggere da self.arguments.data, non da self.arguments.
	local args = self.arguments.data or {}
	local driver_name = args.driver_pkg
	if not driver_name then
		self:add_error(100, "driver_pkg is required", "driver_pkg")
		return self:ResponseOK({ success=false, detail="driver_pkg is required" })
	end
	local script = find_script("nut-manager-install.sh")
	local ok, stdout, stderr = exec_privileged(script, { driver_name })
	local detail = ok and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-install", 25) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local install_driver = NutManager:action("install_driver", NutManager.InstallDriverAction)
local driver_pkg_opt = install_driver:option("driver_pkg")
driver_pkg_opt.require = true; driver_pkg_opt.maxlength = 128

function NutManager:FixAclAction()
	-- rev.1.0.63: "--web-restart" dice allo script che questa e' un'invocazione MANUALE da
	-- WebUI (quindi il sistema e' gia' completamente avviato e di rete funzionante - l'utente
	-- sta proprio guardando questa pagina) - SOLO in quel caso lo script puo' provare a
	-- riavviare uhttpd per fargli ricaricare i moduli Lua API appena diventati visibili dopo
	-- un'installazione/upgrade senza riavvio del router. Il boot automatico (init script
	-- nut-manager-acl-bridge, start_service()) NON passa questo flag - vedi fix-acl.sh per il
	-- motivo (un riavvio di un servizio di rete durante il boot vero e proprio ha rischiato di
	-- bloccare l'intera sequenza di avvio, confermato dall'utente: router senza piu' nessuna
	-- porta di rete aperta dopo un riavvio fisico, risolto solo con un secondo hard reset).
	local script = find_script("nut-manager-fix-acl.sh")
	local ok, stdout, stderr = exec_privileged(script, { "--web-restart" })
	local detail = ok and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-fix-acl", 15) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local fix_acl = NutManager:action("fix_acl", NutManager.FixAclAction)

-- Tab "Webhook" (restyling UI): stesso pattern FunctionService del tab Comandi, invece di una
-- ConfigService "typed section" (multi-istanza) mai verificata su questo framework - vedi
-- nut-manager-list-webhooks.sh/nut-manager-save-webhook.sh/nut-manager-delete-webhook.sh.
function NutManager:GET_TYPE_webhooks()
	local script = find_script("nut-manager-list-webhooks.sh")
	local handle = io.popen(script.." 2>/dev/null")
	local output = handle and handle:read("*a") or "[]"
	if handle then handle:close() end
	return self:ResponseOK({ webhooks_json=output })
end

function NutManager:SaveWebhookAction()
	local args = self.arguments.data or {}
	if not args.name or not args.url then
		self:add_error(100, "name and url are required", "name")
		return self:ResponseOK({ success=false, detail="name and url are required" })
	end
	local script = find_script("nut-manager-save-webhook.sh")
	local ok, stdout, stderr = exec_privileged(script, {
		args.id or "-", args.name, args.url, args.enabled or "1", args.trigger_mode or "time",
		args.interval_value or "15", args.interval_unit or "minutes",
		args.events or "", args.fields or "",
		args.signal_threshold or "10", args.datalimit_mb or "0", args.datalimit_period or "month",
	})
	local detail = stdout ~= "" and stdout or stderr
	if detail == "" then detail = tail_syslog("nut-manager-save-webhook", 15) end
	return self:ResponseOK({ success=ok, detail=detail })
end
local save_webhook = NutManager:action("save_webhook", NutManager.SaveWebhookAction)
-- Il framework rifiuta con "Invalid option" (codice 103) qualunque campo del body non
-- dichiarato qui esplicitamente, anche se il nostro codice lo legge solo da
-- self.arguments.data - stesso comportamento gia' visto con command/driver_pkg, ma li'
-- c'era una sola opzione quindi il problema non si era mai manifestato finora. Tutti gli
-- altri campi sono opzionali (gestiti con "or <default>" dentro SaveWebhookAction), quindi
-- require resta false (default) per tutti tranne name/url.
local webhook_name_opt = save_webhook:option("name")
webhook_name_opt.require = true; webhook_name_opt.maxlength = 64
local webhook_url_opt = save_webhook:option("url")
webhook_url_opt.require = true; webhook_url_opt.maxlength = 255
local webhook_id_save_opt = save_webhook:option("id")
webhook_id_save_opt.maxlength = 64
local webhook_enabled_opt = save_webhook:option("enabled")
webhook_enabled_opt.maxlength = 8
local webhook_mode_opt = save_webhook:option("trigger_mode")
webhook_mode_opt.maxlength = 16
local webhook_ival_opt = save_webhook:option("interval_value")
webhook_ival_opt.maxlength = 8
local webhook_iunit_opt = save_webhook:option("interval_unit")
webhook_iunit_opt.maxlength = 16
local webhook_events_opt = save_webhook:option("events")
webhook_events_opt.maxlength = 192
-- rev.1.0.75: eventi "router" (REBOOT/MOBILE_UP/MOBILE_DOWN/SIGNAL_LOW/DATALIMIT), rilevati dal
-- dispatcher confrontando uptime/stato interfacce mobile/qualita' segnale/traffico ad ogni
-- ciclo con lo stato del ciclo precedente - vedi nut-manager-webhook-dispatch.sh.
local webhook_signal_threshold_opt = save_webhook:option("signal_threshold")
webhook_signal_threshold_opt.maxlength = 8
local webhook_datalimit_mb_opt = save_webhook:option("datalimit_mb")
webhook_datalimit_mb_opt.maxlength = 16
local webhook_datalimit_period_opt = save_webhook:option("datalimit_period")
webhook_datalimit_period_opt.maxlength = 16
local webhook_fields_opt = save_webhook:option("fields")
webhook_fields_opt.maxlength = 2048

function NutManager:DeleteWebhookAction()
	local args = self.arguments.data or {}
	local id = args.id
	if not id then
		self:add_error(100, "id is required", "id")
		return self:ResponseOK({ success=false, detail="id is required" })
	end
	local script = find_script("nut-manager-delete-webhook.sh")
	local ok, stdout, stderr = exec_privileged(script, { id })
	local detail = stdout ~= "" and stdout or stderr
	return self:ResponseOK({ success=ok, detail=detail })
end
local delete_webhook = NutManager:action("delete_webhook", NutManager.DeleteWebhookAction)
local webhook_id_opt = delete_webhook:option("id")
webhook_id_opt.require = true; webhook_id_opt.maxlength = 64

-- Toggle play/pausa diretto dall'elenco (senza riaprire il form intero): tocca solo "enabled".
function NutManager:ToggleWebhookAction()
	local args = self.arguments.data or {}
	local id = args.id
	local enabled = args.enabled
	if not id or (enabled ~= "0" and enabled ~= "1") then
		self:add_error(100, "id and enabled (0/1) are required", "id")
		return self:ResponseOK({ success=false, detail="id and enabled (0/1) are required" })
	end
	local script = find_script("nut-manager-toggle-webhook.sh")
	local ok, stdout, stderr = exec_privileged(script, { id, enabled })
	local detail = stdout ~= "" and stdout or stderr
	return self:ResponseOK({ success=ok, detail=detail })
end
local toggle_webhook = NutManager:action("toggle_webhook", NutManager.ToggleWebhookAction)
local webhook_toggle_id_opt = toggle_webhook:option("id")
webhook_toggle_id_opt.require = true; webhook_toggle_id_opt.maxlength = 64
local webhook_toggle_enabled_opt = toggle_webhook:option("enabled")
webhook_toggle_enabled_opt.require = true; webhook_toggle_enabled_opt.maxlength = 8

return NutManager
