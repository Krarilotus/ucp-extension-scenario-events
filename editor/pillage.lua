-- The pillage panel of the editors: the state choice, the rule's sentence, the share, who receives
-- it, and the structures as the build menu's tabs and pictures. Names the tiles don't show stay in
-- the rule as an "Other" chip until the author removes them. Runs in ui's LuaJIT state.

local C = api.ui.Controls
local SE = remote.interface.modules["scenario-events"]
local FOLDER = "ucp/modules/scenario-events/editor/"
local players = require(FOLDER .. "players")
local pictures = require(FOLDER .. "pictures")

local pillage = {}

-- The build menu's tabs of the pillage structures; Castle in its four groups.
pillage.TABS = {
  { key = "castle", groups = {
    { key = "walls_towers", "walls", "lookout_tower", "perimeter_turret", "defense_turret", "square_tower", "round_tower" },
    { key = "gatehouses", "small_wooden_gatehouse", "small_stone_gatehouse", "large_stone_gatehouse", "drawbridge" },
    { key = "defences", "killing_pits", "pitch_ditch", "caged_war_dogs" },
    { key = "military", "barracks", "mercenary_post", "engineers_guild", "tunnelers_guild", "stables", "oil_smelter" },
  } },
  { key = "industry", groups = { { "stockpile", "woodcutters_hut", "quarry", "iron_mine", "pitch_rig", "marketplace" } } },
  { key = "farms", groups = { { "apple_orchard", "dairy_farm", "wheat_farm", "hunters_post", "hops_farm" } } },
  { key = "town", groups = { { "hovel", "chapel", "church", "cathedral", "apothecary", "well" },
    { "water_pot", "good_things", "bad_things" } } },
  { key = "weapons", groups = { { "fletchers_workshop", "poleturners_workshop", "blacksmiths_workshop",
    "tanners_workshop", "armorers_workshop", "armory" } } },
  { key = "food", groups = { { "granary", "bakery", "mill", "brewery", "inn" } } },
}

local DEFAULT_PERCENT = 50
local ROW, GAP, LINE = 30, 4, 18
local PICTURE_HEIGHT, BOX = 98, 22
local TILE_WIDTH, TILE_HEIGHT = 112, LINE + PICTURE_HEIGHT + 2 * LINE + 2
local LABEL_WIDTH = 120
local RESOURCES = { "wood", "stone", "iron", "pitch", "gold" }

local TAB_OF = {}
for _, tab in ipairs(pillage.TABS) do
  for _, group in ipairs(tab.groups) do
    for _, name in ipairs(group) do TAB_OF[name] = tab end
  end
end

local texts = nil
local costs = {}

local function cost(name)
  if costs[name] == nil then costs[name] = SE:buildingCost(name) or false end
  return costs[name] or nil
end

local function amount(value)
  if value == math.floor(value) then return tostring(value) end
  return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", ""))
end

-- A tile: the building's picture with a box on its corner and its name under it; a click ticks it.
-- The rule's walls are stone wall tiles and show the stone wall's picture.
local Tile = {}
Tile.__index = Tile
local PICTURE_OF = { walls = "stone_wall" }

function Tile:draw(x, y, width, height, hovered)
  pictures.draw(PICTURE_OF[self.name] or self.name, x, y, width, PICTURE_HEIGHT)
  self.box.checked = self.panel.ticked[self.name] == true
  self.box.disabled = self.panel.choice.value ~= "set"
  self.box:draw(x + 2, y + 2, BOX, BOX, hovered)
  self.label:draw(x + 2, y + PICTURE_HEIGHT + 4, width - 4, height - PICTURE_HEIGHT - 4)
  if hovered then self.panel.group:showInfo(self.panel:pays(self.name)) end
end

function Tile:activate()
  self.panel:toggle(self.name)
end

local Panel = {}
Panel.__index = Panel

