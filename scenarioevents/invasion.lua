-- An AI's invasion troops join its attack and raid forces. A map's invasion spawns its units as new
-- tribes of the invading slot, without an AI behaviour, and the AI would take them into its defence.
-- Each unit of an AI's invasion leaves its tribe and gets its role through the AI's own routines:
--   1. an attack role whose unit type it has, while the AI's count of that role is below the role's
--      maximum in its AI character;
--   2. else the main attack, when its type is one of AttUnitMain1-4;
--   3. else the raid force.
-- The roles are the units' own fields, kept in saves.

local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local invasion = {}

local MAIN, RAID = 20, 2
-- Attack roles of the AI character: the behaviour, its unit type (or the setting holding it) and
-- the setting holding its maximum. Each role's count is the player's int at ROLE_COUNTS + 4 *
-- (behaviour - 10).
local ROLES = {
  { 10, unit = 30, max = 0x23C },     -- engineers, AttMaxEngineers
  { 11, field = 0x240, max = 0x244 }, -- AttDiggingUnit, AttDiggingUnitMax
  { 12, unit = 73, max = 0x250 },     -- assassins, AttMaxAssassins
  { 13, field = 0x248, max = 0x24C }, -- AttUnit2, AttUnit2Max
  { 14, unit = 29, max = 0x254 },     -- laddermen, AttMaxLaddermen
  { 15, unit = 5, max = 0x258 },      -- tunnelers, AttMaxTunnelers
  { 16, field = 0x25C, max = 0x260 }, -- AttUnitPatrol, AttUnitPatrolMax
  { 17, field = 0x268, max = 0x26C }, -- AttUnitBackup, AttUnitBackupMax
  { 18, field = 0x274, max = 0x278 }, -- AttUnitEngage, AttUnitEngageMax
  { 19, field = 0x27C, max = 0x280 }, -- AttUnitSiegeDef, AttUnitSiegeDefMax
}
local MAIN_UNITS = 0x288 -- AttUnitMain1-4
local FIRST_ROLE = 10

local b = nil
local stopped = false

---The role of a unit of `kind` for the AI with the settings at `settings` and role counts at `counts`.
local function role(kind, settings, counts)
  for _, r in ipairs(ROLES) do
    local count = counts + 4 * (r[1] - FIRST_ROLE)
    if (r.unit or core.readInteger(settings + r.field)) == kind
        and core.readInteger(count) < core.readInteger(settings + r.max) then
      -- counted at once, as the AI's next count of its units counts it
      core.writeInteger(count, core.readInteger(count) + 1)
      return r[1]
    end
  end
  for index = 0, 3 do
    if core.readInteger(settings + MAIN_UNITS + 4 * index) == kind then return MAIN end
  end
  return RAID
end

---Gives the units of the invasion tribe `tribe` to their AI.
local function supply(tribe)
  local ai = b.ai
  local unit = ai.member(ai.tribes, tribe, 0)
  if unit <= 0 then return end
  local slot = core.readSmallInteger(ai.units + unit * game.UNIT_SIZE + game.UNIT_OWNER)
  if slot < 1 or slot > players.MAX then return end
  local character = players.read(slot, game.AI_TYPE)
  if character <= 0 then return end
  local settings = ai.state + (character - 1) * game.AI_SETTINGS_SIZE
  local counts = b.players + slot * game.PLAYER_SIZE + game.ROLE_COUNTS
  while unit > 0 do
    local kind = core.readSmallInteger(ai.units + unit * game.UNIT_SIZE + game.UNIT_TYPE)
    ai.remove(ai.tribes, unit, tribe)
    local behaviour = role(kind, settings, counts)
    if behaviour == RAID then
      ai.raid(ai.state, unit)
    else
      ai.add(ai.state, unit, behaviour)
    end
    unit = ai.member(ai.tribes, tribe, 0)
  end
end

---The game code reports a spawned batch of an invasion: eax its tribe.
function invasion.supply(registers)
  if not stopped then
    local ok, err = pcall(supply, registers.EAX)
    if not ok then
      stopped = true
      log(ERROR, "Invasion troops for the AI stopped after an error.")
      log(WARNING, tostring(err))
    end
  end
  return registers
end

function invasion.bind(bindings)
  b = bindings
end

return invasion
