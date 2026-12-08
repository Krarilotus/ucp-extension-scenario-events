-- A map's invasions in a skirmish. The rules can name the player who owns each side's invasions
-- (`map_events.invasions`); otherwise the slot is side + 2. An invasion spawns its units as new tribes
-- of that slot, without an AI behaviour, and an AI would take them into its defence. Each unit leaves
-- its tribe; a human's become ordinary troops, an AI's get their role through the AI's own routines:
--   1. an attack role the AI needs now and recruits this unit type for: its attack recruit marks the
--      roles it needs (randomlySelectAttackUnitTypeToRecruit, Crusader 0x4CC070, Extreme 0x4CC2C0)
--      and asks the unit type of each (the call at Crusader 0x4D3DA5, Extreme 0x4D4155);
--   2. else the main attack, when its type is one of AttUnitMain1-4;
--   3. else the raid force.
-- The roles are the units' own fields, kept in saves.

local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local invasion = {}

-- The sides of `map_events.invasions` and their record values
invasion.SIDES = { crusader = 0, arabian = 1 }

local MAIN, RAID = 20, 2
local MAIN_UNITS = 0x288 -- AttUnitMain1-4
-- The attack roles before the main attack in the AI's table of roles it needs; the player's count of
-- each is an int at ROLE_COUNTS, in the table's order.
local ROLES = 10

local b = nil
local slot = nil    -- the dword the game code reads: the owner of the invasion being spawned, or 0
local owners = nil  -- { [side] = selector }
local stopped = false
local warned = {}

---The role of a unit of `kind` for the AI player `owner`, with its settings at `settings` and role
---counts at `counts`.
local function role(kind, owner, settings, counts)
  local ai = b.ai
  ai.needs(ai.state, owner)
  for index = 0, ROLES - 1 do
    local entry = ai.required + 8 * index
    local behaviour = core.readInteger(entry - 4)
    if core.readInteger(entry) ~= 0 and ai.recruitType(owner, behaviour) == kind then
      -- counted at once, so the AI's next look at its needs sees it
      local count = counts + 4 * index
      core.writeInteger(count, core.readInteger(count) + 1)
      return behaviour
    end
  end
  for index = 0, 3 do
    if core.readInteger(settings + MAIN_UNITS + 4 * index) == kind then return MAIN end
  end
  return RAID
end

---Takes the units of the invasion tribe `tribe` out of it, giving an AI's their roles.
local function supply(tribe)
  local ai = b.ai
  local unit = ai.member(ai.tribes, tribe, 0)
  if unit <= 0 then return end
  local owner = core.readSmallInteger(ai.units + unit * game.UNIT_SIZE + game.UNIT_OWNER)
  if owner < 1 or owner > players.MAX then return end
  local character = players.read(owner, game.AI_TYPE)
  local settings = ai.state + (character - 1) * game.AI_SETTINGS_SIZE
  local counts = b.players + owner * game.PLAYER_SIZE + game.ROLE_COUNTS
  while unit > 0 do
    local kind = core.readSmallInteger(ai.units + unit * game.UNIT_SIZE + game.UNIT_TYPE)
    ai.remove(ai.tribes, unit, tribe)
    if character > 0 then
      local behaviour = role(kind, owner, settings, counts)
      if behaviour == RAID then
        ai.raid(ai.state, unit)
      else
        ai.add(ai.state, unit, behaviour)
      end
    end
    unit = ai.member(ai.tribes, tribe, 0)
  end
end

---The owner the rules name for the invasions of `side`, or 0 for side + 2.
local function ownerOf(side)
  local selector = owners and owners[side]
  if selector == nil then return 0 end
  local slots = selector(players.localSlot())
  if #slots == 1 and players.lordAlive(slots[1]) then return slots[1] end
  if not warned[side] then
    warned[side] = true
    for name, value in pairs(invasion.SIDES) do
      if value == side then
        log(WARNING, string.format("map_events.invasions.%s names no single living player; these"
          .. " invasions keep their own owner", name))
      end
    end
  end
  return 0
end

local function guarded(fn, ...)
  if stopped then return end
  local ok, err = pcall(fn, ...)
  if not ok then
    stopped = true
    core.writeInteger(slot, 0)
    log(ERROR, "Invasion owners and troops stopped after an error.")
    log(WARNING, tostring(err))
  end
end

---The game code reports a spawned batch of an invasion: eax its tribe.
function invasion.supply(registers)
  guarded(supply, registers.EAX)
  return registers
end

---The game code gives an invasion's wave its owner: ebp the record.
function invasion.resolve(registers)
  guarded(function()
    core.writeInteger(slot, ownerOf(core.readByte(registers.EBP + b.invasion.side)))
  end)
  return registers
end

---Sets the owners of the invasions: { [side] = selector }, or nil for side + 2.
function invasion.setOwners(map)
  owners = map
end

---`bindings.invasion` and `bindings.ai` are bound; the game code reads the owner from the dword
---`owner`.
function invasion.bind(bindings, owner)
  b, slot = bindings, owner
end

return invasion
