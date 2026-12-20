-- Conquest: when a player the rule names kills an enemy lord in a skirmish, that lord's castle becomes
-- theirs instead of crumbling. The game's own change of ownership gives them its active buildings,
-- walls, moat, units (the lady and the jester leave), tribes and entities; the goods and gold of its
-- stores join theirs. Its units lose the hold the AI's orders left them, so they take move orders, and
-- flags take their new owner's colour. Their own keep, campfire, stockpile, granary and other main
-- buildings stay theirs; where they have none, the conquered one takes its place. A conqueror with a
-- keep doesn't get the dead lord's keep: it crumbles with the rest the game destroys (buildings not
-- finished). Each player conquers at most `castles` castles; later kills end as in the game. Counts
-- are kept in the game's saves.
--
-- Limits, from your first conquest on (the build menu, the barracks and the mercenary post are yours):
--   `recruit` "lord": you recruit only the troops `recruit_lords` lists for the lords you conquered,
--   and `recruit_extra`. The barracks and the mercenary post offer only these, of the troops the map
--   offers; the recruit command recruits no other.
--   `recruit_lords`: per lord (the AI character, as `LORDS` names it), its `troops` and `engines`.
--   Your conquest of the lord makes its engines available in the map's building availability.
--   `building_limits` true: you own at most as many buildings of each pillage structure name as you
--   owned after the conquest, plus `building_owned_extra` for a kind you owned ("unlimited": no
--   limit for it), plus `building_extra`; destroyed ones can be built again. The map's building
--   availability shows a building at its limit as not available, and the place command doesn't
--   place it. It is updated before each placement and each day.
-- A later conquest adds its lord's troops and engines and raises a limit to what you own after it.
-- Saves keep the limits; the game's saves keep the building availability.
--
-- Rule: { "players": selector (who can conquer; "you"), "castles": whole number from 1 (1),
-- "recruit": "lord", "recruit_extra": [ troop names ], "recruit_lords": { lord: { "troops":
-- [ troop names ], "engines": [ engine names ] } }, "building_limits": true, "building_owned_extra":
-- whole number from 0 or "unlimited", "building_extra": { structure name: whole number from 0 } }.

local buildings = require("scenarioevents.buildings")
local game = require("scenarioevents.game")
local pillage = require("scenarioevents.pillage")
local players = require("scenarioevents.players")

local conquest = {}

-- Troop names, as Custom Skirmish Trails' recruitable_ columns name them, and their unit types. The
-- barracks offer the types from 22 and the mercenary post those from 70, 7 each, in this order.
conquest.TROOPS = {
  archers = 22, crossbowmen = 23, spearmen = 24, pikemen = 25, macemen = 26, swordsmen = 27, knights = 28,
  arabian_bows = 70, slaves = 71, slingers = 72, assassins = 73, horse_archers = 74, arabian_swordsmen = 75,
  fire_throwers = 76, tunnelers = 5, laddermen = 29, engineers = 30, monks = 37,
}
local EURO, MERCENARY, OFFERED = 22, 70, 7
-- The AI characters; PlayerData's AI type of a lord is its character + 1.
conquest.LORDS = { "rat", "snake", "pig", "wolf", "saladin", "caliph", "sultan", "richard", "frederick",
  "phillip", "wazir", "emir", "nizar", "sheriff", "marshal", "abbot" }
local IS_LORD = {}
for _, name in ipairs(conquest.LORDS) do IS_LORD[name] = true end
conquest.ENGINES = { catapult = true, trebuchet = true, siege_tower = true, battering_ram = true,
  portable_shield = true, mangonel = true, ballista = true, fire_ballista = true }
-- The limited buildings: a pillage structure name and its index in the map's building availability.
local LIMITED, AVAILABILITY = {}, {}
for index, name in ipairs(buildings) do
  if name then AVAILABILITY[name] = index - 1 end
  if name and pillage.STRUCTURES[name] then LIMITED[name] = index - 1 end
end
-- The limit of a kind that `building_owned_extra` "unlimited" frees.
local UNLIMITED = 0x7FFFFFFF

local b = nil
local flags = nil  -- { conquest, recruits, forbidden, places }: what the game code reads
local rule = nil   -- { castles, players, recruit, troops, limits, extra }
local counts = nil -- per slot 1-8: the castles conquered
local limits = nil -- what saves keep: { troops = { what the barracks and the mercenary post offered },
                   -- recruits = { troop names }, buildings = { [name] = limit }, offered = { [name] = availability } }

