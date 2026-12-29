--!nonstrict
-- Steam Controller service. Owns all polling, commands and notifications.
--
-- Publishes sc.status = { controllers, viaHidraw, lizard = "on"|"off"|"missing",
-- helper = bool } and sc.busy = nil | "lizard" | "identify" | "poweroff".
-- Accepts sc.cmd = { op = "lizard", on } | { op = "identify"|"poweroff", id }.
--
-- Opening a controller's hidraw node makes the kernel remove its gamepad and
-- battery until the node is closed. The background watch helper therefore
-- opens a node only when another process, normally Steam, already has it open.

local power = require("./lib/power.luau")
local alerts = require("./lib/alerts.luau")

local SUPPLY_DIR = "/sys/class/power_supply"
local HIDRAW_DIR = "/sys/class/hidraw"
local HID_DIR = "/sys/bus/hid/devices"
local LIZARD_PARAM = "/sys/module/hid_steam/parameters/lizard_mode"
-- Fixed command lines: nothing is ever interpolated into a root command.
local LIZARD_CMD = {
  on = { "pkexec", "/bin/sh", "-c", "echo Y > " .. LIZARD_PARAM },
  off = { "pkexec", "/bin/sh", "-c", "echo N > " .. LIZARD_PARAM },
}
local TICK_MS = 5000
local UNHELD_RETRY_MS = 10000

noctalia.setUpdateInterval(TICK_MS)

local lowAlerts = alerts.new()
local heldControllers = {} -- from the watch helper, used while sysfs has no battery
local watching = false
local nextWatchAt = 0
local busy = nil
local lastPublished = nil

local function title()
  return noctalia.tr("title")
end

local function setBusy(value)
  busy = value
  noctalia.state.set("sc.busy", value)
end

local function readLizard()
  local text = noctalia.readFile(LIZARD_PARAM)
  if text == nil then
    return "missing"
  end
  return if string.match(text, "^[Y1]") then "on" else "off"
end

-- A 2026 controller on a USB cable, which ignores the power-off command.
local function isWired(dir)
  local text = noctalia.readFile(dir .. "/device/uevent")
  return text ~= nil and power.isWired(text)
end

local function readSysfs()
  local list = {}
  for _, name in noctalia.listDir(SUPPLY_DIR) or {} do
    if power.serialOf(name) then
      -- nil when the controller disconnects between the two calls
      local text = noctalia.readFile(SUPPLY_DIR .. "/" .. name .. "/uevent")
      local controller = text and power.fromUevent(name, text)
      if controller then
        controller.wired = isWired(SUPPLY_DIR .. "/" .. name)
        table.insert(list, controller)
      end
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- 2026 controller, wired, Bluetooth, Puck or Steam Machine receiver.
local function has2026Device()
  for _, name in noctalia.listDir(HID_DIR) or {} do
    if string.match(name, "^%x+:28DE:130[2-5]%.") then
      return true
    end
  end
  return false
end

local function notifyLow(list)
  local threshold = tonumber(noctalia.getConfig("low_threshold")) or 20
  for _, c in list do
    if lowAlerts.check(c.id, c.percent, c.status, threshold) and noctalia.getConfig("notify_low") ~= false then
      noctalia.notify(title(), noctalia.tr("notify.low", { percent = c.percent }))
    end
  end
end

local function refresh()
  local list = readSysfs()
  local viaHidraw = false
  if #list > 0 then
    heldControllers = {}
  elseif #heldControllers > 0 then
    list = heldControllers
    viaHidraw = true
  end
  local status = {
    controllers = list,
    viaHidraw = viaHidraw,
    lizard = readLizard(),
    helper = noctalia.commandExists("python3"),
  }
  local encoded = noctalia.json.encode(status)
  if encoded ~= lastPublished then
    lastPublished = encoded
    noctalia.state.set("sc.status", status)
  end
  notifyLow(list)
  return status
end

local function helperCommand(...)
  return { "python3", "-I", noctalia.pluginDir() .. "/bin/steam-controller-hid", ... }
end

local function stopped()
  watching = false
  heldControllers = {}
  nextWatchAt = noctalia.nowMs() + UNHELD_RETRY_MS
end

-- Follows the controller while another process has it open. The helper exits by
-- itself when that ends; Noctalia kills it when this service is torn down.
local function startWatch()
  watching = true
  local script = noctalia.pluginDir() .. "/bin/steam-controller-hid"
  local quoted = "'" .. string.gsub(script, "'", "'\\''") .. "'"
  -- runStream has no exit callback, so the shell reports the end, crash included.
  local command = "python3 -I " .. quoted .. " watch; echo ended"
  local started = noctalia.runStream(command, function(line)
    if line == "ended" then
      stopped()
      refresh()
      return
    end
    local reply = noctalia.json.decode(line)
    if type(reply) ~= "table" then
      return
    end
    heldControllers = {}
    for _, entry in reply.controllers or {} do
      local controller = power.fromHelper(entry)
      if controller then
        controller.wired = isWired(HIDRAW_DIR .. "/" .. controller.id)
        table.insert(heldControllers, controller)
      end
    end
    refresh()
  end)
  if not started then
    stopped()
  end
end

function update()
  local status = refresh()
  if #status.controllers > 0 and not status.viaHidraw then
    nextWatchAt = 0 -- look again as soon as the kernel battery goes away
  elseif status.helper and not watching and busy == nil and noctalia.nowMs() >= nextWatchAt and has2026Device() then
    startWatch()
  end
end

local function setLizard(on)
  if not noctalia.commandExists("pkexec") then
    noctalia.notifyError(title(), noctalia.tr("error.no_pkexec"))
    return
  end
  local wanted = if on then "on" else "off"
  setBusy("lizard")
  local function finish(result)
    setBusy(nil)
    local actual = refresh().lizard
    if actual == wanted then
      return
    end
    -- 126 means the password prompt was dismissed: nothing to report.
    if result and result.exitCode == 126 then
      return
    end
    local key = if result and result.timedOut then "error.lizard_timeout" else "error.lizard_failed"
    noctalia.notifyError(title(), noctalia.tr(key))
  end
  if not noctalia.runAsync(LIZARD_CMD[wanted], finish, 60000) then
    finish(nil)
  end
end

local function runAction(op, id)
  -- The helper validates ids too; this keeps malformed ones from starting it.
  if type(id) ~= "string" or not string.match(id, "^[%w%-]+$") then
    return
  end
  setBusy(op)
  local function finish(result)
    setBusy(nil)
    if result == nil or result.exitCode ~= 0 then
      noctalia.log(op .. " failed: " .. noctalia.string.trim(result and result.stderr or "could not start"))
      noctalia.notifyError(title(), noctalia.tr(if op == "poweroff" then "error.poweroff_failed" else "error.action_failed"))
    end
    refresh()
  end
  if not noctalia.runAsync(helperCommand(op, id), finish, 10000) then
    finish(nil)
  end
end

noctalia.state.watch("sc.cmd", function(cmd)
  if type(cmd) ~= "table" then
    return
  end
  noctalia.state.set("sc.cmd", nil)
  if busy ~= nil then
    return
  end
  if cmd.op == "lizard" then
    setLizard(cmd.on == true)
  elseif cmd.op == "identify" or cmd.op == "poweroff" then
    runAction(cmd.op, cmd.id)
  end
end)

setBusy(nil)
update()
