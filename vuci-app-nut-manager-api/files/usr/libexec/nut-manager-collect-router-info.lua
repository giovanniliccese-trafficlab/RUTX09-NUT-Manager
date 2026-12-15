#!/usr/bin/env lua
-- nut-manager-collect-router-info.lua - stampa su stdout le informazioni di sistema del router
-- nel formato "chiave: valore" (una per riga), lo stesso usato da "upsc" per i dati UPS, cosi'
-- nut-manager-webhook-dispatch.sh puo' limitarsi ad accodare questo output al RAW passato a
-- nut-manager-send-webhook.sh senza bisogno di alcuna modifica li'.
--
-- rev.1.0.74/1.0.76: logica gemella di NutManager:GET_TYPE_router_fields() in
-- function_nut_manager.lua (usata dalla WebUI per elencare i campi disponibili quando si
-- configura un webhook) - se cambi i campi qui, cambiali anche li' e viceversa.
local ok_ubus, ubus = pcall(require, "ubus")
if not ok_ubus then os.exit(0) end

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

local function emit(key, val)
	if val == nil or val == "" then return end
	print(key..": "..val)
end

local conn = ubus.connect()
if not conn then os.exit(0) end

local board = ubus_call(conn, "system", "board", {})
if board then
	emit("router.hostname", safe_tostring(board.hostname))
	emit("router.model", safe_tostring(board.model))
	emit("router.kernel", safe_tostring(board.kernel))
	emit("router.board_name", safe_tostring(board.board_name))
end

local info = ubus_call(conn, "system", "info", {})
if info then
	emit("router.uptime_s", safe_tostring(info.uptime))
	if type(info.load) == "table" then
		emit("router.load_1min", string.format("%.2f", (tonumber(info.load[1]) or 0) / 65536))
		emit("router.load_5min", string.format("%.2f", (tonumber(info.load[2]) or 0) / 65536))
		emit("router.load_15min", string.format("%.2f", (tonumber(info.load[3]) or 0) / 65536))
	end
	if type(info.memory) == "table" then
		emit("router.mem_total_kb", safe_tostring(math.floor((tonumber(info.memory.total) or 0) / 1024)))
		emit("router.mem_free_kb", safe_tostring(math.floor((tonumber(info.memory.free) or 0) / 1024)))
		emit("router.mem_available_kb", safe_tostring(math.floor((tonumber(info.memory.available) or 0) / 1024)))
	end
end

-- rev.1.0.76: dati di "produzione" (seriale, batch, bootloader, MAC) da "ubus call mnfinfo
-- get" (plugin rpcd /usr/lib/rpcd/mnfinfo.so - NON /etc/board.json, confermato non contenerli).
-- Esclusi DELIBERATAMENTE "sim1_pin"/"sim2_pin": un PIN SIM non deve mai finire in un webhook.
local mnf = ubus_call(conn, "mnfinfo", "get", {})
local m = (mnf and type(mnf.mnfinfo) == "table") and mnf.mnfinfo or nil
if m then
	emit("router.product_code", safe_tostring(m.name))
	emit("router.serial", safe_tostring(m.serial))
	emit("router.hw_revision", safe_tostring(m.hwver))
	emit("router.batch", safe_tostring(m.batch))
	emit("router.bootloader", safe_tostring(m.blver))
	emit("router.branch", safe_tostring(m.branch))
	emit("router.mac_lan", safe_tostring(m.mac))
	emit("router.mac_wan", safe_tostring(m.macEth))
end

conn:close()
