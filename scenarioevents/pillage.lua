-- Pillage: when a unit, engine or fire of one player destroys a pillageable structure of an enemy,
-- that player receives `percent` % of the structure's build cost, part by part, through the game's
-- own resource gain: gold always, goods only into a store with room, the rest is lost. Buildings
-- cost what the game's cost table says now; a wall tile costs half a stone, as the game charges it.
-- Fractions are carried per player and kept in the game's saves.
--
-- Rule: { "percent": 0-100 (50), "structures": [ building names, "walls" ], "players": selector
-- (who can receive it; "you") }.

local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local pillage = {}

-- The resources of the cost table's columns: wood, stone, iron, pitch, gold.
local RESOURCES = { 2, 4, 6, 7, 15 }
-- Costs are counted in quarters, percent of them in hundredths.
local QUARTERS = 4
local WHOLE = QUARTERS * 100
local WALL_COST = { 0, 2, 0, 0, 0 }
local SYNC_MODES = { [0] = true, [99] = true } -- single player: scenario and skirmish

-- Building names, as Custom Skirmish Trails' buildable_ columns name them, and their types.
pillage.STRUCTURES = {
  hovel = { 1, 2 }, woodcutters_hut = { 3 }, iron_mine = { 5 }, pitch_rig = { 6 },
  hunters_post = { 7 }, mercenary_post = { 8 }, barracks = { 9 }, stockpile = { 10 },
  armory = { 11 }, fletchers_workshop = { 12 }, blacksmiths_workshop = { 13 },
  poleturners_workshop = { 14 }, armorers_workshop = { 15 }, tanners_workshop = { 16 },
  bakery = { 17 }, brewery = { 18 }, granary = { 19 }, quarry = { 20 }, inn = { 22 },
  apothecary = { 23 }, engineers_guild = { 24 }, tunnelers_guild = { 25 }, marketplace = { 26 },
  well = { 27 }, oil_smelter = { 28 }, wheat_farm = { 30 }, hops_farm = { 31 },
  apple_orchard = { 32 }, dairy_farm = { 33 }, mill = { 34 }, stables = { 35 }, chapel = { 36 },
  church = { 37 }, cathedral = { 38 }, large_stone_gatehouse = { 45 },
  small_stone_gatehouse = { 46 }, small_wooden_gatehouse = { 47, 48 }, drawbridge = { 49 },
  killing_pits = { 67 }, pitch_ditch = { 68 }, water_pot = { 70 }, lookout_tower = { 74 },
  perimeter_turret = { 75 }, defense_turret = { 76 }, square_tower = { 77 }, round_tower = { 78 },
  caged_war_dogs = { 99 },
  good_things = { 65, 66, 100, 101, 102, 103, 104, 105 },
  bad_things = { 62, 63, 64, 91, 92, 93, 94, 95, 96, 97, 98 },
}
pillage.WALLS = "walls"

local b = nil
local active = nil -- the byte the game code reads
local rule = nil   -- { percent, types, walls, players }
local carry = nil  -- per slot 1-8, per resource: the hundredths of quarters not yet paid

---A rule from its JSON, or nil; `report(where, problem)` names what can't be read.
local function compile(value, report)
  if value == nil then return nil end
  if type(value) ~= "table" then
    report("pillage", "it is an object with percent, structures and players")
    return nil
  end
  local percent = value.percent == nil and 50 or math.tointeger(value.percent)
  if percent == nil or percent < 0 or percent > 100 then
    report("pillage.percent", "it is a whole number from 0 to 100")
    return nil
  end
  local selector, reason = players.selector(value.players == nil and "you" or value.players)
  if selector == nil then
    report("pillage.players", reason)
    return nil
  end
  local result = { percent = percent, types = {}, walls = false, players = selector }
  for _, name in ipairs(type(value.structures) == "table" and value.structures or {}) do
    if name == pillage.WALLS then
      result.walls = true
    elseif pillage.STRUCTURES[name] then
      for _, kind in ipairs(pillage.STRUCTURES[name]) do result.types[kind] = true end
    else
      report("pillage.structures", string.format("'%s' is not a building name", tostring(name)))
    end
  end
  return result
end

local function zeros()
  local slots = {}
  for slot = 1, players.MAX do slots[slot] = { 0, 0, 0, 0, 0 } end
  return slots
