-- Conquest: when a player the rule names kills an enemy lord in a skirmish, that lord's castle becomes
-- theirs instead of crumbling. The game's own change of ownership gives them its active buildings,
-- walls, moat, units (the lady and the jester leave), tribes and entities; the goods and gold of its
-- stores join theirs. Troops the AI gave a role lose the rally flag the AI's orders left them, so they
-- take move orders, and flags take their new owner's colour. Their own keep, campfire, stockpile,
-- granary and other main buildings stay theirs; where they have none, the conquered one takes its
-- place. A conqueror with a keep doesn't get the dead lord's keep: it crumbles with the rest the game
-- destroys (buildings not finished). Each player conquers at most `castles` castles; later kills end
-- as in the game. Counts are kept in the game's saves.
--
-- Rule: { "players": selector (who can conquer; "you"), "castles": whole number from 1 (1) }.

local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local conquest = {}

local b = nil
local active = nil -- the byte the game code reads
local rule = nil   -- { castles, players }
local counts = nil -- per slot 1-8: the castles conquered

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
  return { castles = castles, players = selector }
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

---Sets the game's conquest rule (JSON, or nil for none) and its saved counts; returns the counts to
---keep in the game's state, or nil.
function conquest.set(value, saved, report)
  rule = b and compile(value, report) or nil
  counts = nil
  if rule then
    counts = restored(saved)
    if counts == nil then
      counts = {}
      for slot = 1, players.MAX do counts[slot] = 0 end
    end
  end
  if active then core.writeByte(active, rule and 1 or 0) end
  return counts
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
  local troops = {}
  for id = 1, core.readInteger(c.units) - 1 do
    local unit = c.records + id * game.UNIT_SIZE
    if core.readSmallInteger(unit + game.UNIT_OWNER) == loser
        and core.readSmallInteger(unit + game.UNIT_BEHAVIOUR) ~= 0 then
      troops[#troops + 1] = unit
    end
  end
  local own = {}
  for index = 0, game.ENTRIES - 1 do
    local address = entry(winner, index)
    if core.readInteger(address) > 0 then own[address] = core.readBytes(address, game.ENTRY_SIZE) end
  end
  c.change(c.state, loser, winner)
  for address, bytes in pairs(own) do core.writeBytes(address, bytes) end
  for _, unit in ipairs(troops) do
    if core.readSmallInteger(unit + game.UNIT_OWNER) == winner then
      core.writeSmallInteger(unit + game.UNIT_RALLY, 0)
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
      transfer(loser, winner)
      return
    end
  end
end

---The game code is about to destroy the castle of the slot in esi, whose lord died.
function conquest.conquer(registers)
  if rule then
    local ok, err = pcall(conquer, registers.ESI)
    if not ok then
      conquest.set(nil)
      log(ERROR, "Conquest stopped after an error.")
      log(WARNING, tostring(err))
    end
  end
  return registers
end

---`bindings.conquest` is bound and the game code asks for conquests while the byte `flag` is set.
function conquest.bind(bindings, flag)
  b, active = bindings, flag
end

return conquest