---The info line text of a hovered tile at the current share.
function Panel:pays(name)
  local key = name .. "@" .. self.percent
  local text = self.paysCache[key]
  if text ~= nil then return text end
  local parts, building = {}, texts["building_" .. name] or name
  local price = cost(name)
  for _, resource in ipairs(RESOURCES) do
    local value = price and price[resource] * self.percent / 100 or 0
    if value > 0 then parts[#parts + 1] = string.format(texts["amount_" .. resource], amount(value)) end
  end
  if price == nil then
    text = building
  elseif #parts == 0 then
    text = string.format(texts.pays_nothing, building, self.percent)
  else
    local list = #parts == 1 and parts[1] or table.concat(parts, ", ", 1, #parts - 1) .. texts.who_and .. parts[#parts]
    text = string.format(texts.pays, building, self.percent, list)
  end
  self.paysCache[key] = text
  return text
end

function Panel:rule()
  if self.choice.value ~= "set" then return nil end
  return { percent = self.percent, structures = self.structures, players = self.picker:value() }
end

function Panel:changed()
  self:refresh()
  if self.onChange then self.onChange(self:rule()) end
end

function Panel:toggle(name)
  if self.choice.value ~= "set" then return end
  if self.ticked[name] then
    for i = #self.structures, 1, -1 do
      if self.structures[i] == name then table.remove(self.structures, i) end
    end
  else
    self.structures[#self.structures + 1] = name
  end
  self:changed()
end

function Panel:tickTab(on)
  if self.choice.value ~= "set" then return end
  for _, group in ipairs(self.tab.groups) do
    for _, name in ipairs(group) do
      if on ~= (self.ticked[name] == true) then
        if on then
          self.structures[#self.structures + 1] = name
        else
          for i = #self.structures, 1, -1 do
            if self.structures[i] == name then table.remove(self.structures, i) end
          end
        end
      end
    end
  end
  self:changed()
end

-- The texts and counts that follow the rule.
function Panel:refresh()
  self.ticked, self.other = {}, nil
  for _, name in ipairs(self.structures) do
    if TAB_OF[name] then self.ticked[name] = true elseif self.other == nil then self.other = name end
  end
  local set = self.choice.value == "set"
  for i, tab in ipairs(pillage.TABS) do
    local ticked, total = 0, 0
    for _, group in ipairs(tab.groups) do
      for _, name in ipairs(group) do
        total = total + 1
        if self.ticked[name] then ticked = ticked + 1 end
      end
    end
    self.tabs.options[i].text = string.format(texts.tab_count, texts["tab_" .. tab.key], ticked, total)
  end
  local tabName = texts["tab_" .. self.tab.key]
  self.tickAll.text, self.clear.text = string.format(texts.tick_all, tabName), string.format(texts.clear, tabName)
  self.tickAll.disabled, self.clear.disabled = not set, not set
  self.otherChip.text = self.other and string.format(texts.other, self.other) or ""
  self.otherChip.disabled = self.other == nil
  self.slider.value, self.share.value = self.percent, self.percent
  self.slider.disabled, self.share.disabled = not set, not set
  for _, toggle in pairs(self.picker.toggles) do toggle.disabled = not set end
  if not set then
    self.sentence.text = texts.sentence_none
  elseif #self.structures == 0 then
    self.sentence.text = texts.sentence_empty
  else
    self.sentence.text = string.format(texts.sentence_set, players.words(self.picker:value(), texts, "you"),
      self.percent)
  end
  local rows = {}
  for _, group in ipairs(self.tab.groups) do
    for first = 1, #group, 6 do rows[#rows + 1] = { group = group, first = first } end
  end
  self.rows, self.pane.rowCount = rows, #rows
end

---Shows `rule` (a pillage rule, nil for none) without reporting a change.
function Panel:set(rule)
  self.choice.value = rule and "set" or "none"
  self.percent = rule and tonumber(rule.percent) and math.floor(rule.percent) or DEFAULT_PERCENT
  self.structures = rule and type(rule.structures) == "table" and rule.structures or {}
  self.picker:set(rule and rule.players)
  self.pane.first = 0
  self:refresh()
end

---Adds the pillage panel to `params.group` in the box `params.x`, `params.y`, `params.width`,
---`params.height` (menu coordinates; 556 high shows two rows of tiles), showing `params.rule` (a
---pillage rule, nil for none). `params.onChange(rule)` gets the rule after each change, nil for no
---pillage.
function pillage.create(params)
  texts = texts or remote.interface.modules.ui:texts("scenario-events", "editor.")
  local group, x, width = params.group, params.x, params.width
  local panel = setmetatable({ group = group, onChange = params.onChange, paysCache = {}, tiles = {},
    percent = DEFAULT_PERCENT, structures = {} }, Panel)
  panel.tab = pillage.TABS[1]
  local y = params.y

  panel.choice = C:createChoice({ value = "none", options = {
    { text = texts.state_none, value = "none", info = texts.state_none_info },
    { text = texts.state_set, value = "set", info = texts.state_set_info },
  }, onChange = function() panel:changed() end })
  for i, option in ipairs(panel.choice.options) do
    group:add(option, { x = x + (i - 1) * 216, y = y, width = 210, height = ROW })
  end
  group:add(C:createLabel({ text = texts.single_player, dim = true }), { x = x + 440, y = y + 6, width = width - 440, height = LINE })
  y = y + ROW + GAP
  panel.sentence = group:add(C:createLabel({ text = "", lines = 2 }), { x = x, y = y, width = width, height = 2 * LINE })
  y = y + 2 * LINE + GAP
  group:add(C:createLabel({ text = texts.share }), { x = x, y = y + 6, width = LABEL_WIDTH + 60, height = LINE })
  local function setPercent(value)
    if value == panel.percent then return end
    panel.percent = value
    panel:changed()
  end
  panel.slider = group:add(C:createSlider({ value = panel.percent, min = 0, max = 100, info = texts.share_info,
    onChange = setPercent }), { x = x + 184, y = y, width = 380, height = ROW })
  panel.share = group:add(C:createNumberField({ value = panel.percent, min = 0, max = 100, digits = 3,
    info = texts.share_info, onChange = setPercent }), { x = x + 572, y = y + 2, width = 70, height = 26 })
  group:add(C:createLabel({ text = "%" }), { x = x + 648, y = y + 6, width = 30, height = LINE })
  y = y + ROW + GAP
  group:add(C:createLabel({ text = texts.receives }), { x = x, y = y + 6, width = LABEL_WIDTH, height = LINE })
  panel.picker = players.create({ group = group, x = x, y = y, width = width, indent = LABEL_WIDTH,
    texts = texts, default = "you", onChange = function() panel:changed() end })
  y = y + players.HEIGHT + GAP
  local tabOptions = {}
  for i, tab in ipairs(pillage.TABS) do tabOptions[i] = { text = "", value = i } end
  panel.tabs = C:createChoice({ value = 1, options = tabOptions, onChange = function(index)
    panel.tab = pillage.TABS[index]
    panel.pane.first = 0
    panel:refresh()
  end })
  group:addRow(panel.tabs.options, { x = x, y = y, width = width, height = ROW })
  y = y + ROW + GAP
  group:add(C:createLabel({ text = texts.keeps, dim = true }), { x = x, y = y + 6, width = 250, height = LINE })
  panel.otherChip = group:add(C:createButton({ text = "", info = texts.other_info, onClick = function()
    if panel.other == nil then return end
    for i = #panel.structures, 1, -1 do
      if panel.structures[i] == panel.other then table.remove(panel.structures, i) break end
    end
    panel:changed()
  end }), { x = x + 254, y = y, width = 160, height = ROW })
  panel.tickAll = group:add(C:createButton({ text = "", onClick = function() panel:tickTab(true) end }),
    { x = x + width - 290, y = y, width = 170, height = ROW })
  panel.clear = group:add(C:createButton({ text = "", onClick = function() panel:tickTab(false) end }),
    { x = x + width - 116, y = y, width = 116, height = ROW })
  y = y + ROW + GAP

  local headings = {}
  panel.pane = group:add(C:createScrollPane({ rowHeight = TILE_HEIGHT, rowCount = 0,
    renderRow = function(pane, index, rowX, rowY, rowWidth)
      local row = panel.rows[index]
      local top = rowY
      if row.group.key ~= nil then
        local heading = headings[row.group.key]
        if heading == nil then
          heading = C:createLabel({ text = texts["group_" .. row.group.key], dim = true })
          headings[row.group.key] = heading
        end
        heading:draw(rowX, rowY, rowWidth, LINE)
        top = rowY + LINE
      end
      for column = 0, 5 do
        local name = row.group[row.first + column]
        if name == nil then break end
        local tile = panel.tiles[name]
        if tile == nil then
          tile = setmetatable({ panel = panel, name = name, box = C:createCheckbox({ text = "" }),
            label = C:createLabel({ text = texts["building_" .. name] or name, lines = 2, align = 1 }) }, Tile)
          panel.tiles[name] = tile
        end
        pane:target(tile, rowX + column * TILE_WIDTH, top, TILE_WIDTH - 4, rowY + TILE_HEIGHT - top - 2)
      end
    end }), { x = x, y = y, width = width, height = params.y + params.height - y })
  panel:set(params.rule)
  return panel
end

return pillage
