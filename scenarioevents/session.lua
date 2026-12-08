-- The rules of the running game and their state. A game started from a map asks the mission rules
-- provider once, on its first game day, with the kind of game ("scenario": single-player scenario,
-- "skirmish"); the answer is kept in the game's saves (state.json in this
-- module's section of the save), so a loaded save and a replay keep their rules.
--
-- Rules: { "win": rule, "lose": rule, "map_events": true or { "fair": { "players": selector,
-- "months": n } } },
-- each rule { "when": condition, "players": selector }. `players` of a win are those who win, of a
-- lose those who lose (default "you"). When a rule holds, the game ends through the game's own end:
-- a lose that holds wins over a win on the same day. `map_events` true or an object runs the map's
-- own events in a skirmish; their Win and Lose end it for you, and a loss on the same day wins over
-- any win. With `fair`, the players it names get a Traveling Fair's popularity from the day its
-- performers arrive, for `months` months or for the rest of the game.

local conditions = require("scenarioevents.conditions")
local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local session = {}

local STATE_FILE = "state.json"
local STATE_VERSION = 1
local SYNC_SINGLE_PLAYER = 0
local SYNC_SKIRMISH = 99
local FAIR_KEPT = 2 -- the performers write 1; 2 is a kept Fair

local b = nil       -- game bindings
local flags = nil   -- { active, asking, events, opened, ended, words, fairKept, fairSeen }: what
                    -- the game code reads
local provider = nil
local gateInstalled = false -- the map's events can be let into a skirmish
local state = nil   -- { version, decided, rules, start, ended, fair = { since, slots } }
local compiled = nil
local placed = false -- the keeps have sent out their lords
local reported = {}

local function reportOnce(text)
  if not reported[text] then
    reported[text] = true
    log(WARNING, text)
  end
end

local function currentMonths()
  return core.readInteger(b.mapAndTime + game.YEAR) * 12 + core.readInteger(b.mapAndTime + game.MONTH)
end

local function compileRule(rule, name)
  if rule == nil then return nil end
  local function report(where, problem)
    reportOnce(string.format("%s: %s; it never holds", where, problem))
  end
  if type(rule) ~= "table" then
    report(name, "a rule is an object with when and players")
    return nil
  end
  for key in pairs(rule) do
    if key ~= "when" and key ~= "players" then
      reportOnce(string.format("%s.%s is not a rule field; ignored", name, tostring(key)))
    end
  end
  local selector, reason = players.selector(rule.players == nil and "you" or rule.players)
  if selector == nil then
    report(name .. ".players", reason)
    return nil
  end
  return { test = conditions.compile(rule.when, name .. ".when", report), players = selector }
end

---`map_events.fair` as { players = selector, months = n or nil }, or nil.
local function compileFair(events)
  if type(events) ~= "table" then return nil end
  for key in pairs(events) do
    if key ~= "fair" then
      reportOnce(string.format("map_events.%s is not a map events field; ignored", tostring(key)))
    end
  end
  local fair = events.fair
  if fair == nil then return nil end
  if type(fair) ~= "table" then
    reportOnce("map_events.fair: an object with players is needed; ignored")
    return nil
  end
  for key in pairs(fair) do
    if key ~= "players" and key ~= "months" then
      reportOnce(string.format("map_events.fair.%s is not a fair field; ignored", tostring(key)))
    end
  end
  local months = fair.months
  if months ~= nil and (type(months) ~= "number" or math.tointeger(months) == nil or months < 1) then
    reportOnce("map_events.fair.months: a whole number from 1 is needed; ignored")
    months = nil
  end
  local selector, reason = players.selector(fair.players)
  if selector == nil then
    reportOnce("map_events.fair.players: " .. reason .. "; ignored")
    return nil
  elseif not b.fairInstalled then
    reportOnce("map_events.fair: the lasting Traveling Fair is off")
    return nil
  end
  return { players = selector, months = months and math.tointeger(months) }
end

