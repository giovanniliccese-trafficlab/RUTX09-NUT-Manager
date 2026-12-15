local ConfigService = require("api/ConfigService")
local NutDriver = ConfigService:new({ delete = false, create = false })
local Cfg = NutDriver:section("nut_manager", "driver")
Cfg:make_primary()
function Cfg:create_defaults(sid)
	-- NB: "driver" non puo' avere valore stringa vuota. Su questo firmware UCI scarta
	-- silenziosamente le opzioni con valore "", quindi la chiave "driver" sparirebbe del
	-- tutto sia da "uci show" sia dalla risposta GET usata dal form Vue per popolare i dati,
	-- rompendo il binding del <select> e di conseguenza il Save & Apply (nessuna richiesta
	-- di rete, nessun errore visibile). usbhid-ups e' il driver piu' comune, usato come
	-- default sicuro.
	return { name="ups", driver="usbhid-ups", port="auto", desc="UPS_Device", pollinterval="15" }
end
-- "cfg_require" (non "require") e' la proprieta' corretta per i campi obbligatori di
-- una ConfigService: confermato nel bytecode reale di ConfigService.lua (stringa
-- "cfg_require" presente vicino a "validate_require"). "require = true" (booleano) manda
-- in crash "pairs()" internamente quando il framework si aspetta una tabella di dipendenze
-- condizionali, non un booleano: bad argument #1 to 'pairs' (table expected, got boolean)
local opt_name = Cfg:option("name"); opt_name.cfg_require = true; opt_name.maxlength = 32
local opt_driver = Cfg:option("driver"); opt_driver.maxlength = 64
local opt_port = Cfg:option("port"); opt_port.maxlength = 64
local opt_desc = Cfg:option("desc"); opt_desc.maxlength = 128
-- self.dt:is_uinteger non esiste su questo firmware (nessun'altra app vuci usa mai
-- "self.dt:" - verificato con grep su tutto /usr/lib/lua). Validazione in Lua puro.
local opt_poll = Cfg:option("pollinterval")
function opt_poll:validate(value)
	local n = tonumber(value)
	return n ~= nil and n == math.floor(n) and n >= 0
end
return NutDriver
