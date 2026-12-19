-- The rules of the running game and their state. A game started from a map asks the mission rules
-- provider once, on its first game day, with the kind of game ("scenario": single-player scenario,
-- "skirmish"); the answer is kept in the game's saves (state.json in this
-- module's section of the save), so a loaded save and a replay keep their rules. The saves also keep
-- the killers of a skirmish's lords. A save taken in play before the first day keeps the provider's
-- answer, which that day then commits.
--
-- Rules: { "win": rule, "lose": rule, "map_events": true or { "fair": { "players": selector,
-- "months": n } }, "events": [ event ],
-- "pillage": pillage rule, "conquest": conquest rule, "teams": { colour: team } },
-- each rule { "when": condition, "players": selector }. `players` of a win are those who win, of a
-- lose those who lose (default "you"). When a rule holds, the game ends through the game's own end:
-- a lose that holds wins over a win on the same day. `map_events` true or an object runs the map's
-- own events in a skirmish; their Win and Lose end it for you, and a loss on the same day wins over
-- any win. With `fair`, the players it names get a Traveling Fair's popularity from the day its
-- performers arrive, for `months` months or for the rest of the game.
--
-- An event { "id", "for_each": selector, "when": condition, "do": [ action ], "every", "times",
-- "lasts" } runs its actions on a day its condition holds and a visit is due: once, or `times`
-- times (default "forever" with `every`) `every` months apart. With `for_each` it is checked for each
-- player the selector names, as them, and counts its visits per player. An action
-- { name: { "players": selector } } acts for them under for_each, otherwise for you: `take`
-- { "goods": { name: amount } } takes those goods from them, at most what they have; `say`
-- { "text": "..." } shows the text in the game's message line, for them on this computer. An
-- action with a lasting effect gives its players that effect for `lasts` months (or the action's
-- own length): it ends on the first day of the month `lasts` months after the visit.
--
-- `pillage` pays players for the enemy structures they destroy (pillage.lua). `conquest` gives players
-- the castles of the enemy lords they kill in a skirmish (conquest.lua); while it limits buildings,
-- the game's days are checked. `teams` puts the
-- players of its colours on its teams (0-8, 0 for none) on the first day, before the lords are out; saves keep
-- the game's teams.

local conditions = require("scenarioevents.conditions")
local conquest = require("scenarioevents.conquest")
local game = require("scenarioevents.game")
local invasion = require("scenarioevents.invasion")
local pillage = require("scenarioevents.pillage")
local players = require("scenarioevents.players")

local session = {}

local STATE_FILE = "state.json"
local STATE_VERSION = 2
local SYNC_SINGLE_PLAYER = 0
local SYNC_SKIRMISH = 99
local EDITOR_MODES = { [1] = true, [6] = true } -- game modes in which scenarioEvents runs no events
local FAIR_KEPT = 2 -- the performers write 1; 2 is a kept Fair
local LARGEST = 0x7FFFFFFF -- every, times and lasts
local FOREVER = "forever"  -- times
local GAME = "game"        -- lasts, and a deadline that never ends
local WORLD = "world"      -- the progress key of an event without for_each

local b = nil       -- game bindings
local flags = nil   -- { active, asking, events, opened, ended, words, fairKept, fairSeen, killers }:
                    -- what the game code reads
local provider = nil
local gateInstalled = false -- the map's events can be let into a skirmish
local state = nil   -- { version, decided, pending, rules, start, ended, fair = { since, slots },
                    -- fairSeen, fairHere,
                    -- events = { [id] = { [slot or WORLD] = { visits, due, done } } },
                    -- deadlines = { [id] = { [effect] = { [slot or WORLD] = month or GAME } } }, carry,
                    -- conquests, conquered }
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

---Reports a part of a condition that can't be read.
local function report(where, problem)
  reportOnce(string.format("%s: %s; it never holds", where, problem))
end

local function compileRule(rule, name)
  if rule == nil then return nil end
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
    if key ~= "fair" and key ~= "invasions" then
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

