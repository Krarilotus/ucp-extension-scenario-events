-- Conditions: a condition is an object with one key, its type. They read game state once a game day;
-- fair_arrives holds on the day a Traveling Fair's performers come for the player (ctx.arrived).
-- A condition that can't be read (an unknown type or value) never holds, and neither does a `not`
-- over it, so an unknown part only ever makes a rule harder to meet.

local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local conditions = {}

local RESOURCES = 0x4D0 -- an int per good, from index 1
local GOODS = {
  logs = 1, wood = 2, hops = 3, stone = 4, iron = 6, pitch = 7, wheat = 9, bread = 10, cheese = 11,
  meat = 12, apple = 13, ale = 14, gold = 15, flour = 16, bow = 17, crossbow = 18, spear = 19,
  pike = 20, mace = 21, sword = 22, leatherarmor = 23, ironarmor = 24,
}
local GROUPS = { food = { 10, 11, 12, 13 }, weapons = { 17, 18, 19, 20, 21, 22, 23, 24 } }

-- PlayerData fields read as one number
local FIELDS = {
  population = 0x2180, popularity = 0x60, fear_factor = 0x2134, religion = 0x2240, ale = 0x22A4,
  taxes = 0x2188, rations = 0x218C, troops_killed = 0x2234, troops_lost = 0x2230,
}
local INCOME = { taxes = 0x2154, market = 0x54 }
local TROOPS = {
  any = 0x53C, archers = 0x20B8, crossbowmen = 0x20BC, spearmen = 0x20C0, pikemen = 0x20C4,
  macemen = 0x20C8, swordsmen = 0x20CC, knights = 0x20D0, laddermen = 0x20D4, engineers = 0x20D8,
  tunnelers = 0x20DC, arabian_archers = 0x20E0, slaves = 0x20E4, slingers = 0x20E8,
  assassins = 0x20EC, horse_archers = 0x20F0, arabian_swordsmen = 0x20F4, fire_throwers = 0x20F8,
}
-- The game keeps one entry per building type and a count of inns.
local BUILDINGS = {
  keep = 0x94, stockpile = 0xBC, granary = 0xE4, armoury = 0x10C, barracks = 0x15C,
  marketplace = 0x1AC, campground = 0x1D4, engineers_guild = 0x1FC, tunnelers_guild = 0x224,
  mercenary_post = 0x24C, oil_smelter = 0x274,
}
local INNS = 0x22D0

---The value of one player as a function(slot).
local function goodsValue(good)
  local group = GROUPS[good] or (GOODS[good] and { GOODS[good] })
  if group == nil then return nil end
  return function(slot)
    local total = 0
    for _, index in ipairs(group) do
      total = total + players.read(slot, RESOURCES + index * 4)
    end
    return total
  end
end

local function fieldValue(offset)
  return offset and function(slot) return players.read(slot, offset) end
end

local function buildingValue(kind)
  if kind == "inns" then return fieldValue(INNS) end
  local offset = BUILDINGS[kind]
  return offset and function(slot) return players.read(slot, offset) > 0 and 1 or 0 end
end

local function integer(value)
  return type(value) == "number" and math.tointeger(value) or nil
end

---A test of `value(slot)` against at_least and at_most, for any player `player` names.
local function compare(params, value, what)
  if value == nil then
    return nil, string.format("unknown %s '%s'", what, tostring(params[what]))
  end
  local low, high = params.at_least, params.at_most
  if (low == nil and high == nil) or (low ~= nil and integer(low) == nil)
      or (high ~= nil and integer(high) == nil) then
    return nil, "needs whole numbers at_least or at_most"
  end
  return function(slot)
    local amount = value(slot)
    return (low == nil or amount >= low) and (high == nil or amount <= high)
  end
end

local function months(params)
  local year, month = integer(params.year), params.month == nil and 1 or integer(params.month)
  if year == nil or month == nil or month < 1 or month > 12 then return nil end
  return year * 12 + month - 1
end

-- type -> function(params) giving a test of one player (function(slot)), or nil and a reason
local PLAYER_TESTS = {
  goods_in_stock = function(p) return compare(p, goodsValue(p.good), "good") end,
  gold_income = function(p) return compare(p, fieldValue(INCOME[p.source]), "source") end,
  troops = function(p) return compare(p, fieldValue(TROOPS[p.type or "any"]), "type") end,
  buildings = function(p) return compare(p, buildingValue(p.type), "type") end,
  lord_alive = function() return players.lordAlive end,
  player_in_game = function()
    return function(slot) return players.lordAlive(slot) and players.read(slot, game.CAMPGROUND_ID) > 0 end
  end,
  team = function(p)
    local team = integer(p.team)
    if team == nil then return nil, "needs a team number" end
    return function(slot) return players.team(slot) == team end
  end,
  allies_alive = function()
    return function(slot)
      local team = players.team(slot)
      for other = 1, players.MAX do
        if other ~= slot and team ~= 0 and players.team(other) == team and players.lordAlive(other) then
          return true
        end
      end
      return false
    end
  end,
}
for name in pairs(FIELDS) do
  PLAYER_TESTS[name] = function(p) return compare(p, fieldValue(FIELDS[name]), name) end
