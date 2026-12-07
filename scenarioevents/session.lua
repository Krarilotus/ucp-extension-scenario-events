-- The rules of the running game and their state. A game started from a map asks the mission rules
-- provider once, on its first game day, with the kind of game ("scenario": single-player scenario,
-- "skirmish"); the answer is kept in the game's saves (state.json in this
-- module's section of the save), so a loaded save and a replay keep their rules.
--
-- Rules: { "win": rule, "lose": rule }, each { "when": condition, "players": selector }. `players`
-- of a win are those who win, of a lose those who lose (default "you"). When a rule holds, the game
-- ends through the game's own end: a lose that holds wins over a win on the same day.

local conditions = require("scenarioevents.conditions")
local game = require("scenarioevents.game")
local players = require("scenarioevents.players")

local session = {}

local STATE_FILE = "state.json"
local STATE_VERSION = 1
local SYNC_SINGLE_PLAYER = 0
local SYNC_SKIRMISH = 99

local b = nil       -- game bindings
local flags = nil   -- { active, ended, words }: the bytes and winner words the game code reads
local provider = nil
local state = nil   -- { version, decided, rules, start, ended }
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

local function compileRules(rules)
  if type(rules) ~= "table" then return nil end
  local result = { win = compileRule(rules.win, "win"), lose = compileRule(rules.lose, "lose") }
  return (result.win or result.lose) and result or nil
end

local function setActive(on)
  core.writeByte(flags.active, on and 1 or 0)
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
  setActive(true)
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
  compiled = state.decided and compileRules(state.rules) or nil
  placed = false
  clearEnd()
  setActive(not state.decided or (compiled ~= nil and not state.ended))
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

local function check()
  local syncMode = core.readInteger(b.syncMode)
  if not state.decided then decide(syncMode) end
  if compiled == nil or state.ended then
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
    if not placed then return end
  end
  local ctx = { you = you, months = currentMonths(), start = state.start or currentMonths() }
  local lose, win = compiled.lose, compiled.win
  local winners
  if lose ~= nil and lose.test(ctx) then
    local losers = {}
    for _, slot in ipairs(lose.players(you)) do losers[slot] = true end
    winners = {}
    for slot = 1, players.MAX do
      if players.inGame(slot) and not losers[slot] then winners[#winners + 1] = slot end
    end
  elseif win ~= nil and win.test(ctx) then
    winners = win.players(you)
  else
    return
  end
  if finish(winners, syncMode) then
    state.ended = true
    setActive(false)
  end
end

---Runs at the start of each game day while the game has open rules.
function session.daily()
  local ok, err = pcall(check)
  if not ok then
    setActive(false)
    log(ERROR, "Scenario rules stopped after an error.")
    log(WARNING, tostring(err))
  end
end

function session.setProvider(fn)
  if provider ~= nil then error("a mission rules provider is registered already", 2) end
  provider = fn
end

function session.bind(bindings, gameFlags)
  b, flags = bindings, gameFlags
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