---`map_events.invasions` as { [side] = selector }, or nil.
local function compileInvasions(events)
  local invasions = type(events) == "table" and events.invasions
  if not invasions then return nil end
  if type(invasions) ~= "table" then
    reportOnce("map_events.invasions: an object with crusader and arabian is needed; ignored")
    return nil
  end
  local owners = {}
  for key, value in pairs(invasions) do
    local side = invasion.SIDES[key]
    local selector, reason = players.selector(value)
    if side == nil then
      reportOnce(string.format("map_events.invasions.%s is not a side; ignored", tostring(key)))
    elseif selector == nil then
      reportOnce(string.format("map_events.invasions.%s: %s; ignored", key, reason))
    else
      owners[side] = selector
    end
  end
  return next(owners) and owners or nil
end

---`take`'s goods ({ name: amount }) as a function(slot) taking them, at most what the player has;
---or nil.
local function compileTake(params, where)
  local goods = {}
  for name, amount in pairs(type(params.goods) == "table" and params.goods or {}) do
    local index = conditions.GOODS[name]
    local number = type(amount) == "number" and math.tointeger(amount) or nil
    if index == nil or number == nil or number < 1 then
      reportOnce(string.format("%s.goods.%s: a good and a whole number from 1 are needed; ignored", where,
        tostring(name)))
    else
      goods[index] = number
    end
  end
  if next(goods) == nil then
    reportOnce(where .. ".goods: no goods to take; ignored")
    return nil
  end
  return function(slot)
    for index, amount in pairs(goods) do
      local held = players.read(slot, conditions.RESOURCES + index * 4)
      if held > 0 then b.take(slot, index, math.min(held, amount)) end
    end
  end
end

---`say`'s text as a function(slot) showing it in the message line when the slot is the local
---player's; or nil.
local function compileSay(params, where)
  local text = params.text
  if type(text) ~= "string" or text == "" then
    reportOnce(where .. ".text: a text is needed; ignored")
    return nil
  end
  return function(slot)
    if slot == players.localSlot() then b.say(text) end
  end
end

-- The actions of events. `effect` names the lasting effect an action gives its players, `lasts` is
-- its length when the event has none; an action without one runs once per visit through `compile`
-- (params, where), which reads its `fields`. `on` tells whether its game code is installed, `off`
-- is the warning when it isn't.
local ACTIONS = {
  fair = { effect = "fair", lasts = GAME, on = function() return b.fairInstalled end,
    off = "the lasting Traveling Fair is off" },
  take = { fields = { goods = true }, compile = compileTake, on = function() return b.take ~= nil end,
    off = "taking goods is off" },
  say = { fields = { text = true }, compile = compileSay, on = function() return b.say ~= nil end,
    off = "messages are off" },
}

local EVENT_FIELDS = { id = true, for_each = true, when = true, ["do"] = true, every = true,
  times = true, lasts = true }

---`value` when it is a whole number from 1 to LARGEST or `word`, else nil.
local function bounded(value, word)
  if value == word and word ~= nil then return value end
  local number = type(value) == "number" and math.tointeger(value) or nil
  return number and number >= 1 and number <= LARGEST and number or nil
end

---An action as { effect, lasts, run, players = selector }, or nil; and its definition when it has one.
local function compileAction(item, where, withThem)
  local name, params = nil, nil
  if type(item) == "table" then
    name, params = next(item)
    if next(item, name) ~= nil then name = nil end
  end
  local action = type(name) == "string" and ACTIONS[name] or nil
  if action == nil then
    reportOnce(where .. ": an action is an object with one key, a known action; ignored")
    return nil
  end
  where = where .. "." .. name
  if type(params) ~= "table" then
    reportOnce(where .. ": needs an object; ignored")
    return nil, action
  end
  for key in pairs(params) do
    if key ~= "players" and not (action.fields and action.fields[key]) then
      reportOnce(string.format("%s.%s is not an action field; ignored", where, tostring(key)))
    end
  end
  local selector, reason = players.selector(params.players == nil and (withThem and "them" or "you")
    or params.players, withThem)
  if selector == nil then
    reportOnce(where .. ".players: " .. reason .. "; ignored")
    return nil, action
  elseif not action.on() then
    reportOnce(where .. ": " .. action.off)
    return nil, action
  end
  local run = action.compile and action.compile(params, where)
  if action.compile and run == nil then return nil, action end
  return { effect = action.effect, lasts = action.lasts, run = run, players = selector }, action