end

local compile

local function compileList(list, where, report, withThem)
  if type(list) ~= "table" or #list == 0 then
    return nil, true, "needs a list of conditions"
  end
  local tests, tainted = {}, false
  for index, item in ipairs(list) do
    local test, childTainted = compile(item, string.format("%s[%d]", where, index), report, withThem)
    tests[index], tainted = test, tainted or childTainted
  end
  return tests, tainted
end

local function never() return false end

-- type -> function(params, where, report, withThem) giving test(ctx) and whether an unreadable part
-- is inside
local COMBINATORS = {
  all = function(list, where, report, withThem)
    local tests, tainted, problem = compileList(list, where, report, withThem)
    if tests == nil then return nil, true, problem end
    return function(ctx)
      for _, test in ipairs(tests) do
        if not test(ctx) then return false end
      end
      return true
    end, tainted
  end,
  any = function(list, where, report, withThem)
    local tests, tainted, problem = compileList(list, where, report, withThem)
    if tests == nil then return nil, true, problem end
    return function(ctx)
      for _, test in ipairs(tests) do
        if test(ctx) then return true end
      end
      return false
    end, tainted
  end,
  count = function(params, where, report, withThem)
    local need = type(params) == "table" and integer(params.at_least) or nil
    if need == nil then return nil, true, "needs a whole number at_least" end
    local tests, tainted, problem = compileList(params.of, where .. ".of", report, withThem)
    if tests == nil then return nil, true, problem end
    return function(ctx)
      local met = 0
      for _, test in ipairs(tests) do
        if test(ctx) then met = met + 1 end
      end
      return met >= need
    end, tainted
  end,
  ["not"] = function(inner, where, report, withThem)
    local test, tainted = compile(inner, where, report, withThem)
    if tainted then return never, true end
    return function(ctx) return not test(ctx) end, false
  end,
}

-- type -> function(params) giving test(ctx), or nil and a reason
local TIME_TESTS = {
  date = function(p)
    local at = months(p)
    return at and function(ctx) return ctx.months >= at end
  end,
  before = function(p)
    local at = months(p)
    return at and function(ctx) return ctx.months < at end
  end,
  months_passed = function(p)
    local count = integer(p.months)
    return count and function(ctx) return ctx.months - ctx.start >= count end
  end,
}

local function killedBy(params, withThem)
  local killers, reason = players.selector(params.killer, withThem)
  if killers == nil then return nil, "killer: " .. reason end
  return function(ctx, slot)
    local killer = players.read(slot, game.LORD_KILLED_BY)
    for _, other in ipairs(killers(ctx.you, ctx.them)) do
      if other == killer then return true end
    end
    return false
  end
end

---test(ctx) of condition `value`, and whether an unreadable part is inside it. `report(where,
---problem)` is told about each part that can't be read. With `withThem`, players may name them, the
---player ctx.them.
compile = function(value, where, report, withThem)
  local kind, params = nil, nil
  if type(value) == "table" then
    kind, params = next(value)
    if next(value, kind) ~= nil then kind = nil end
  end
  if type(kind) ~= "string" then
    report(where, "a condition is an object with one key")
    return never, true
  end
  where = where .. "." .. kind
  local test, tainted, problem
  if COMBINATORS[kind] then
    test, tainted, problem = COMBINATORS[kind](params, where, report, withThem)
  elseif type(params) ~= "table" then
    problem = "needs an object"
  elseif TIME_TESTS[kind] then
    test = TIME_TESTS[kind](params)
    problem = test == nil and "needs a whole year, month 1-12 or months" or nil
  elseif PLAYER_TESTS[kind] or kind == "lord_killed_by" or kind == "fair_arrives" then
    local selector, reason = players.selector(params.player, withThem)
    local one
    if selector == nil then
      problem = "player: " .. reason
    elseif kind == "lord_killed_by" then
      one, problem = killedBy(params, withThem)
    elseif kind == "fair_arrives" then
      one = function(ctx, slot) return ctx.arrived ~= nil and ctx.arrived[slot] == true end
    else
      local slotTest
      slotTest, problem = PLAYER_TESTS[kind](params)
      one = slotTest and function(_, slot) return slotTest(slot) end
    end
    if one ~= nil then
      test = function(ctx)
        for _, slot in ipairs(selector(ctx.you, ctx.them)) do
          if one(ctx, slot) then return true end
        end
        return false
      end
    end
  else
    problem = "unknown condition"
  end
  if test == nil then
    report(where, problem or "can't be read")
    return never, true
  end
  return test, tainted == true
end

conditions.compile = compile
conditions.GOODS = GOODS
conditions.RESOURCES = RESOURCES

return conditions
