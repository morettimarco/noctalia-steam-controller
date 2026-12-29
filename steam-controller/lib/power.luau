--!strict
-- Turns battery data into the controller records the UI shows.
-- No host dependencies, so the luau CLI can test it.

export type Controller = {
  id: string, -- power_supply name, or hidrawN when read through the helper
  serial: string?,
  percent: number?, -- nil until the controller has sent its first report
  status: string, -- "charging" | "discharging" | "full" | "reading"
  volts: number?,
  milliamps: number?,
  celsius: number?,
  wired: boolean?, -- on a USB cable
}

local M = {}

local STATUS: { [string]: string } = {
  Charging = "charging",
  Discharging = "discharging",
  Full = "full",
}

-- The serial in a power_supply name, or nil when it isn't a Steam Controller.
-- 2026: steam-<serial>. 2015: steam-controller-<serial>-battery.
function M.serialOf(name: string): string?
  return string.match(name, "^steam%-controller%-(%w+)%-battery$") or string.match(name, "^steam%-(%w+)$")
end

-- The driver stores the current as unsigned 16-bit mA, so negative values wrap.
local function signed16(ma: number): number
  return if ma > 32767 then ma - 65536 else ma
end

function M.fromUevent(name: string, text: string): Controller?
  local serial = M.serialOf(name)
  if serial == nil then
    return nil
  end
  local props: { [string]: string } = {}
  for key, value in string.gmatch(text, "POWER_SUPPLY_([%u_]+)=([^\n]*)") do
    props[key] = value
  end
  local percent = tonumber(props.CAPACITY)
  if percent == nil then
    return nil
  end

  local status = STATUS[props.STATUS or ""]
  if props.STATUS == nil then
    -- The 2015 controller runs on AA cells and has no status property.
    status = "discharging"
  end
  local microvolts, microamps, decidegrees = tonumber(props.VOLTAGE_NOW), tonumber(props.CURRENT_NOW), tonumber(props.TEMP)
  if status == nil then
    -- Until the first report the driver returns made-up values (100%, 3 V).
    return { id = name, serial = serial, status = "reading" }
  end
  return {
    id = name,
    serial = serial,
    percent = math.clamp(percent, 0, 100),
    status = status,
    volts = microvolts and microvolts / 1e6,
    milliamps = microamps and signed16(microamps / 1000),
    celsius = decidegrees and decidegrees / 10,
  }
end

-- Whether a HID device's uevent text is a 2026 controller on a USB cable.
function M.isWired(uevent: string): boolean
  return string.find(uevent, "HID_ID=0003:000028DE:00001302", 1, true) ~= nil
end

-- One entry of the helper's "battery" output.
function M.fromHelper(entry: any): Controller?
  if type(entry) ~= "table" or type(entry.node) ~= "string" then
    return nil
  end
  local status = if type(entry.status) == "string" then entry.status else "reading"
  return {
    id = entry.node,
    percent = tonumber(entry.percent),
    status = status,
    volts = tonumber(entry.volts),
    milliamps = tonumber(entry.milliamps),
    celsius = tonumber(entry.celsius),
  }
end

-- The controller to show in the bar: the lowest known battery.
function M.lowest(list: { Controller }): Controller?
  local best: Controller? = nil
  for _, c in list do
    if best == nil or (c.percent or 101) < (best.percent or 101) then
      best = c
    end
  end
  return best
end

function M.isLow(c: Controller, threshold: number): boolean
  return c.percent ~= nil and c.status == "discharging" and c.percent <= threshold
end

return M
