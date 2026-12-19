-- The conquest panel of the editors: the state choice, the rule's sentence, who can conquer and the
-- castles per player. Runs in ui's LuaJIT state.

local C = api.ui.Controls
local players = require("ucp/modules/scenario-events/editor/players")

local conquest = {}

local DEFAULT_CASTLES = 1
local ROW, GAP, LINE = 30, 4, 18
local LABEL_WIDTH = 120

local texts = nil

local Panel = {}
Panel.__index = Panel

function Panel:rule()
  if self.choice.value ~= "set" then return nil end
  return { players = self.picker:value(), castles = self.castles.value }
end

-- The texts and states that follow the rule.
function Panel:refresh()
  local set = self.choice.value == "set"
  self.castles.disabled = not set
  for _, toggle in pairs(self.picker.toggles) do toggle.disabled = not set end
  self.sentence.text = set and string.format(texts.conquest_sentence,
    players.words(self.picker:value(), texts, "you"), self.castles.value) or texts.conquest_off
end

function Panel:changed()
  self:refresh()
  if self.onChange then self.onChange(self:rule()) end
end

---Shows `rule` (a conquest rule, nil for none) without reporting a change.
function Panel:set(rule)
  self.choice.value = rule and "set" or "none"
  self.castles.value = rule and tonumber(rule.castles) and math.floor(rule.castles) or DEFAULT_CASTLES
  self.picker:set(rule and rule.players)
  self:refresh()
end

---The height of a conquest panel.
conquest.HEIGHT = ROW + GAP + 2 * LINE + GAP + players.HEIGHT + GAP + ROW

---Adds the conquest panel to `params.group` at `params.x`, `params.y`, `params.width` wide
---(conquest.HEIGHT high), showing `params.rule` (a conquest rule, nil for none).
---`params.onChange(rule)` gets the rule after each change, nil for no conquest.
function conquest.create(params)
  texts = texts or remote.interface.modules.ui:texts("scenario-events", "editor.")
  local group, x, width = params.group, params.x, params.width
  local panel = setmetatable({ onChange = params.onChange }, Panel)
  local y = params.y

  panel.choice = C:createChoice({ value = "none", options = {
    { text = texts.conquest_none, value = "none", info = texts.conquest_off },
    { text = texts.state_set, value = "set", info = texts.conquest_set_info },
  }, onChange = function() panel:changed() end })
  for i, option in ipairs(panel.choice.options) do
    group:add(option, { x = x + (i - 1) * 216, y = y, width = 210, height = ROW })
  end
  group:add(C:createLabel({ text = texts.conquest_skirmish, dim = true }), { x = x + 440, y = y + 6, width = width - 440, height = LINE })
  y = y + ROW + GAP
  panel.sentence = group:add(C:createLabel({ text = "", lines = 2 }), { x = x, y = y, width = width, height = 2 * LINE })
  y = y + 2 * LINE + GAP
  group:add(C:createLabel({ text = texts.conquest_who }), { x = x, y = y + 6, width = LABEL_WIDTH, height = LINE })
  panel.picker = players.create({ group = group, x = x, y = y, width = width, indent = LABEL_WIDTH,
    texts = texts, default = "you", onChange = function() panel:changed() end })
  y = y + players.HEIGHT + GAP
  group:add(C:createLabel({ text = texts.conquest_castles }), { x = x, y = y + 6, width = LABEL_WIDTH + 60, height = LINE })
  panel.castles = group:add(C:createNumberField({ value = DEFAULT_CASTLES, min = 1, max = #players.COLORS - 1, digits = 1,
    info = texts.conquest_castles_info, onChange = function() panel:changed() end }),
    { x = x + LABEL_WIDTH + 64, y = y + 2, width = 70, height = 26 })
  panel:set(params.rule)
  return panel
end

return conquest
