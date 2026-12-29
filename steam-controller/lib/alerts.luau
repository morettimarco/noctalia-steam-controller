--!strict
-- Decides when to send a low-battery notification: once per discharge, armed
-- again by charging or by rising clearly above the threshold.

local REARM_MARGIN = 5

local M = {}

export type Alerts = { check: (id: string, percent: number?, status: string, threshold: number) -> boolean }

function M.new(): Alerts
  local sent: { [string]: boolean } = {}
  return {
    check = function(id, percent, status, threshold)
      if percent == nil then
        return false
      end
      if status ~= "discharging" or percent >= threshold + REARM_MARGIN then
        sent[id] = nil
        return false
      end
      if percent <= threshold and not sent[id] then
        sent[id] = true
        return true
      end
      return false
    end,
  }
end

return M
