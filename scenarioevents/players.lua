-- The players of the running game: their records, lords, teams, and the player selectors of rules.
-- A selector names players by colour (the slot), by role (you, enemies, allies, everyone, them) or by
-- team ({ "team": n }), or is a list of these. you, enemies and allies are relative to the local
-- player; them is the player an event with for_each runs for.

local game = require("scenarioevents.game")

local players = {}

players.MAX = 8
players.COLORS = { red = 1, orange = 2, yellow = 3, blue = 4, black = 5, purple = 6, lightblue = 7, green = 8 }
local ROLES = { you = true, enemies = true, allies = true, everyone = true, them = true }

local b = nil

function players.bind(bindings)
  b = bindings
end

function players.bound()
  return b ~= nil
end

---The int at `offset` of `slot`'s record.
function players.read(slot, offset)
  return core.readInteger(b.players + slot * game.PLAYER_SIZE + offset)
end

---`slot` has a lord that isn't marked killed.
function players.lordAlive(slot)
  return players.read(slot, game.LORD_ID) > 0 and players.read(slot, game.LORD_KILLED_BY) == 0
end

---The slot credited with killing `slot`'s lord, 0 for none: in a skirmish from the killers the lord's
---death records (b.killers), else the lord's LORD_KILLED_BY.
function players.killer(slot)
  if b.killers ~= nil and core.readInteger(b.syncMode) == 99 then
    return core.readInteger(b.killers + slot * 4)
  end
  return players.read(slot, game.LORD_KILLED_BY)
end

---`slot` takes part in the game: it has a lord, alive or killed.
function players.inGame(slot)
  return players.read(slot, game.LORD_ID) > 0 or players.read(slot, game.LORD_KILLED_BY) ~= 0
end

function players.team(slot)
  return core.readInteger(b.mapAndTime + game.TEAMS + slot * 4)
end

function players.localSlot()
  return b.localSlot and core.readInteger(b.localSlot) or nil
end

---Players 1-8: `lords` those whose lord is alive, `players` those who also still have their keep.
function players.facts()
  local facts = { lords = {}, players = {} }
  for slot = 1, players.MAX do
    if players.lordAlive(slot) then
      facts.lords[slot] = true
      if players.read(slot, game.CAMPGROUND_ID) > 0 then
        facts.players[slot] = true
      end
    end
  end
  return facts
end

function players.livingLords()
  local count = 0
  for slot = 1, players.MAX do
    if players.lordAlive(slot) then count = count + 1 end
  end
  return count
end

---`slot` and `other` are on one team (team 0 is no team).
function players.allied(slot, other)
  local team = players.team(slot)
  return team ~= 0 and team == players.team(other)
end

local function member(part, slot, you, them)
  if type(part) == "number" then
    return slot == part
  elseif type(part) == "table" then
    return players.team(slot) == part.team
  elseif part == "everyone" then
    return true
  elseif part == "them" then
    return slot == them
  elseif you == nil then
    return false
  elseif part == "you" then
    return slot == you
  elseif part == "allies" then
    return slot ~= you and players.allied(slot, you)
  end
  return slot ~= you and not players.allied(slot, you) -- enemies
end

---A function(you, them) giving the slots a selector names in ascending order, among the players in
---the game; or nil and the reason the selector can't be read. `them` names a player only where
---`withThem` is set.
function players.selector(value, withThem)
  local list = value
  if type(value) ~= "table" or value.team ~= nil then
    list = { value }
  end
  if #list == 0 then
    return nil, "no players named"
  end
  local parts = {}
  for index, part in ipairs(list) do
    if part == "them" and not withThem then
      return nil, "them is for the when and do of an event with for_each"
    elseif type(part) == "string" and players.COLORS[part] then
      parts[index] = players.COLORS[part]
    elseif type(part) == "string" and ROLES[part] then
      parts[index] = part
    elseif type(part) == "table" and math.tointeger(part.team) ~= nil then
      parts[index] = { team = math.tointeger(part.team) }
    else
      return nil, string.format("'%s' is not a colour, a role or a team", tostring(part))
    end
  end
  return function(you, them)
    local slots = {}
    for slot = 1, players.MAX do
      if players.inGame(slot) then
        for _, part in ipairs(parts) do
          if member(part, slot, you, them) then
            slots[#slots + 1] = slot
            break
          end
        end
      end
    end
    return slots
  end
end

return players
