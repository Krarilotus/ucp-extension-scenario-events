-- The build menu's picture of each building and the player colour shields, read once from the game:
-- the availability table names each building's build menu buttons, the build menu's items give each
-- button's picture index, and the picture table gives its gm and frame. A building without a button
-- that draws a picture (the small wooden gatehouse) has none. The build menu's colour buttons, ids -10
-- (red) to -17 (green), draw the shields. Runs in ui's LuaJIT state; the tables are found at start
-- (Scenario Events' buildingPictureTables).

local SE = remote.interface.modules["scenario-events"]
local R = game.Rendering

local BUILD_MENU = 14
local ENTRY_INTS, BUTTONS = 10, 9
local PICTURE_INTS = 7
local FRAME_SHORTS = 8
local LAST_ENTRY = 0x66
local BUTTON, PICTURE_RENDER = 3, 3
local PLACED = -2147483648 -- the item's position comes from the build menu's layout
local INDEX_MASK = 0x3FFFFFFF
local FIRST_COLOR_BUTTON = -10
-- The player colours in the game's order.
local COLORS = { "red", "orange", "yellow", "blue", "black", "purple", "lightblue", "green" }

local pictures = {}

local byName, byColor = nil, nil
local firstFrames, frameSizes = nil, nil

local function read()
  byName, byColor = {}, {}
  local tables = SE:buildingPictureTables()
  if tables == nil then return end
  local picture = ffi.cast("int32_t *", tables.pictures)
  firstFrames = ffi.cast("int32_t *", tables.firstFrames)
  frameSizes = ffi.cast("int16_t *", tables.frameSizes)
  local placed, fixed = {}, {}
  local items = api.ui.Menu:fromID(BUILD_MENU).menuItems
  local i = 0
  while tonumber(items[i].menuItemType) ~= LAST_ENTRY do
    local item = items[i]
    if bit.band(tonumber(item.menuItemType), 0xFFFF) == BUTTON
        and tonumber(item.menuItemRenderFunctionType) == PICTURE_RENDER then
      local found = item.position.position.x == PLACED and placed or fixed
      local id = item.callbackParameter.parameter
      if found[id] == nil then
        local entry = bit.band(tonumber(item.firstItemTypeData.gmDataIndex), INDEX_MASK) * PICTURE_INTS
        found[id] = { gm = picture[entry], frame = picture[entry + 1] }
      end
    end
    i = i + 1
  end
  local availability = ffi.cast("int32_t *", tables.availability)
  for index, name in ipairs(SE:buildingNames()) do
    if name then
      for _, found in ipairs({ placed, fixed }) do
        for button = 1, BUTTONS do
          local id = availability[(index - 1) * ENTRY_INTS + button]
          if byName[name] == nil and id > 0 and found[id] ~= nil then byName[name] = found[id] end
        end
      end
    end
  end
  local missing = {}
  for index, color in ipairs(COLORS) do
    local id = FIRST_COLOR_BUTTON - index + 1
    byColor[color] = fixed[id] or placed[id]
    if byColor[color] == nil then missing[#missing + 1] = color end
  end
  if #missing > 0 then
    log(WARNING, "Colour shields in the editors: not found for " .. table.concat(missing, ", ")
      .. "; the colours show as names")
  end
end

local function load()
  if byName == nil then
    -- an error without a message gets the call that raised it
    local ok, err = xpcall(read, function(e) return e or debug.traceback("no error message", 2) end)
    if not ok then
      byName, byColor = {}, {}
      log(ERROR, "Building pictures in the editors are off: " .. tostring(err))
    end
  end
end

---The picture of building `name` ({ gm, frame }), or nil.
function pictures.of(name)
  load()
  return byName[name]
end

---The shield of player colour `color` ({ gm, frame }), or nil.
function pictures.shield(color)
  load()
  return byColor[color]
end

-- Draws `picture` centred across the box; at the box's bottom, or centred upright with `middle`.
local function render(picture, x, y, width, height, middle)
  local size = (firstFrames[picture.gm] + picture.frame - 1) * FRAME_SHORTS
  local w, h = frameSizes[size], frameSizes[size + 1]
  if w <= 0 or w > width or h <= 0 or h > height then w, h = width, height end
  local top = middle and y + math.floor((height - h) / 2) or y + height - h
  R.renderGM(R.textureRenderCore, picture.gm, picture.frame, x + math.floor((width - w) / 2), top)
end

---Draws the picture of `name` centred in the box, its bottom on the box's bottom.
function pictures.draw(name, x, y, width, height)
  local picture = pictures.of(name)
  if picture ~= nil then render(picture, x, y, width, height, false) end
end

---Draws the shield of `color` centred in the box.
function pictures.drawShield(color, x, y, width, height)
  local picture = pictures.shield(color)
  if picture ~= nil then render(picture, x, y, width, height, true) end
end

return pictures