end

---An event as { id, forEach, test, actions, every, times, lasts }, or nil.
local function compileEvent(event, ids)
  if type(event) ~= "table" or type(event.id) ~= "string" or event.id == "" then
    reportOnce("events: an event needs an id; ignored")
    return nil
  end
  local name = "events." .. event.id
  if ids[event.id] then
    reportOnce(name .. ": the id is used twice; the later event is ignored")
    return nil
  end
  ids[event.id] = true
  for key in pairs(event) do
    if not EVENT_FIELDS[key] then
      reportOnce(string.format("%s.%s is not an event field; ignored", name, tostring(key)))
    end
  end
  local forEach, reason = nil, nil
  if event.for_each ~= nil then
    forEach, reason = players.selector(event.for_each)
    if forEach == nil then
      reportOnce(name .. ".for_each: " .. reason .. "; the event is ignored")
      return nil
    end
  end
  local every, times, lasts = bounded(event.every), bounded(event.times, FOREVER), bounded(event.lasts, GAME)
  if (event.every ~= nil and every == nil) or (event.times ~= nil and times == nil)
      or (event.lasts ~= nil and lasts == nil) then
    reportOnce(name .. ": every, times and lasts are whole numbers from 1 to 2147483647 (times"
      .. " also \"forever\", lasts also \"game\"); the event is ignored")
    return nil
  end
  if every == nil and times ~= nil and times ~= 1 then
    reportOnce(name .. ".times: more than one visit needs every; it runs once")
    times = 1
  end
  if type(event["do"]) ~= "table" or #event["do"] == 0 then
    reportOnce(name .. ".do: a list of actions is needed; the event is ignored")
    return nil
  end
  local withThem = forEach ~= nil
  local actions, lasting = {}, false
  for index, item in ipairs(event["do"]) do
    local action, definition = compileAction(item, string.format("%s.do[%d]", name, index), withThem)
    actions[#actions + 1] = action
    lasting = lasting or (definition ~= nil and definition.effect ~= nil)
  end
  if lasts ~= nil and not lasting then
    reportOnce(name .. ".lasts: no action of the event lasts; ignored")
    lasts = nil
  end
  return { id = event.id, forEach = forEach, actions = actions, every = every,
    times = times or (every and FOREVER or 1), lasts = lasts,
    test = conditions.compile(event.when, name .. ".when", report, withThem) }
end

local function compileEvents(events)
  if events == nil then return nil end
  if type(events) ~= "table" then
    reportOnce("events: a list of events is needed; ignored")
    return nil
  end
  local result, ids = {}, {}
  for _, event in ipairs(events) do
    result[#result + 1] = compileEvent(event, ids)
  end
  return #result > 0 and result or nil
end

local function compileRules(rules)
  if type(rules) ~= "table" then return nil end
  local events = rules.map_events
  if events ~= nil and type(events) ~= "boolean" and type(events) ~= "table" then
    reportOnce("map_events is not true, false or an object; the map's events don't run in skirmish")
  end
  local result = { win = compileRule(rules.win, "win"), lose = compileRule(rules.lose, "lose"),
    fair = compileFair(events), events = compileEvents(rules.events) }
  return (result.win or result.lose or result.fair or result.events) and result or nil
end

---Sets the pillage rule of `rules`, with the carry `saved` of a loaded save.
local function setPillage(rules, saved)
  local rule = type(rules) == "table" and rules.pillage or nil
  state.carry = pillage.set(rule, saved, function(where, problem)
    reportOnce(string.format("%s: %s; ignored", where, problem))
  end)
end

---Sets the conquest rule of `rules`, with the counts `saved` and the limits `savedLimits` of a loaded
---save.
local function setConquest(rules, saved, savedLimits)
  local rule = type(rules) == "table" and rules.conquest or nil
  state.conquests, state.conquered = conquest.set(rule, saved, savedLimits, function(where, problem)
    reportOnce(string.format("%s: %s; ignored", where, problem))
  end)
end

---Puts the players of `rules.teams` ({ colour: team 0-8 }) on their teams.
local function setTeams(rules)
  local teams = type(rules) == "table" and rules.teams or nil
  if teams == nil then return end
  if type(teams) ~= "table" then
    reportOnce("teams: an object of colours and teams is needed; ignored")
    return
  end
  for colour, team in pairs(teams) do
    local slot = players.COLORS[colour]
    local number = type(team) == "number" and math.tointeger(team) or nil
    if slot == nil or number == nil or number < 0 or number > players.MAX then
      reportOnce(string.format("teams.%s: a colour and a team 0-8 are needed; ignored", tostring(colour)))
    else
      core.writeInteger(b.mapAndTime + game.TEAMS + slot * 4, number)
    end
  end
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
  invasion.setOwners(on and compileInvasions(events) or nil)
end

---The slots whose performers set their Fair's field since the bytes were last cleared.
local function seenSlots()
  local slots = {}
  for slot = 1, players.MAX do
    if core.readByte(flags.fairSeen + slot - 1) ~= 0 then slots[#slots + 1] = slot end
  end
  return slots
end

---Sets the Fair's seen bytes of the slots in the list `slots`, and clears the others.
local function setSeen(slots)
  local seen = {}
  for _, slot in ipairs(slots or {}) do seen[math.tointeger(slot) or 0] = true end
  for slot = 1, players.MAX do
    core.writeByte(flags.fairSeen + slot - 1, seen[slot] and 1 or 0)
  end
end

---The slots credited with killing the lords of slots 1-8 (0 for none), or nil when there are none.
local function killerList()
  local list, any = {}, false
  for slot = 1, players.MAX do
    list[slot] = core.readInteger(flags.killers + slot * 4)
    any = any or list[slot] ~= 0
  end
  return any and list or nil
end

---Sets the killers of the lords of slots 1-8 from the list `list` (nil for none).
local function setKillers(list)
  for slot = 0, players.MAX do
    core.writeInteger(flags.killers + slot * 4, list and math.tointeger(list[slot]) or 0)
  end
end

---Gives the slots in the set `kept` a kept Fair from the next tick on.
local function setFair(kept)
  for slot = 1, players.MAX do
    core.writeInteger(flags.fairKept + (slot - 1) * 4, kept[slot] and FAIR_KEPT or 0)
  end
end

-- The writers of lasting effects: each gets the set of players (slots, or WORLD) with an open
-- deadline of its effect. The Fair's also keeps it for the players of map_events.fair.
local EFFECTS = {
  fair = function(kept)
    for _, slot in ipairs(state.fair and state.fair.slots or {}) do kept[slot] = true end
    setFair(kept)
  end,
}

local function writeEffects()
  for effect, write in pairs(EFFECTS) do
    local kept = {}
    for _, effects in pairs(state.deadlines or {}) do
      for key in pairs(effects[effect] or {}) do
        kept[tonumber(key) or key] = true
      end
    end
    write(kept)
  end
end

---Drops the deadlines that end by month `now`.
local function endDeadlines(now)
  for id, effects in pairs(state.deadlines or {}) do
    for effect, ends in pairs(effects) do
      for key, month in pairs(ends) do
        if month ~= GAME and now >= month then ends[key] = nil end
      end
      if next(ends) == nil then effects[effect] = nil end
    end
    if next(effects) == nil then state.deadlines[id] = nil end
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
  setFair({})
  setSeen(nil)
  setKillers(nil)
  setActive(true)
  setAsking(true)
  setEvents(nil)
  setPillage(nil)
  setConquest(nil)
end

---A loaded save's state (decoded state.json), or nil for none.
function session.restore(saved)
  if type(saved) ~= "table" or (saved.version ~= 1 and saved.version ~= STATE_VERSION)
      or type(saved.decided) ~= "boolean" then
    if saved ~= nil then
      log(WARNING, "the save's scenario events state can't be read; the game's rules are read again")
    end
    session.reset()
    return
  end
  state = saved
  state.version = STATE_VERSION
  if type(state.fair) ~= "table" or type(state.fair.since) ~= "number"
      or type(state.fair.slots) ~= "table" then
    state.fair = nil
  end
  for _, key in ipairs({ "events", "deadlines", "fairHere" }) do
    if state[key] ~= nil and type(state[key]) ~= "table" then
      log(WARNING, "the save's scenario events " .. key .. " can't be read; they start again")
      state[key] = nil
    end
  end
  compiled = state.decided and compileRules(state.rules) or nil
  placed = false
  clearEnd()
  writeEffects()
  setSeen(type(state.fairSeen) == "table" and state.fairSeen or nil)
  state.fairSeen = nil
  setKillers(type(state.killers) == "table" and state.killers or nil)
  state.killers = nil
  setAsking(not state.decided)
  setEvents(state.decided and state.rules or nil)
  setPillage(state.decided and state.rules or nil, saved.carry)
  setConquest(state.decided and state.rules or nil, saved.conquests, saved.conquered)
  setActive(not state.decided or (not state.ended and (compiled ~= nil or conquest.limited())))
end

---The provider's rules for a game of `syncMode`, or nil; false when the provider failed.
local function ask(syncMode)
  if provider == nil then return nil end
  local ok, result = pcall(provider, syncMode == SYNC_SINGLE_PLAYER and "scenario" or "skirmish")
  if not ok then
    log(ERROR, "The mission rules could not be read.")
    log(WARNING, tostring(result))
    return false
  end
  return type(result) == "table" and result or nil
end

---The sync mode when the game is played in a single-player scenario or a skirmish, outside the
---editor; else nil.
local function playing()
  if b.gameMode == nil or EDITOR_MODES[core.readInteger(b.gameMode)] then return nil end
  local syncMode = core.readInteger(b.syncMode)
  return (syncMode == SYNC_SINGLE_PLAYER or syncMode == SYNC_SKIRMISH) and syncMode or nil
end

---The text of state.json, or nil when there is nothing to keep. Before the first day, in play, it
---holds the provider's answer for that day to commit; state stays as it is.
function session.saved()
  if state == nil then return nil end
  if state.decided then
    if state.rules == nil then
      return json:encode({ version = STATE_VERSION, decided = true, killers = killerList() })
    end
    local seen = seenSlots()
    state.fairSeen = #seen > 0 and seen or nil
    state.killers = killerList()
    local text = json:encode(state)
    state.fairSeen, state.killers = nil, nil
    return text
  end
  if state.pending then return json:encode(state) end
  local syncMode = playing()
  if syncMode == nil then return nil end
  local rules = ask(syncMode)
  if rules == false then return nil end
  return json:encode({ version = STATE_VERSION, decided = false, pending = true, rules = rules })
end

local function decide(syncMode)
  local rules = state.rules
  if not state.pending then
    rules = ask(syncMode) or nil
  end
  state.decided, state.pending, state.rules, state.start = true, nil, rules, currentMonths()
  compiled = compileRules(state.rules)
  setAsking(false)
  setEvents(state.rules)
  setPillage(state.rules)
  setConquest(state.rules)
  setTeams(state.rules)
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

---The Fair's performers since the last day: sets ctx.arrived to the set of slots they came for today
---and tells whether they were there for any slot.
local function fairDay(ctx)
  local seen, here, arrived = seenSlots(), {}, {}
  for _, slot in ipairs(state.fairHere or {}) do here[slot] = true end
  for _, slot in ipairs(seen) do
    if not here[slot] then arrived[slot] = true end
  end
  setSeen(nil)
  state.fairHere = #seen > 0 and seen or nil
  ctx.arrived = arrived
  return #seen > 0
end

---Keeps the Fair's popularity for the players `fair` names, from the day a Traveling Fair's
---performers are first `seen` while none is kept, for `fair.months` months or for the rest of the
---game. `now` is the current month.
local function keepFair(fair, you, now, seen)
  local kept = state.fair
  if kept ~= nil and fair.months ~= nil and now >= kept.since + fair.months then
    kept = nil
  end
  if seen then
    kept = kept or { since = now }
  end
  if kept ~= nil then kept.slots = fair.players(you) end
  state.fair = kept
end

---Gives `action`'s players its effect until the visit's deadline; a later deadline already given
---stays.
local function grant(event, action, ctx)
  local lasts = event.lasts or action.lasts
  local deadline = lasts == GAME and GAME or ctx.months + lasts
  state.deadlines = state.deadlines or {}
  local effects = state.deadlines[event.id] or {}
  state.deadlines[event.id] = effects
  local ends = effects[action.effect] or {}
  effects[action.effect] = ends
  for _, slot in ipairs(action.players(ctx.you, ctx.them)) do
    local key = tostring(slot)
    local month = ends[key]
    if month ~= GAME and (deadline == GAME or month == nil or deadline > month) then
      ends[key] = deadline
    end
  end
end

---Runs the events whose visit is due and whose condition holds: in their order, each for its players
---in ascending order.
local function runEvents(events, ctx)
  for _, event in ipairs(events) do
    for _, slot in ipairs(event.forEach and event.forEach(ctx.you) or { WORLD }) do
      local key = tostring(slot)
      local progress = state.events and state.events[event.id]
      local visit = progress and progress[key] or { visits = 0 }
      ctx.them = slot ~= WORLD and slot or nil
      if not visit.done and (visit.due == nil or ctx.months >= visit.due) and event.test(ctx) then
        visit.visits = visit.visits + 1
        if event.times ~= FOREVER and visit.visits >= event.times then
          visit.done, visit.due = true, nil
        else
          visit.due = ctx.months + event.every
        end
        state.events = state.events or {}
        state.events[event.id] = progress or {}
        state.events[event.id][key] = visit
        for _, action in ipairs(event.actions) do
          if action.run then
            for _, target in ipairs(action.players(ctx.you, ctx.them)) do action.run(target) end
          else
            grant(event, action, ctx)
          end
        end
      end
    end
  end
  ctx.them = nil
end

---Checks the rules; `native` is the local player's end state that the map's own Win (1) or Lose (2)
---set in a skirmish this tick, or nil.
local function check(native)
  local syncMode = core.readInteger(b.syncMode)
  if not state.decided then decide(syncMode) end
  conquest.update()
  if state.ended or (compiled == nil and native == nil) then
    setActive(not state.ended and conquest.limited())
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
  -- lord, and no rule or event is checked.
  if not placed then
    for slot = 1, players.MAX do
      placed = placed or players.inGame(slot)
    end
    if not placed and native == nil then return end
  end
  local months = currentMonths()
  local ctx = { you = you, months = months, start = state.start or months }
  local fair = placed and compiled and compiled.fair
  local events = placed and compiled and compiled.events
  local seen = placed and compiled ~= nil and fairDay(ctx)
  if fair then keepFair(fair, you, months, seen) end
  if events then runEvents(events, ctx) end
  if fair or events then
    endDeadlines(ctx.months)
    writeEffects()
  end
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

---Whether `condition` holds now for the local player; nil when the players can't be read. `where`
---names it in the log.
function session.holds(condition, where)
  local you = b and players.localSlot()
  if you == nil then return nil end
  local months = currentMonths()
  local test = conditions.compile(condition, where, report)
  return test({ you = you, months = months, start = state and state.start or months })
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
