-- Run from the repo root: luau tests/test_lib.luau
local power = require("../steam-controller/lib/power")
local alerts = require("../steam-controller/lib/alerts")

local function eq(got, want, what)
  assert(got == want, `{what}: got {got}, want {want}`)
end

eq(power.isWired("DRIVER=hid-steam\nHID_ID=0003:000028DE:00001302\n"), true, "cable")
eq(power.isWired("DRIVER=hid-steam\nHID_ID=0003:000028DE:00001304\n"), false, "puck")

-- Captured from a 2026 controller on the Puck (serial replaced).
local IBEX = [[DEVTYPE=power_supply
POWER_SUPPLY_NAME=steam-FXA000000000X
POWER_SUPPLY_TYPE=Battery
POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_PRESENT=1
POWER_SUPPLY_VOLTAGE_NOW=3924000
POWER_SUPPLY_CURRENT_NOW=0
POWER_SUPPLY_CAPACITY=68
POWER_SUPPLY_TEMP=243
POWER_SUPPLY_SCOPE=Device
]]
local c = power.fromUevent("steam-FXA000000000X", IBEX)
eq(c.percent, 68, "percent")
eq(c.status, "discharging", "status")
eq(c.volts, 3.924, "volts")
eq(c.milliamps, 0, "milliamps")
eq(c.celsius, 24.3, "celsius")
eq(c.serial, "FXA000000000X", "serial")

local placeholder = IBEX:gsub("Discharging", "Unknown"):gsub("CAPACITY=68", "CAPACITY=100")
local r = power.fromUevent("steam-FXA000000000X", placeholder)
eq(r.status, "reading", "placeholder status")
eq(r.percent, nil, "placeholder percent")

local wrapped = IBEX:gsub("CURRENT_NOW=0", "CURRENT_NOW=65436000")
eq(power.fromUevent("steam-FXA000000000X", wrapped).milliamps, -100, "negative current")

local old = power.fromUevent("steam-controller-ABC123-battery", "POWER_SUPPLY_CAPACITY=80\nPOWER_SUPPLY_VOLTAGE_NOW=2900000\n")
eq(old.serial, "ABC123", "2015 serial")
eq(old.status, "discharging", "2015 status")

eq(power.serialOf("BAT0"), nil, "other battery")
eq(power.serialOf("hidpp_battery_0"), nil, "mouse battery")
eq(power.fromUevent("steam-X", "garbage"), nil, "malformed")
eq(power.fromHelper("x"), nil, "malformed helper entry")
eq(power.fromHelper({ node = "hidraw0" }).status, "reading", "helper without battery")

eq(power.lowest({}), nil, "lowest of none")
eq(power.lowest({ r, c }).percent, 68, "lowest prefers known")

local a = alerts.new()
eq(a.check("x", 21, "discharging", 20), false, "above")
eq(a.check("x", 20, "discharging", 20), true, "crosses")
eq(a.check("x", 19, "discharging", 20), false, "once")
eq(a.check("x", 22, "discharging", 20), false, "jitter")
eq(a.check("x", 20, "discharging", 20), false, "still sent after jitter")
eq(a.check("x", nil, "reading", 20), false, "reading")
eq(a.check("y", 10, "discharging", 20), true, "per controller")
eq(a.check("x", 19, "charging", 20), false, "charging")
eq(a.check("x", 19, "discharging", 20), true, "re-armed")
print("ok")
