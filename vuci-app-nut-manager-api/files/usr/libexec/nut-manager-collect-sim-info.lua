#!/usr/bin/env lua
-- nut-manager-collect-sim-info.lua - come nut-manager-collect-router-info.lua ma per i dati
-- del modem/SIM. Stessa logica di NutManager:GET_TYPE_sim_fields() in
-- function_nut_manager.lua - se cambi i campi qui, cambiali anche li' e viceversa.
--
-- rev.1.0.77: "sim.iccid"/"sim.operator"/cella servente/reg-status-detail/ue-usage-mode - nomi
-- campo confermati dall'utente con una SIM reale (Vodafone IT) inserita e connessa.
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

local function collect_iface_traffic(conn, prefix, ifname)
	local status = ubus_call(conn, "network.interface."..ifname, "status", {})
	if not status then return end
	emit(prefix..".up", safe_tostring(status.up))
	local devname = status.l3_device or status.device
	if type(devname) ~= "string" or devname == "" then return end
	local dev = ubus_call(conn, "network.device", "status", { name = devname })
	if dev and type(dev.statistics) == "table" then
		emit(prefix..".rx_bytes", safe_tostring(dev.statistics.rx_bytes))
		emit(prefix..".tx_bytes", safe_tostring(dev.statistics.tx_bytes))
	end
end

local conn = ubus.connect()
if not conn then os.exit(0) end

local info = ubus_call(conn, "gsm.modem0", "info", {})
local cache = (info and type(info.cache) == "table") and info.cache or {}
emit("sim.imei", safe_tostring(cache.imei))
emit("sim.modem_serial", safe_tostring(cache.serial_num))
emit("sim.reg_status", safe_tostring(cache.reg_stat_str))
if info then
	emit("sim.modem_model", safe_tostring(info.model))
	emit("sim.modem_manufacturer", safe_tostring(info.manuf))
end
if cache.temperature ~= nil then
	emit("sim.modem_temperature_c", string.format("%.1f", (tonumber(cache.temperature) or 0) / 10))
end

-- rev.1.0.76: ICCID "di boot" per slot, da "ubus call mnfinfo get" - disponibile anche senza
-- una SIM inserita adesso (e' l'ultimo ICCID noto a quello slot), a differenza di "sim.iccid"
-- sotto che e' live e richiede una SIM inserita in questo momento.
local mnf = ubus_call(conn, "mnfinfo", "get", {})
local m = (mnf and type(mnf.mnfinfo) == "table") and mnf.mnfinfo or nil
if m then
	emit("sim.slot1_boot_iccid", safe_tostring(m.sim1_boot_iccid))
	emit("sim.slot2_boot_iccid", safe_tostring(m.sim2_boot_iccid))
end

local slot = ubus_call(conn, "gsm.modem0", "get_sim_slot", {})
if slot then emit("sim.active_slot", safe_tostring(slot.index)) end

local pin = ubus_call(conn, "gsm.modem0", "get_pin_state", {})
if pin then emit("sim.pin_state", safe_tostring(pin.state)) end

local net = ubus_call(conn, "gsm.modem0", "get_network_info", {})
if net then
	emit("sim.net_mode", safe_tostring(net.net_mode))
	emit("sim.band", safe_tostring(net.band))
end

local sig = ubus_call(conn, "gsm.modem0", "get_signal_quality_value", {})
if sig then emit("sim.signal_quality", safe_tostring(sig.signal_quality_value)) end

local iccid = ubus_call(conn, "gsm.modem0", "get_iccid", {})
if iccid and not iccid.error then emit("sim.iccid", safe_tostring(iccid.iccid)) end

local provider = ubus_call(conn, "gsm.modem0", "get_service_provider", {})
if provider and not provider.error then
	emit("sim.operator", safe_tostring(provider.full_name or provider.short_name))
end

local cell = ubus_call(conn, "gsm.modem0", "get_serving_cell", {})
local c = (cell and type(cell.list) == "table") and cell.list[1] or nil
if c then
	emit("sim.cell_id", safe_tostring(c.cellid))
	emit("sim.tac", safe_tostring(c.tac))
	emit("sim.mcc", safe_tostring(c.mcc))
	emit("sim.mnc", safe_tostring(c.mnc))
	emit("sim.arfcn", safe_tostring(c.earfcn))
	emit("sim.access_technology", safe_tostring(c.access_technology))
end

local regall = ubus_call(conn, "gsm.modem0", "get_net_reg_stat_all", {})
if regall then
	emit("sim.reg_status_detail", safe_tostring(regall.status))
	emit("sim.access_technology_reg", safe_tostring(regall.act))
end

local ue = ubus_call(conn, "gsm.modem0", "get_ue_usage_cfg", {})
if ue then emit("sim.ue_usage_mode", safe_tostring(ue.mode)) end

collect_iface_traffic(conn, "sim.mob1", "mob1s1a1")
collect_iface_traffic(conn, "sim.mob2", "mob1s2a1")

conn:close()