local function compileRules(rules)
  if type(rules) ~= "table" then return nil end
  local events = rules.map_events
  if events ~= nil and type(events) ~= "boolean" and type(events) ~= "table" then
    reportOnce("map_events is not true, false or an object; the map's events don't run in skirmish")
  end
  local result = { win = compileRule(rules.win, "win"), lose = compileRule(rules.lose, "lose"),
    fair = compileFair(events) }
  return (result.win or result.lose or result.fair) and result or nil
end

local function setActive(on)
  core.writeByte(flags.active, on and 1 or 0)
end

local function setAsking(on)
  core.writeByte(flags.asking, on and 1 or 0)
end

---Lets the map's own events run in this skirmish when `rules` ask for them.
local function setEvents(rules)
  local events = type(rules) == "table" and rules.map_events
  local on = gateInstalled and (events == true or type(events) == "table")
  core.writeByte(flags.events, on and 1 or 0)
end

---Gives the slots in `slots` (or none) a kept Fair from the next tick on.
local function setFair(slots)
  local kept = {}
  for _, slot in ipairs(slots or {}) do kept[slot] = true end
  for slot = 1, players.MAX do
    core.writeInteger(flags.fairKept + (slot - 1) * 4, kept[slot] and FAIR_KEPT or 0)
  end
end

local function clearEnd()
  core.writeByte(flags.ended, 0)
  for slot = 1, players.MAX do
    core.writeSmallInteger(flags.words + (slot - 1) * 2, 0)
  end
end

---A game started from a map: its rules come on its first day.
function session.reset()
  state = { version = STATE_VERSION, decided = false }
  compiled = nil
  placed = false
  clearEnd()
  setFair(nil)
  core.writeByte(flags.fairSeen, 0)
  setActive(true)
  setAsking(true)
  setEvents(nil)
end

---A loaded save's state (decoded state.json), or nil for none.
function session.restore(saved)
  if type(saved) ~= "table" or saved.version ~= STATE_VERSION or type(saved.decided) ~= "boolean" then
    if saved ~= nil then
      log(WARNING, "the save's scenario events state can't be read; the game's rules are read again")
    end
    session.reset()
    return
  end
  state = saved
  if type(state.fair) ~= "table" or type(state.fair.since) ~= "number"
      or type(state.fair.slots) ~= "table" then
    state.fair = nil
  end
  compiled = state.decided and compileRules(state.rules) or nil
  placed = false
  clearEnd()
  setFair(state.fair and state.fair.slots)
  core.writeByte(flags.fairSeen, 0)
  setActive(not state.decided or (compiled ~= nil and not state.ended))
  setAsking(not state.decided)
  setEvents(state.decided and state.rules or nil)
end

---The text of state.json, or nil when the game has no rules to keep.
function session.saved()
  if state == nil or not state.decided or state.rules == nil then return nil end
  return json:encode(state)
end

local function decide(syncMode)
  local rules = nil
  if provider ~= nil then
    local ok, result = pcall(provider, syncMode == SYNC_SINGLE_PLAYER and "scenario" or "skirmish")
    if ok then
      rules = result
    else
      log(ERROR, "The mission rules could not be read.")
      log(WARNING, tostring(result))
    end
  end
  state.decided, state.rules, state.start = true, type(rules) == "table" and rules or nil, currentMonths()
  compiled = compileRules(state.rules)
  setAsking(false)
  setEvents(state.rules)
end

---Ends the game with `winners` (slots) winning, through the game's own end of `syncMode`.
local function finish(winners, syncMode)
  if syncMode == SYNC_SKIRMISH and (not b.winnersInstalled or core.readInteger(b.gameOver) ~= 0) then
    if not b.winnersInstalled then reportOnce("a rule holds, and custom win and lose in skirmish is off") end
    return false
  end
  if syncMode == SYNC_SINGLE_PLAYER and not b.endStateInstalled then
    reportOnce("a rule holds, and custom win and lose in scenarios is off")
    return false
  end
  local won = {}
  for _, slot in ipairs(winners) do won[slot] = true end
  for slot = 1, players.MAX do
    core.writeSmallInteger(flags.words + (slot - 1) * 2, won[slot] and 1 or 0)
  end
  core.writeByte(flags.ended, 1)
  core.writeInteger(b.winNow, 1)
  return true
end

