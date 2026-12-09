-- The player picker of the editors: role toggles and the game's colour shields that mix freely, and a
-- chip for the parts of a selector the picker can't show (a team, "them", an unknown name or a
-- duplicate), which are kept as written until the author drops them. Runs in ui's LuaJIT state.

local C = api.ui.Controls
local pictures = require("ucp/modules/scenario-events/editor/pictures")

local players = {}

players.ROLES = { "you", "allies", "enemies", "everyone" }
players.COLORS = { "red", "orange", "yellow", "blue", "black", "purple", "lightblue", "green" }

local SHOWN = {}
for _, name in ipairs(players.ROLES) do SHOWN[name] = true end
for _, name in ipairs(players.COLORS) do SHOWN[name] = true end

local ROW, GAP, ROLES_WIDTH = 30, 4, 460
local SHIELD_WIDTH, SHIELD_ROW, SHIELD_GAP = 40, 36, 2

local Picker = {}
Picker.__index = Picker

local function describe(part, texts)
  if type(part) == "table" and part.team ~= nil then
    return string.format(texts.team, tostring(part.team))
  end
  return tostring(part)
end

---Shows `value` (a selector, or nil for the default).
function Picker:set(value)
  if value == nil then value = self.default end
  local list = value
  if type(value) ~= "table" or value.team ~= nil then list = { value } end
  for _, toggle in pairs(self.toggles) do toggle.checked = false end
  self.kept = {}
  local names = {}
  for _, part in ipairs(list) do
    local toggle = type(part) == "string" and self.toggles[part]
    if toggle and not toggle.checked then
      toggle.checked = true
    else
      self.kept[#self.kept + 1] = part
      names[#names + 1] = describe(part, self.texts)
    end
  end
  local mixed = self.mixed
  mixed.disabled = #self.kept == 0
  mixed.text = mixed.disabled and self.texts.teams or string.format(self.texts.mixed, table.concat(names, ", "))
  mixed.info = mixed.disabled and self.texts.teams_info or self.texts.mixed_info
end

---The selector shown: nil for the default alone, one part as itself, several as a list in the order
---roles, colours, kept parts.
function Picker:value()
  local list = {}
  for _, group in ipairs({ players.ROLES, players.COLORS }) do
    for _, name in ipairs(group) do
      if self.toggles[name].checked then list[#list + 1] = name end
    end
  end
  for _, part in ipairs(self.kept) do list[#list + 1] = part end
  if #list == 1 and list[1] == self.default then return nil end
  if #list == 1 then return list[1] end
  return list
end

local function changed(picker)
  local value = picker:value()
  picker:set(value)
  if picker.onChange then picker.onChange(value) end
end

---Adds a picker to `params.group` at `params.x`, `params.y` (`params.width` wide, in two rows from
---`params.indent`: the roles, then the colour shields; the colour names across the whole width when a
---shield isn't found) showing `params.value`; `params.default` is the value an absent selector means;
---`params.texts` the editor texts. `params.onChange(value)` gets the new selector.
function players.create(params)
  local picker = setmetatable({ texts = params.texts, default = params.default, onChange = params.onChange,
    toggles = {}, kept = {} }, Picker)
  local texts = params.texts
  local indent = params.indent or 0
  local roles = {}
  for i, name in ipairs(players.ROLES) do
    roles[i] = C:createCheckbox({ text = texts["role_" .. name], onChange = function() changed(picker) end })
    picker.toggles[name] = roles[i]
  end
  params.group:addRow(roles, { x = params.x + indent, y = params.y, width = ROLES_WIDTH, height = ROW }, { gap = GAP })
  local left = params.x + indent + ROLES_WIDTH + GAP
  picker.mixed = params.group:add(C:createButton({ text = "", onClick = function()
    picker.kept = {}
    changed(picker)
  end }), { x = left, y = params.y, width = params.x + params.width - left, height = ROW })
  local shields = true
  for _, name in ipairs(players.COLORS) do
    if pictures.shield(name) == nil then shields = false end
  end
  local colorX, colorWidth = params.x + indent, SHIELD_WIDTH
  if not shields then
    colorX, colorWidth = params.x, math.floor((params.width - (#players.COLORS - 1) * GAP) / #players.COLORS)
  end
  for i, name in ipairs(players.COLORS) do
    picker.toggles[name] = params.group:add(C:createCheckbox({ text = texts["color_" .. name],
      info = shields and texts["color_" .. name] or nil,
      picture = shields and function(x, y, width, height) pictures.drawShield(name, x, y, width, height) end or nil,
      onChange = function() changed(picker) end }),
      { x = colorX + (i - 1) * (colorWidth + GAP), y = params.y + ROW + SHIELD_GAP, width = colorWidth,
        height = shields and SHIELD_ROW or ROW })
  end
  picker:set(params.value)
  return picker
end

---The height of a picker.
players.HEIGHT = ROW + SHIELD_GAP + SHIELD_ROW

---`value` (a selector) in words: "you", "your allies and blue".
function players.words(value, texts, default)
  if value == nil then value = default end
  local list = value
  if type(value) ~= "table" or value.team ~= nil then list = { value } end
  local words = {}
  for _, part in ipairs(list) do
    local word = type(part) == "string" and SHOWN[part] and texts["who_" .. part]
    words[#words + 1] = word or describe(part, texts)
  end
  if #words == 0 then return texts.who_nobody end
  if #words == 1 then return words[1] end
  return table.concat(words, ", ", 1, #words - 1) .. texts.who_and .. words[#words]
end

return players
