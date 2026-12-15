local ConfigService = require("api/ConfigService")
local NutServer = ConfigService:new({ delete = false, create = false })
local Cfg = NutServer:section("nut_manager", "server")
Cfg:make_primary()
function Cfg:create_defaults(sid)
	return { mode="standalone", listen_address="0.0.0.0", listen_port="3493", connect_retries="2" }
end
-- NB: "self.dt" non e' usato da nessun'altra app vuci su questo firmware (verificato con
-- grep su tutto /usr/lib/lua) e i suoi metodi is_port/check_array non esistono davvero,
-- causando un crash Lua (999) al salvataggio. Validazioni riscritte in Lua puro, senza
-- dipendenze non verificate dal framework.
local opt_mode = Cfg:option("mode")
function opt_mode:validate(value)
	return value=="standalone" or value=="netserver" or value=="netclient"
end
local opt_listen = Cfg:option("listen_address"); opt_listen.maxlength = 64
local opt_port = Cfg:option("listen_port")
function opt_port:validate(value)
	local n = tonumber(value)
	return n ~= nil and n == math.floor(n) and n >= 1 and n <= 65535
end
-- rev.1.0.72: alcuni UPS (es. Riello via riello_usb - problema noto e documentato anche a
-- monte, https://github.com/networkupstools/nut/issues/2159) si connettono in modo
-- intermittente: il primo avvio del driver a volte fallisce, ma un semplice riavvio del
-- servizio spesso risolve da solo. Numero di tentativi configurabile dall'utente invece di un
-- valore fisso - vedi nut-manager-apply.sh per dove viene usato.
local opt_retries = Cfg:option("connect_retries")
function opt_retries:validate(value)
	local n = tonumber(value)
	return n ~= nil and n == math.floor(n) and n >= 1 and n <= 10
end
return NutServer