end

---The carry of a save (decoded JSON), or nil when it can't be read.
local function restored(saved)
  if type(saved) ~= "table" or #saved ~= players.MAX then return nil end
  local slots = {}
  for slot, parts in ipairs(saved) do
    if type(parts) ~= "table" or #parts ~= #RESOURCES then return nil end
    slots[slot] = {}
    for index, part in ipairs(parts) do
      slots[slot][index] = math.tointeger(part)
      if slots[slot][index] == nil then return nil end
    end
  end
  return slots
end

---Checks a pillage rule as the game reads it, without game state: the compiled rule or nil, and
---`report(where, problem)` for each part that can't be read; an empty `structures` is reported too.
function pillage.check(value, report)
  if type(value) == "table" and (type(value.structures) ~= "table" or #value.structures == 0) then
    report("pillage.structures", "at least one structure is needed")
  end
  return compile(value, report)
end

---The build cost of the structure `name` in the game's cost table now, as { wood, stone, iron, pitch,
---gold }, or nil when the table isn't bound or `name` is not a structure.
function pillage.cost(name)
  local types = pillage.STRUCTURES[name]
  if b == nil or b.pillage == nil or (types == nil and name ~= pillage.WALLS) then return nil end
  local parts = {}
  for index = 1, #RESOURCES do
    parts[index] = types and math.max(core.readInteger(b.pillage.costs + types[1] * game.COST_ROW + (index - 1) * 4), 0)
      or WALL_COST[index] / QUARTERS
  end
  return { wood = parts[1], stone = parts[2], iron = parts[3], pitch = parts[4], gold = parts[5] }
end

---Sets the game's pillage rule (JSON, or nil for none) and its saved carry; returns the carry to
---keep in the game's state, or nil.
function pillage.set(value, saved, report)
  rule = b and compile(value, report) or nil
  carry = rule and (restored(saved) or zeros()) or nil
  if active then core.writeByte(active, rule and 1 or 0) end
  return carry
end

---Pays `attacker` its share of `cost` (quarters per resource) for a structure of `owner`.
local function pay(attacker, owner, cost)
  if attacker < 1 or attacker > players.MAX or owner < 1 or owner > players.MAX
      or attacker == owner or players.allied(attacker, owner)
      or not SYNC_MODES[core.readInteger(b.syncMode)] then
    return
  end
  local receives = false
  for _, slot in ipairs(rule.players(players.localSlot())) do
    receives = receives or slot == attacker
  end
  if not receives then return end
  local parts = carry[attacker]
  for index, resource in ipairs(RESOURCES) do
    parts[index] = parts[index] + cost[index] * rule.percent
    local amount = parts[index] // WHOLE
    if amount > 0 then
      parts[index] = parts[index] - amount * WHOLE
      b.pillage.gain(b.pillage.state, attacker, resource, amount)
    end
  end
end

local function run(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    pillage.set(nil)
    log(ERROR, "Pillage stopped after an error.")
    log(WARNING, tostring(err))
  end
end

---A building is destroyed: `offset` is its record offset.
local function building(attacker, offset)
  local field = b.pillage.owner + offset
  local kind = core.readSmallInteger(field + game.BUILDING_TYPE)
  if not rule.types[kind] then return end
  local row = b.pillage.costs + kind * game.COST_ROW
  local cost = {}
  for index = 1, #RESOURCES do
    cost[index] = math.max(core.readInteger(row + (index - 1) * 4), 0) * QUARTERS
  end
  pay(attacker, core.readSmallInteger(field), cost)
end

---A wall tile of `owner` is destroyed.
local function wall(owner, attacker)
  if rule.walls then pay(attacker, owner, WALL_COST) end
end

---The game code reports a destroyed building: ebx the attacking slot, esi its record offset.
function pillage.building(registers)
  if rule then run(building, registers.EBX, registers.ESI) end
  return registers
end

---The game code reports a destroyed wall tile: eax its owner, edx the attacking slot.
function pillage.wall(registers)
  if rule then run(wall, registers.EAX, registers.EDX) end
  return registers
end

---`bindings.pillage` is bound and the game code reports destructions while the byte `flag` is set.
function pillage.bind(bindings, flag)
  b, active = bindings, flag
end

return pillage