---The players in the game but `losers`.
local function winnersBut(losers)
  local lost = {}
  for _, slot in ipairs(losers) do lost[slot] = true end
  local winners = {}
  for slot = 1, players.MAX do
    if players.inGame(slot) and not lost[slot] then winners[#winners + 1] = slot end
  end
  return winners
end

---Keeps the Fair's popularity for the players `fair` names, from the day a Traveling Fair's
---performers are first seen while none is kept, for `fair.months` months or for the rest of the game.
local function keepFair(fair, you)
  local now = currentMonths()
  local kept = state.fair
  if kept ~= nil and fair.months ~= nil and now >= kept.since + fair.months then
    kept = nil
  end
  if core.readByte(flags.fairSeen) ~= 0 then
    core.writeByte(flags.fairSeen, 0)
    kept = kept or { since = now }
  end
  if kept ~= nil then kept.slots = fair.players(you) end
  state.fair = kept
  setFair(kept and kept.slots)
end

---Checks the rules; `native` is the local player's end state that the map's own Win (1) or Lose (2)
---set in a skirmish this tick, or nil.
local function check(native)
  local syncMode = core.readInteger(b.syncMode)
  if not state.decided then decide(syncMode) end
  if state.ended or (compiled == nil and native == nil) then
    setActive(false)
    return
  end
  local you = players.localSlot()
  if you == nil then
    setActive(false)
    return
  end
  if syncMode == SYNC_SINGLE_PLAYER and players.read(you, game.END_STATE) ~= 0 then
    return
  end
  -- The keeps send out every lord in one pass on the game's second day; until then no player has a
  -- lord, and no rule is checked.
  if not placed then
    for slot = 1, players.MAX do
      placed = placed or players.inGame(slot)
    end
    if not placed and native == nil then return end
  end
  local fair = placed and compiled and compiled.fair
  if fair then keepFair(fair, you) end
  local ctx = { you = you, months = currentMonths(), start = state.start or currentMonths() }
  local lose = placed and compiled and compiled.lose
  local win = placed and compiled and compiled.win
  local winners
  if lose and lose.test(ctx) then
    winners = winnersBut(lose.players(you))
  elseif native == 2 then
    winners = winnersBut({ you })
  elseif win and win.test(ctx) then
    winners = win.players(you)
  elseif native == 1 then
    winners = { you }
  else
    return
  end
  if finish(winners, syncMode) then
    state.ended = true
    setActive(false)
  end
end

local function run(fn)
  local ok, err = pcall(fn)
  if not ok then
    setActive(false)
    setAsking(false)
    log(ERROR, "Scenario rules stopped after an error.")
    log(WARNING, tostring(err))
  end
end

---Runs at the start of each game day while the game has open rules.
function session.daily()
  run(check)
end

---Asks for the rules of a skirmish on its first day, before the map's events.
function session.ask()
  run(function()
    if not state.decided then decide(core.readInteger(b.syncMode)) end
  end)
end

---Runs when the map's own events changed the local player's end state in a skirmish.
function session.ended()
  run(function()
    local you = players.localSlot()
    check(you and players.read(you, game.END_STATE) or nil)
  end)
end

function session.setProvider(fn)
  if provider ~= nil then error("a mission rules provider is registered already", 2) end
  provider = fn
end

---`gate`: the gate to the map's events in skirmish is installed.
function session.bind(bindings, gameFlags, gate)
  b, flags, gateInstalled = bindings, gameFlags, gate
  session.reset()
end

-- Map Extensions section callbacks
session.section = {
  initialize = function()
    session.reset()
  end,
  deserialize = function(_, handle)
    if handle.loadKind == "map" or not handle:exists(STATE_FILE) then
      session.reset()
      return
    end
    local ok, saved = pcall(function() return json:decode(handle:get(STATE_FILE)) end)
    session.restore(ok and saved or false)
  end,
  serialize = function(_, handle)
    local text = session.saved()
    if text ~= nil then handle:put(STATE_FILE, text) end
  end,
  capture = function(_, handle)
    local text = session.saved()
    if text ~= nil then handle:put(STATE_FILE, text) end
  end,
}

return session