---A rule from its JSON, or nil; `report(where, problem)` names what can't be read.
local function compile(value, report)
  if value == nil then return nil end
  if type(value) ~= "table" then
    report("conquest", "it is an object with players and castles")
    return nil
  end
  local castles = value.castles == nil and 1 or math.tointeger(value.castles)
  if castles == nil or castles < 1 then
    report("conquest.castles", "it is a whole number from 1")
    return nil
  end
  local selector, reason = players.selector(value.players == nil and "you" or value.players)
  if selector == nil then
    report("conquest.players", reason)
    return nil
  end
  local result = { castles = castles, players = selector, recruit = value.recruit == "lord", troops = {},
    limits = value.building_limits == true, extra = {}, owned = 0 }
  if value.recruit ~= nil and not result.recruit then report("conquest.recruit", "it is \"lord\"") end
  if value.building_limits ~= nil and type(value.building_limits) ~= "boolean" then
    report("conquest.building_limits", "it is true or false")
  end
  local extra = value.recruit_extra
  if extra ~= nil and (type(extra) ~= "table" or not result.recruit) then
    report("conquest.recruit_extra", "it is a list of troop names, with recruit \"lord\"")
  end
  for _, name in ipairs(result.recruit and type(extra) == "table" and extra or {}) do
    if conquest.TROOPS[name] then
      result.troops[name] = true
    else
      report("conquest.recruit_extra", string.format("'%s' is not a troop name", tostring(name)))
    end
  end
  local lords = value.recruit_lords
  if lords ~= nil and type(lords) ~= "table" then
    report("conquest.recruit_lords", "it is an object of lords, each with troops and engines")
  end
  result.lords = {}
  for lord, entry in pairs(type(lords) == "table" and lords or {}) do
    local where = "conquest.recruit_lords." .. tostring(lord)
    if not IS_LORD[lord] then
      report(where, "it is not a lord's name")
    elseif type(entry) ~= "table" then
      report(where, "it is an object with troops and engines")
    else
      local own = { troops = {}, engines = {} }
      for _, name in ipairs(type(entry.troops) == "table" and entry.troops or {}) do
        if conquest.TROOPS[name] then
          own.troops[#own.troops + 1] = name
        else
          report(where .. ".troops", string.format("'%s' is not a troop name", tostring(name)))
        end
      end
      for _, name in ipairs(type(entry.engines) == "table" and entry.engines or {}) do
        if conquest.ENGINES[name] then
          own.engines[#own.engines + 1] = name
        else
          report(where .. ".engines", string.format("'%s' is not an engine name", tostring(name)))
        end
      end
      result.lords[lord] = own
    end
  end
  local owned = value.building_owned_extra
  if owned ~= nil then
    local count = owned == "unlimited" and UNLIMITED or math.tointeger(owned)
    if result.limits and count ~= nil and count >= 0 then
      result.owned = count
    else
      report("conquest.building_owned_extra", "it is a whole number from 0 or \"unlimited\", with building_limits")
    end
  end
  extra = value.building_extra
  if extra ~= nil and (type(extra) ~= "table" or not result.limits) then
    report("conquest.building_extra", "it is an object of building names and numbers, with building_limits")
  end
  for name, number in pairs(result.limits and type(extra) == "table" and extra or {}) do
    local count = math.tointeger(number)
    if LIMITED[name] == nil then
      report("conquest.building_extra", string.format("'%s' is not a building name", tostring(name)))
    elseif count == nil or count < 0 then
      report("conquest.building_extra." .. name, "it is a whole number from 0")
    else
      result.extra[name] = count
    end
  end
  return result
end

---The counts of a save (decoded JSON), or nil when they can't be read.
local function restored(saved)
  if type(saved) ~= "table" or #saved ~= players.MAX then return nil end
  local slots = {}
  for slot, count in ipairs(saved) do
    slots[slot] = math.tointeger(count)
    if slots[slot] == nil then return nil end
  end
  return slots
end

---Checks a conquest rule as the game reads it, without game state: the compiled rule or nil, and
---`report(where, problem)` for each part that can't be read.
conquest.check = compile

---`list` when it is a list of `size` whole numbers, else nil.
local function numbers(list, size)
  if type(list) ~= "table" or #list ~= size then return nil end
  for _, number in ipairs(list) do
    if math.tointeger(number) == nil then return nil end
  end
  return list
end

---The limits of a save (decoded JSON): the parts that can be read.
local function restoredLimits(saved)
  if type(saved) ~= "table" then return {} end
  local result = { troops = numbers(saved.troops, 2 * OFFERED) }
  if result.troops and type(saved.recruits) == "table" then
    result.recruits = {}
    for _, name in ipairs(saved.recruits) do
      if conquest.TROOPS[name] then result.recruits[#result.recruits + 1] = name end
    end
  else
    result.troops = nil
  end
  if type(saved.buildings) == "table" and type(saved.offered) == "table" then
    result.buildings, result.offered = {}, {}
    for name in pairs(LIMITED) do
      result.buildings[name] = math.tointeger(saved.buildings[name])
      result.offered[name] = math.tointeger(saved.offered[name])
      if result.buildings[name] == nil or result.offered[name] == nil then
        result.buildings, result.offered = nil, nil
        break
      end
    end
  end
  return result
end

---The address of the int with which the barracks or the mercenary post offer the troop `unit`, and its
---index in `limits.troops`; nil for another troop.
local function offer(unit)
  if unit >= EURO and unit < EURO + OFFERED then return b.recruits.euro + 4 * (unit - EURO), unit - EURO + 1 end
  if unit >= MERCENARY and unit < MERCENARY + OFFERED then
    return b.recruits.mercenary + 4 * (unit - MERCENARY), unit - MERCENARY + OFFERED + 1
  end
end

---Offers and lets you recruit only the troops of `limits.recruits` and the rule's extras.
local function writeRecruits()
  local allowed = {}
  for _, name in ipairs(limits.recruits) do allowed[name] = true end
  for name in pairs(rule.troops) do allowed[name] = true end
  for name, unit in pairs(conquest.TROOPS) do
    local on = allowed[name] == true
    local address, index = offer(unit)
    if address then
      local offered = limits.troops[index]
      core.writeInteger(address, on and offered or 0)
      on = on and offered ~= 0
    end
    core.writeByte(flags.forbidden + unit, on and 0 or 1)
  end
  core.writeByte(flags.recruits, 1)
end

---The rule's entry for the lord of `slot` ({ troops, engines }), empty when it has none.
local function lordEntry(slot)
  local name = conquest.LORDS[players.read(slot, game.AI_TYPE) - 1]
  return name and rule.lords[name] or { troops = {}, engines = {} }
end

---Makes `engines` available in the map's building availability.
local function allowEngines(engines)
  if #engines == 0 then return end
  for _, name in ipairs(engines) do core.writeSmallInteger(b.limits.list + 2 * AVAILABILITY[name], 1) end
  b.limits.commit(b.limits.mapState)
end

---The buildings of the structure `name` that `slot` owns.
local function owned(slot, name)
  local total = 0
  for _, kind in ipairs(pillage.STRUCTURES[name]) do
    total = total + b.limits.count(b.conquest.buildings, slot, kind, 0)
  end
  return total
end

---Whether the rule limits buildings, so that the limits are shown each day.
function conquest.limited()
  return rule ~= nil and rule.limits and b.limits ~= nil
end

---Shows each limited building as not available while you own as many as its limit, as the map has it
---otherwise.
function conquest.refresh()
  if limits == nil or limits.buildings == nil or b.limits == nil then return end
  local you = players.localSlot()
  if you == nil then return end
  local changed = false
  for name, limit in pairs(limits.buildings) do
    local address = b.limits.list + 2 * LIMITED[name]
    local value = owned(you, name) < limit and limits.offered[name] or 0
    if core.readSmallInteger(address) ~= value then
      core.writeSmallInteger(address, value)
      changed = true
    end
  end
  if changed then b.limits.commit(b.limits.mapState) end
end

local function run(fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    conquest.set(nil)
    log(ERROR, "Conquest stopped after an error.")
    log(WARNING, tostring(err))
  end
end

---Shows the limited buildings as refresh does; an error stops conquest.
function conquest.update()
  run(conquest.refresh)
end

---Your limits after a conquest of the lord whose troops are `troops`.
local function limit(troops)
  local you = players.localSlot()
  if rule.recruit and b.recruits then
    if limits.troops == nil then
      limits.troops, limits.recruits = {}, {}
      for unit = EURO, EURO + OFFERED - 1 do limits.troops[#limits.troops + 1] = core.readInteger((offer(unit))) end
      for unit = MERCENARY, MERCENARY + OFFERED - 1 do
        limits.troops[#limits.troops + 1] = core.readInteger((offer(unit)))
      end
    end
    local known = {}
    for _, name in ipairs(limits.recruits) do known[name] = true end
    for _, name in ipairs(troops) do
      if not known[name] then limits.recruits[#limits.recruits + 1] = name end
    end
    writeRecruits()
  end
  if rule.limits and b.limits then
    if limits.buildings == nil then
      limits.buildings, limits.offered = {}, {}
      for name, index in pairs(LIMITED) do
        limits.offered[name] = core.readSmallInteger(b.limits.list + 2 * index)
      end
    end
    for name in pairs(LIMITED) do
      local count = owned(you, name)
      local limit = count > 0 and rule.owned == UNLIMITED and UNLIMITED
        or count + (count > 0 and rule.owned or 0) + (rule.extra[name] or 0)
      limits.buildings[name] = math.max(limits.buildings[name] or 0, limit)
    end
    core.writeByte(flags.places, 1)
    conquest.refresh()
  end
end

---Sets the game's conquest rule (JSON, or nil for none), its saved counts and its saved limits;
---returns the counts and the limits to keep in the game's state, each nil for none.
function conquest.set(value, saved, savedLimits, report)
  rule = b and compile(value, report) or nil
  counts, limits = nil, nil
  if rule then
    counts = restored(saved)
    if counts == nil then
      counts = {}
      for slot = 1, players.MAX do counts[slot] = 0 end
    end
    if rule.recruit and not b.recruits then report("conquest.recruit", "conquest recruits are off") end
    if rule.limits and not b.limits then report("conquest.building_limits", "conquest building limits are off") end
    if next(rule.lords) and not b.limits then report("conquest.recruit_lords", "conquest building limits are off") end
    if rule.recruit or rule.limits then limits = restoredLimits(savedLimits) end
  end
  if flags then
    core.writeByte(flags.conquest, rule and 1 or 0)
    core.writeByte(flags.recruits, 0)
    core.writeByte(flags.places, 0)
    if limits and limits.troops and b.recruits then writeRecruits() end
    if limits and limits.buildings and b.limits then
      core.writeByte(flags.places, 1)
      conquest.update()
    end
  end
  return counts, limits
end

local function entry(slot, index)
  return b.players + slot * game.PLAYER_SIZE + game.KEEP + index * game.ENTRY_SIZE
end

local function goods(slot, index)
  return b.players + slot * game.PLAYER_SIZE + game.GOODS + index * 4
end

---Gives `winner` the castle of `loser`.
local function transfer(loser, winner)
  local c = b.conquest
  local keep = players.read(loser, game.KEEP)
  local parked = keep > 0 and players.read(winner, game.KEEP) > 0
  if parked then core.writeSmallInteger(c.owners + keep * game.BUILDING_RECORD, 0) end
  local moved = {}
  for id = 1, core.readInteger(c.units) - 1 do
    local unit = c.records + id * game.UNIT_SIZE
    if core.readSmallInteger(unit + game.UNIT_OWNER) == loser then moved[#moved + 1] = unit end
  end
  local own = {}
  for index = 0, game.ENTRIES - 1 do
    local address = entry(winner, index)
    if core.readInteger(address) > 0 then own[address] = core.readBytes(address, game.ENTRY_SIZE) end
  end
  c.change(c.state, loser, winner)
  for address, bytes in pairs(own) do core.writeBytes(address, bytes) end
  for _, unit in ipairs(moved) do
    if core.readSmallInteger(unit + game.UNIT_OWNER) == winner then
      core.writeSmallInteger(unit + game.UNIT_HELD, 0)
    end
  end
  c.flagColours()
  if parked then core.writeSmallInteger(c.owners + keep * game.BUILDING_RECORD, loser) end
  for index = 0, game.GOODS_COUNT - 1 do
    core.writeInteger(goods(winner, index), core.readInteger(goods(winner, index))
      + core.readInteger(goods(loser, index)))
    core.writeInteger(goods(loser, index), 0)
  end
end

---The lord of `loser` is dead and its castle is about to be destroyed.
local function conquer(loser)
  local winner = players.killer(loser)
  if winner < 1 or winner > players.MAX or winner == loser or players.allied(winner, loser)
      or not players.lordAlive(winner) or counts[winner] >= rule.castles then
    return
  end
  for _, slot in ipairs(rule.players(players.localSlot())) do
    if slot == winner then
      counts[winner] = counts[winner] + 1
      local lord = lordEntry(loser)
      transfer(loser, winner)
      if winner == players.localSlot() then
        if limits then limit(lord.troops) end
        if b.limits then allowEngines(lord.engines) end
      end
      return
    end
  end
end

---The game code is about to destroy the castle of the slot in esi, whose lord died.
function conquest.conquer(registers)
  if rule then run(conquer, registers.ESI) end
  return registers
end

---The place command is about to place a building while your buildings are limited.
function conquest.placing(registers)
  conquest.update()
  return registers
end

---`bindings.conquest` is bound, and `bindings.recruits` and `bindings.limits` where they are on. The
---game code reads `gameFlags` conquest, recruits, forbidden and places.
function conquest.bind(bindings, gameFlags)
  b, flags = bindings, gameFlags
end

return conquest
