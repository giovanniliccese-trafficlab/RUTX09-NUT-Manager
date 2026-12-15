local ConfigService = require("api/ConfigService")
local NutMonitor = ConfigService:new({ delete = false, create = false })
local Cfg = NutMonitor:section("nut_manager", "monitor")
Cfg:make_primary()
function Cfg:create_defaults(sid)
	return { shutdowncmd="/sbin/poweroff", minsupplies="1" }
end
local opt_shutdowncmd = Cfg:option("shutdowncmd"); opt_shutdowncmd.maxlength = 256
-- self.dt:is_uinteger non esiste su questo firmware (vedi nota in config_nut_server.lua)
local opt_minsupplies = Cfg:option("minsupplies")
function opt_minsupplies:validate(value)
	local n = tonumber(value)
	return n ~= nil and n == math.floor(n) and n >= 0
end
return NutMonitor
