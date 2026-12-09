-- The build menu's picture of each building, read once from the game: the availability table names
-- each building's build menu buttons, the build menu's items give each button's picture index, and
-- the picture table gives its gm and frame. A building without a button that draws a picture (the
-- small wooden gatehouse) has none. Runs in ui's LuaJIT state; the tables are found at start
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

local pictures = {}

local byName = nil

local function read()
  byName = {}
  local tables = SE.buildingPictureTables(nil)
  if tables == nil then return end
  local picture = ffi.cast("int32_t *", tables.pictures)
  local firstFrames = ffi.cast("int32_t *", tables.firstFrames)
  local frameSizes = ffi.cast("int16_t *", tables.frameSizes)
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
        local gm, frame = picture[entry], picture[entry + 1]
        local size = (firstFrames[gm] + frame - 1) * FRAME_SHORTS
        found[id] = { gm = gm, frame = frame, width = frameSizes[size], height = frameSizes[size + 1] }
      end
    end
    i = i + 1
  end
  local availability = ffi.cast("int32_t *", tables.availability)
  for index, name in ipairs(SE.buildingNames(nil)) do
    if name then
      for _, found in ipairs({ placed, fixed }) do
        for button = 1, BUTTONS do
          local id = availability[(index - 1) * ENTRY_INTS + button]
          if byName[name] == nil and id > 0 and found[id] ~= nil then byName[name] = found[id] end
        end
      end
    end
  end
end

---The picture of building `name` ({ gm, frame, width, height }), or nil.
function pictures.of(name)
  if byName == nil then
    local ok, err = pcall(read)
    if not ok then
      byName = {}
      log(ERROR, "Building pictures in the editors are off: " .. tostring(err))
    end
  end
  return byName[name]
end

---Draws the picture of `name` centred in the box, its bottom on the box's bottom.
function pictures.draw(name, x, y, width, height)
  local picture = pictures.of(name)
  if picture == nil then return end
  local w, h = picture.width, picture.height
  if w <= 0 or w > width or h <= 0 or h > height then w, h = width, height end
  R.renderGM(R.textureRenderCore, picture.gm, picture.frame, x + math.floor((width - w) / 2), y + height - h)
end

return pictures
