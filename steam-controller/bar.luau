--!nonstrict
-- Steam Controller bar widget: icon and battery level. Click opens the panel.

local power = require("./lib/power.luau")

local status = noctalia.state.get("sc.status")

local function render()
  local controllers = status and status.controllers or {}
  local shown = power.lowest(controllers)
  barWidget.setVisible(shown ~= nil or noctalia.getConfig("hide_when_disconnected") ~= true)

  local glyph, color, text = "device-gamepad-2", "on_surface_variant", nil
  if shown then
    local threshold = tonumber(noctalia.getConfig("low_threshold")) or 20
    color = "on_surface"
    if shown.status == "charging" then
      glyph, color = "battery-charging", "primary"
    elseif power.isLow(shown, threshold) then
      color = "error"
    end
    text = if shown.percent then `{shown.percent}%` else "…"
  end

  local children = { ui.glyph({ name = glyph, color = color }) }
  if text and noctalia.getConfig("show_percent") ~= false and not barWidget.isVertical() then
    table.insert(children, ui.label({ text = text, color = color, maxLines = 1 }))
  end
  barWidget.render(ui.row({ gap = 4, align = "center" }, children))

  if shown == nil then
    barWidget.setTooltip(noctalia.tr("status.disconnected"))
    return
  end
  local rows = {}
  for i, c in controllers do
    local state = noctalia.tr("status." .. c.status)
    table.insert(rows, {
      if #controllers > 1 then noctalia.tr("controller_n", { n = i }) else noctalia.tr("title"),
      if c.percent then `{c.percent}% · {state}` else state,
    })
  end
  barWidget.setTooltip(rows)
end

noctalia.state.watch("sc.status", function(value)
  status = value
  render()
end)

function update()
  render()
end

function onClick()
  noctalia.togglePanel("morettimarco/steam-controller:panel")
end

render()
