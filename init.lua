local buildings = require("scenarioevents.buildings")
local conquest = require("scenarioevents.conquest")
local game = require("scenarioevents.game")
local invasion = require("scenarioevents.invasion")
local pillage = require("scenarioevents.pillage")
local players = require("scenarioevents.players")
local session = require("scenarioevents.session")

---Runs `install`; on failure logs an ERROR naming `feature` and returns false.
local function apply(feature, install, ...)
  local ok, err = pcall(install, ...)
  if not ok then
    log(ERROR, feature .. " is off.")
    log(WARNING, tostring(err))
  end
  return ok
end

local pictureTables = nil

local function enable(config)
  apply("Building pictures in the editors", function()
    local found = {}
    game.bindPictures(found)
    pictureTables = found.pictures
  end)
  local bindings
  if not apply("Scenario conditions", function()
    bindings = game.bindTick()
    game.checkPlayers(bindings)
  end) then
    return
  end
  local flags = {
    active = core.allocate(1, true),
    asking = core.allocate(1, true),
    events = core.allocate(1, true),
    opened = core.allocate(4, true),
    ended = core.allocate(1, true),
    words = core.allocate(2 * players.MAX, true),
    fairKept = core.allocate(4 * players.MAX, true),
    fairSeen = core.allocate(players.MAX, true),
    pillage = core.allocate(1, true),
    conquest = core.allocate(1, true),
    invasionOwner = core.allocate(4, true),
    killers = core.allocate(4 * (players.MAX + 1), true),
  }
  players.bind(bindings)
  if apply("Lord killers", function()
    game.bindLordDeath(bindings)
    game.installLordDeath(bindings, flags.killers)
  end) then
    bindings.killers = flags.killers
  end
  bindings.fairInstalled = apply("Lasting Traveling Fair", function()
    game.bindFair(bindings)
    game.installFair(bindings, flags.fairKept, flags.fairSeen)
  end)
  local winnersBound = apply("Custom win and lose", game.bindWinners, bindings)
  apply("No game end in the map editor", function()
    if not winnersBound then error("the skirmish end is not found", 0) end
    game.installEditorEnd(bindings)
  end)
  bindings.winnersInstalled = winnersBound and apply("Custom win and lose in skirmish",
    game.installWinners, bindings, flags.ended, flags.words)
  bindings.endStateInstalled = winnersBound and apply("Custom win and lose in scenarios",
    game.installEndState, bindings, flags.ended, flags.words)
  if bindings.endStateInstalled then
    apply("Mission finished screen for custom wins on economic maps", function()
      game.bindQuitDialog(bindings)
      game.installQuitDialog(bindings, flags.ended)
    end)
  end
  local gateBound = apply("Scenario events in skirmish", game.bindGate, bindings)
  local gate = gateBound and config.skirmish_events ~= false and bindings.winnersInstalled
    and apply("Scenario events in skirmish", game.installGate, bindings, flags.events, flags.opened)
  if gate and apply("Map invasions in skirmish", game.bindInvasion, bindings) then
    invasion.bind(bindings, flags.invasionOwner)
    apply("Invasion owners from the rules", game.installInvasionOwner, bindings, flags.events,
      flags.invasionOwner, utils.createLuaFunctionWrapper(invasion.resolve))
    apply("Invasions at their sign post", game.installInvasionSpot, bindings, flags.events)
    apply("Invasion troops in the AI's attack", function()
      game.bindInvasionAI(bindings)
      game.installInvasionSupply(bindings, flags.events,
        utils.createLuaFunctionWrapper(invasion.supply))
    end)
  end
  if gate then
    apply("Map event waves in skirmish", function()
      game.bindWaves(bindings)
      game.installWaves(bindings, flags.events)
    end)
  end
  if apply("Pillage", function()
    game.bindPillage(bindings)
    game.installPillage(bindings, flags.pillage, {
      building = utils.createLuaFunctionWrapper(pillage.building),
      wall = utils.createLuaFunctionWrapper(pillage.wall),
    })
  end) then
    pillage.bind(bindings, flags.pillage)
  end
  if apply("Conquest", function()
    if bindings.killers == nil then error("the lord killers are off", 0) end
    game.bindConquest(bindings)
    game.installConquest(bindings, flags.conquest, utils.createLuaFunctionWrapper(conquest.conquer))
  end) then
    conquest.bind(bindings, flags.conquest)
  end
  apply("Taking goods", game.bindTake, bindings)
  apply("Event messages", game.bindMessage, bindings)
  session.bind(bindings, flags, gate)
  apply("Scenario conditions", function()
    modules["map-extensions"]:registerSection("scenario-events", session.section)
    local function routine(fn)
      return utils.createLuaFunctionWrapper(function(registers)
        fn()
        return registers
      end)
    end
    game.installTick(bindings, flags, {
      daily = routine(session.daily), ask = routine(session.ask), ended = routine(session.ended),
    })
  end)
end

return {
  enable = function(self, config)
    enable(config or {})
  end,
  disable = function(self, config) end,
  ---Registers `provider`, a function(kind) that returns the mission rules ({ win, lose, map_events,
  ---events, pillage, conquest, teams }) of the game that is starting, or nil. It is asked on the first day of a game started
  ---from a map, and by a save before that day; `kind` is "scenario" for a single-player scenario and
  ---"skirmish" for a skirmish. It must not change the game.
  registerMissionRules = function(self, provider)
    if type(provider) ~= "function" then error("registerMissionRules: a function is needed", 2) end
    session.setProvider(provider)
  end,
  ---Players 1-8 now: `lords` those whose lord is alive, `players` those who also still have their
  ---keep; nil when the players can't be read.
  playerFacts = function(self)
    return players.bound() and players.facts() or nil
  end,
  ---The number of living lords, or nil when the players can't be read.
  livingLords = function(self)
    return players.bound() and players.livingLords() or nil
  end,
  ---Whether `condition`, a condition of the rules, holds now for the local player: true or false, or
  ---nil when the players can't be read. A part that can't be read is logged under `where` and never
  ---holds.
  holds = function(self, condition, where)
    return session.holds(condition, where or "condition")
  end,
  ---The problems the game would report for the `pillage` and `conquest` of `rules` (a rules object, as
  ---registerMissionRules gives it), as a list of { where, problem }, empty when there are none. It
  ---reads and changes no game state.
  checkRules = function(self, rules)
    local problems = {}
    local function report(where, problem) problems[#problems + 1] = { where = where, problem = problem } end
    if type(rules) ~= "table" then
      report("rules", "an object is needed")
    else
      pillage.check(rules.pillage, report)
      conquest.check(rules.conquest, report)
    end
    return problems
  end,
  ---The build cost of a pillage structure now, as { wood, stone, iron, pitch, gold } (a wall tile:
  ---half a stone), or nil when the cost table can't be read.
  buildingCost = function(self, name)
    return pillage.cost(name)
  end,
  ---The building names of a map's building availability in the game's order, false for the keeps.
  buildingNames = function(self)
    return buildings
  end,
  ---The addresses of the game's tables the editors read the build menu's pictures from: {
  ---availability, pictures, firstFrames, frameSizes }, or nil when they weren't found.
  buildingPictureTables = function(self)
    return pictureTables
  end,
}, {
  proxy = { ignored = { "playerFacts", "checkRules", "buildingCost", "buildingNames", "buildingPictureTables" } },
}
