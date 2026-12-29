--!nonstrict
-- Steam Controller panel: a card per controller, then the lizard mode switch.

local power = require("./lib/power.luau")

local status = noctalia.state.get("sc.status")
local busy = noctalia.state.get("sc.busy")
local pendingLizard = nil -- the requested value while the password prompt is up
local confirmOff = nil -- id of the controller whose Power off was clicked once

local render

local function tr(key, subst)
  return noctalia.tr(key, subst)
end

local function send(cmd)
  noctalia.state.set("sc.cmd", cmd)
end

local function note(text)
  return ui.label({ text = text, color = "on_surface_variant", fontSize = 12, maxWidth = 340, maxLines = 4 })
end

local function details(c)
  local parts = {}
  if c.volts then
    table.insert(parts, string.format("%.2f V", c.volts))
  end
  -- The controller reports 0 mA whenever it isn't charging.
  if c.milliamps and c.milliamps ~= 0 then
    table.insert(parts, string.format("%d mA", c.milliamps))
  end
  if c.celsius then
    table.insert(parts, string.format("%.1f °C", c.celsius))
  end
  return table.concat(parts, "  ·  ")
end

local UNAVAILABLE_OPACITY = 0.4

local function actions(c)
  local enabled = status.helper and busy == nil
  local canPowerOff = status.helper and not c.wired
  local confirming = confirmOff == c.id and canPowerOff
  return ui.row({ gap = 8 }, {
    ui.button({
      key = "identify-" .. c.id,
      text = tr("panel.identify"),
      glyph = "device-gamepad-2",
      -- Unavailable buttons become a faded outline. A running command (busy)
      -- keeps the normal look, so the buttons don't flicker.
      variant = if status.helper then "secondary" else "outline",
      opacity = if status.helper then 1 else UNAVAILABLE_OPACITY,
      flexGrow = 1,
      enabled = enabled,
      tooltip = if status.viaHidraw then nil else tr("panel.identify_hint"),
      onClick = function()
        confirmOff = nil
        send({ op = "identify", id = c.id })
      end,
    }),
    ui.button({
      key = "poweroff-" .. c.id,
      text = if confirming then tr("panel.poweroff_confirm") else tr("panel.poweroff"),
      glyph = "power",
      variant = if not canPowerOff then "outline" elseif confirming then "destructive" else "secondary",
      opacity = if canPowerOff then 1 else UNAVAILABLE_OPACITY,
      flexGrow = 1,
      enabled = enabled and canPowerOff,
      onClick = function()
        if confirming then
          confirmOff = nil
          send({ op = "poweroff", id = c.id })
        else
          confirmOff = c.id
        end
        render()
      end,
    }),
  })
end

local function card(c, index, count)
  local threshold = tonumber(noctalia.getConfig("low_threshold")) or 20
  local color = if power.isLow(c, threshold) then "error" else "primary"
  local children = {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({
        text = if count > 1 then tr("controller_n", { n = index }) else tr("panel.battery"),
        fontWeight = "semibold",
      }),
      ui.label({ text = tr("status." .. c.status), color = "on_surface_variant" }),
    }),
  }
  if c.percent then
    table.insert(children, ui.row({ gap = 10, align = "center" }, {
      ui.progress({ progress = c.percent / 100, fill = color, height = 8, radius = 4, flexGrow = 1 }),
      ui.label({ text = `{c.percent}%`, color = color, fontWeight = "bold" }),
    }))
  end
  local detail = details(c)
  if detail ~= "" then
    table.insert(children, note(detail))
  end
  -- The helper only speaks the 2026 controller's protocol.
  if not string.match(c.id, "^steam%-controller%-") then
    table.insert(children, actions(c))
    if c.wired then
      table.insert(children, note(tr("panel.poweroff_wired")))
    end
  end
  return ui.column({ key = c.id, gap = 10, padding = 12, radius = 12, fill = "surface_container" }, children)
end

local function lizardSection()
  local missing = status.lizard == "missing"
  local checked = status.lizard == "on"
  if pendingLizard ~= nil then
    checked = pendingLizard
  end
  local hint = "panel.lizard_hint"
  if missing then
    hint = "panel.lizard_missing"
  elseif status.viaHidraw then
    hint = "panel.lizard_deferred"
  end
  return ui.column({ gap = 6, padding = 12, radius = 12, fill = "surface_container" }, {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({ text = tr("panel.lizard"), fontWeight = "semibold" }),
      ui.toggle({
        key = "lizard",
        checked = checked,
        enabled = not missing and busy == nil,
        onChange = function(value)
          pendingLizard = value == "true"
          send({ op = "lizard", on = pendingLizard })
          render()
        end,
      }),
    }),
    note(tr(hint)),
  })
end

function render()
  local children = {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({ text = tr("title"), fontSize = 18, fontWeight = "bold" }),
      ui.button({
        glyph = "settings",
        variant = "ghost",
        controlSize = "sm",
        tooltip = tr("panel.settings"),
        onClick = function()
          noctalia.openSettings()
        end,
      }),
    }),
  }
  if status == nil then
    table.insert(children, note(tr("status.reading")))
  else
    if #status.controllers == 0 then
      table.insert(children, ui.column({ padding = 12, radius = 12, fill = "surface_container" }, {
        note(tr("panel.disconnected")),
      }))
    end
    for i, c in status.controllers do
      table.insert(children, card(c, i, #status.controllers))
    end
    if not status.helper then
      table.insert(children, note(tr("panel.no_python")))
    end
    table.insert(children, lizardSection())
  end
  panel.render(ui.column({ gap = 12, padding = 16 }, children))
end

noctalia.state.watch("sc.status", function(value)
  status = value
  render()
end)

noctalia.state.watch("sc.busy", function(value)
  busy = value
  if busy == nil then
    pendingLizard = nil
  end
  render()
end)

function onOpen()
  confirmOff = nil
  render()
end

render()
