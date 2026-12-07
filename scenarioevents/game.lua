-- Game code bindings. Each AOB matches once in Stronghold Crusader.exe and
-- Stronghold_Crusader_Extreme.exe 1.41; addresses are read from the matched instructions and
-- checked against each other. A missing or unexpected site switches its feature off.

local game = {}

game.PLAYER_SIZE = 0x39F4
-- PlayerData fields
game.END_STATE = 0x2244   -- 0 playing, 1 won, 2 lost
game.LORD_ID = 0x21F8
game.LORD_KILLED_BY = 0x2210
game.CAMPGROUND_ID = 0x1D4
-- MapAndTimeState fields, from its startOfDay
local START_OF_DAY = 0x364
game.MONTH = 0x328         -- 0-11
game.YEAR = 0x32C
game.TEAMS = 0xDBC         -- an int per slot 0-8

-- The game tick: "... / mov ecx, mapState / call scenarioEvents / mov ecx, syncState / call
-- skirmishEnd". Both calls are thiscall without arguments.
local TICK = "C7 05 ? ? ? ? 00 00 00 00 E8 ? ? ? ? B9 ? ? ? ? E8 ? ? ? ? B9 ? ? ? ? E8 ? ? ? ?"
  .. " B9 ? ? ? ? E8 ? ? ? ? B9 ? ? ? ? E8 ? 61 06 00 B9 I(? ? ? ?) E8 ? 96 02 00"
local TICK_CALL = 0x32
local SKIRMISH_END_CALL = 0x3C
-- skirmishEnd's start: "sub esp, 0x68 / push ebx / push esi / mov esi, ecx / xor ebx, ebx /
-- cmp [esi + syncMode], ebx / je return"
local SKIRMISH_END_HEAD = "83 EC 68 53 56 8B F1 33 DB 39 9E I(? ? ? ?) 0F 84"

-- In scenarioEvents, once a day: "cmp [startOfDay], edi / je return / cmp [winNow], edi / je events /
-- imul ecx, ecx, player size / mov [ecx + endState], ebp": with the win flag set, the local
-- player's end state becomes won.
local DAILY = "39 3D I(? ? ? ?) 0F 84 ? ? ? ? 39 3D I(? ? ? ?) 74 27 69 C9 F4 39 00 00 89 A9 I(? ? ? ?)"
local END_STATE_WRITE = 0x1A
local END_STATE_SIZE = 6

-- In skirmishEnd, after "cmp [gameMode], ebx / je return / cmp [gameOver], ebx / jne return": with
-- the win flag set it clears it, sets every slot's end state and clears every winner word, then
-- "mov eax, [localSlot] / push esi / push 0x10 / mov word [eax*2 + winners], si" makes the local
-- slot the winner.
local WIN_FLAG = "39 1D I(? ? ? ?) 74 ? 89 1D ? ? ? ? B9 I(? ? ? ?) B8 I(? ? ? ?) 90 66 89 18"
local WIN_FLAG_GUARDS = { offset = -0x18, aob = "39 1D ? ? ? ? 0F 84 ? ? ? ? 39 1D I(? ? ? ?) 0F 85" }
local WINNER_WRITE = { offset = 0x48, aob = "A1 I(? ? ? ?) 56 6A 10 66 89 34 45 I(? ? ? ?)", write = 8 }
local WINNER_SIZE = 8

-- After a scenario's win: "cmp [mapKind], esi / jge quitDialog / push edi / push 0x1D": an
-- economic or build-only map opens the quit dialog instead of the mission finished screen.
local QUIT_DIALOG = "39 35 ? ? ? ? 7D 0F 57 6A 1D"
local QUIT_DIALOG_SIZE = 8

-- In scenarioEvents' head: "cmp [syncMode], edi / mov ebx, ecx / ... / je events / cmp [gameMode],
-- edi / jne return": outside a single-player scenario only the historical campaign goes on.
local GATE = "39 3D I(? ? ? ?) 8B D9 89 5C 24 1C 89 7C 24 24 89 44 24 60 89 74 24 38 74 1A"
  .. " 39 3D I(? ? ? ?) 0F 85 I(? ? ? ?)"
local GATE_TEST = 0x1A
local GATE_SIZE = 12

-- The single-player defeat check: "imul ecx, ecx, player size / cmp [ecx + campground], 0 / jle
-- lost / cmp [ecx + lord], 0 / jg playing", fields of slot 0.
local PLAYERS = "69 C9 I(? ? ? ?) 83 B9 I(? ? ? ?) 00 7E 09 83 B9 I(? ? ? ?) 00 7F 0C"

-- The tick's reset of the players' per-tick fields, before the units' update: "push ebx / push ebp /
-- push esi / xor esi, esi / push edi / mov [ecx + ...], esi (6 times) / lea edx, [ecx + slot 1] /
-- lea ebp, [esi + 8] / lea ebx, [esi + 1]". Its loop over slots 1-8 (ebp counts down from 8) has
-- "mov [edx + fair], esi": each unit update of a Fair's jugglers and fire eaters sets the field to
-- 1 for their owner again, so the Fair's popularity lasts while they are on the map.
local TICK_RESET = "53 55 56 33 F6 57 89 B1 ? ? ? ? 89 B1 ? ? ? ? 89 B1 ? ? ? ? 89 B1 ? ? ? ?"
  .. " 89 B1 ? ? ? ? 89 B1 ? ? ? ? 8D 91 I(? ? ? ?) 8D 6E 08 8D 5E 01"
local FAIR_RESET = { offset = 0x114, write = 0xC,
  aob = "89 B2 ? ? ? ? 89 B2 ? ? ? ? 89 B2 I(? ? ? ?) 89 9A ? ? ? ? 89 9A ? ? ? ? 89 B2" }
local FAIR_RESET_SIZE = 6
-- The popularity update: "mov eax, [esi + edi + fair] / neg eax / sbb eax, eax / and eax, bonus / add
-- ecx, eax / cmp eax, edx / mov [ebx], ecx / mov [esi + edi + fair + 4], eax": the Fair's popularity
-- while the field is not 0.
local FAIR_READ = "8B 84 3E I(? ? ? ?) F7 D8 1B C0 25 ? ? ? ? 03 C8 3B C2 89 0B 89 84 3E ? ? ? ?"

-- The map's two damage routines, a hit on one tile and the hits around it. Their heads turn a
-- negative attacking slot positive in its stack argument (`attacker` in their bodies). Each `at`
-- entry is an offset from the head and the code there:
--   owner: a wall tile's owner, "(byte [tile + map + owner] & 7) + 1";
--   wall: a wall tile whose height has reached its base is removed, "push tile / mov ecx, ... /
--     call";
--   slots: "mov ebx, [esp + attacker]" on every path to `building`;
--   building: "test ax, ax / jg alive" on the building's new hit points, falling through to its
--     destruction; esi is its record offset (id * record size), and the owner field is captured.
-- The direct routine also hands the building state to the removal of a gatehouse's drawbridge.
local DAMAGE = {
  {
    head = "83 EC 0C 53 55 56 8B 74 24 30 33 ED 33 D2 3B F5 57 8B F9 89 6C 24 14 89 6C 24 10"
      .. " 89 54 24 18 7D ? F7 DE 83 3C B5 ? ? ? ? FF 89 74 24 34",
    attacker = 0x34, tile = "ebx", map = "edi",
    owner = { 0x71, "0F B6 8C 3B I(? ? ? ?) 83 E1 07 83 C1 01" },
    wall = { 0x1DB, "53 B9 ? ? ? ? E8 ? ? ? ? 81 A4 9F 60 51 16 00 FF F4 BE FF" },
    slots = { { 0x3EB, "8B 5C 24 34" }, { 0x3FE, "8B 5C 24 34 8B 44 24 3C 85 C0 74 36" } },
    building = { 0x447, "66 85 C0 0F 8F I(? ? ? ?) 0F BF 86 I(? ? ? ?)" },
    state = { 0x35D, "53 B9 I(? ? ? ?) E8" },
  },
  {
    head = "83 EC 20 8B 44 24 24 53 55 89 44 24 20 8B 44 24 3C 85 C0 8B E9 8B 4C 24 34 56 57"
      .. " 89 4C 24 24 C7 44 24 14 00 00 00 00 7D ? F7 D8 83 3C 85 ? ? ? ? FF 89 44 24 44",
    attacker = 0x44, tile = "esi", map = "ebp",
    owner = { 0xA9, "0F B6 84 2E I(? ? ? ?) 8B 54 24 44 83 E0 07" },
    wall = { 0x17B, "56 B9 ? ? ? ? E8 ? ? ? ? 81 A4 B5 60 51 16 00 FF F4 BE FF" },
    slots = { { 0x2A5, "8B 5C 24 44 74 40" } },
    building = { 0x2EB, "66 85 C0 0F 8F I(? ? ? ?) 83 FA 4F 74 ? 83 FA 55 7E ? 83 FA 59 7E ?"
      .. " 0F BF 86 I(? ? ? ?)" },
  },
}
local WALL_SIZE = 6
local BUILDING_SIZE = 9
-- Building record fields, from the owner field
game.BUILDING_TYPE = -4
-- The building state's records start 0x14 into it; the owner is at 0xD6 of a record.
local STATE_TO_OWNER = 0x14 + 0xD6

-- The construction charge reads a building type's cost row of five ints: "eax = type * 10 / mov
-- edx, [eax*2 + stone] / mov ecx, [eax*2 + wood] / mov ebx, [eax*2 + iron] / eax = type * 20 / ...
-- / mov edx, [eax + pitch] / mov eax, [eax + gold]".
local COSTS = "8D 04 B6 03 C0 8B 94 00 I(? ? ? ?) 8B 8C 00 I(? ? ? ?) 8B 9C 00 I(? ? ? ?) 03 C0 83 3D"
  .. " ? ? ? ? 06 89 54 24 1C 8B 90 I(? ? ? ?) 8B 80 I(? ? ? ?)"
game.COST_ROW = 20

-- processResourceGain(slot, resource, amount), a thiscall on the building state: gold is added to
-- the player's goods array, other goods only into a store with room (0 when refused).
local GAIN = "83 EC 0C 53 55 8B 6C 24 18 56 8B 74 24 20 57 56 8B D9 55 89 5C 24 18 E8 ? ? ? ? 8B 7C 24 28"
  .. " 3B C7 0F 8C ? ? ? ? 85 FF 7E ? 56 8B CB E8 ? ? ? ? 83 F8 28 89 44 24 28 75 ? 69 ED 7D 0E 00 00"
  .. " 03 EE 01 3C AD I(? ? ? ?)"
local GOODS = 0x4D0 -- PlayerData's goods array

local function plain(aob)
  return (aob:gsub("I%(", ""):gsub("%)", ""))
end

---The address of `aob` and its captures; an error when it is not found.
local function extract(aob)
  local address = core.AOBScan(plain(aob))
  return utils.AOBExtract(aob, address, address)
end

---The captures of `aob` at exactly `address`; an error when the bytes differ.
local function at(address, aob)
  if not core.matchesAOB(plain(aob), address) then
    error(string.format("unexpected game code at 0x%X", address), 0)
  end
  return select(2, utils.AOBExtract(aob, address, address))
end

local function callTarget(call)
  return (call + 5 + core.readInteger(call + 1)) & 0xFFFFFFFF
end

---The tick's call of the scenario events and the sync mode; an error when not found.
function game.bindTick()
  local site, syncState = extract(TICK)
  local call = site + TICK_CALL
  local skirmishEnd = callTarget(site + SKIRMISH_END_CALL)
  local syncField = at(skirmishEnd, SKIRMISH_END_HEAD)
  local daily, startOfDay, winNow, endState = extract(DAILY)
  return {
    call = call,
    events = callTarget(call),
    syncMode = syncState + syncField,
    startOfDay = startOfDay,
    mapAndTime = startOfDay - START_OF_DAY,
    winNow = winNow,
    players = endState - game.END_STATE,
    endStateWrite = daily + END_STATE_WRITE,
  }
end

---The players' records, checked against the single-player defeat check; an error when they differ.
function game.checkPlayers(b)
  local _, size, campground, lord = extract(PLAYERS)
  if size ~= game.PLAYER_SIZE or campground ~= b.players + game.CAMPGROUND_ID
      or lord ~= b.players + game.LORD_ID then
    error("the players' records are not where the defeat check reads them", 0)
  end
end

---The tick's reset of the Fair's field, checked against the field the popularity update reads; an
---error when not found or when they differ.
function game.bindFair(b)
  local head, slotOne = extract(TICK_RESET)
  local field = at(head + FAIR_RESET.offset, FAIR_RESET.aob)
  local _, read = extract(FAIR_READ)
  if (slotOne + field) & 0xFFFFFFFF ~= read + game.PLAYER_SIZE then
    error("the tick's reset doesn't clear the Fair's field of the popularity update", 0)
  end
  b.fairReset = head + FAIR_RESET.offset + FAIR_RESET.write
  b.fairField = field & 0xFFFFFFFF -- negative: the assembler takes it as a 32-bit value
end

---The tick's reset gives the Fair's field of each slot 1-8 its dword at `kept` (slot 1 first)
---instead of 0, and sets the byte `seen` when performers set the field (to 1) since the last tick.
function game.installFair(b, kept, seen)
  core.insertCode(b.fairReset, FAIR_RESET_SIZE, { core.AssemblyLambda([[
    cmp dword [edx + fair], 1
    jne near reset
    mov byte [seen], 1
  reset:
    push eax
    mov eax, 8
    sub eax, ebp
    mov eax, dword [eax*4 + kept]
    mov dword [edx + fair], eax
    pop eax
  ]], { fair = b.fairField, kept = kept, seen = seen }) })
end

---skirmishEnd's winner write; an error when not found or not matching `b`.
function game.bindWinners(b)
  local site, flag, firstEndState, secondWinner = extract(WIN_FLAG)
  local gameOver = at(site + WIN_FLAG_GUARDS.offset, WIN_FLAG_GUARDS.aob)
  local localSlot, winners = at(site + WINNER_WRITE.offset, WINNER_WRITE.aob)
  if flag ~= b.winNow or firstEndState ~= b.players + game.PLAYER_SIZE + game.END_STATE
      or secondWinner ~= winners + 2 then
    error("the skirmish end doesn't use the win flag and end states of the scenario events", 0)
  end
  b.gameOver, b.localSlot, b.winners = gameOver, localSlot, winners
  b.winnerWrite = site + WINNER_WRITE.offset + WINNER_WRITE.write
end

---The quit dialog's branch after a scenario's win; an error when not found.
function game.bindQuitDialog(b)
  local site = core.AOBScan(QUIT_DIALOG)
  b.quitDialog = site
  b.quitDialogTarget = site + QUIT_DIALOG_SIZE + core.readByte(site + 7)
end

---scenarioEvents' gate; an error when not found or not reading the sync mode of `b`.
function game.bindGate(b)
  local site, syncMode, gameMode, jump = extract(GATE)
  if syncMode ~= b.syncMode then
    error("scenarioEvents' gate doesn't read the sync mode of the game tick", 0)
  end
  local test = site + GATE_TEST
  b.gameMode = gameMode
  b.gate = test
  b.gateOpen = test + core.readByte(test - 1)
  b.gateClosed = (test + GATE_SIZE + jump) & 0xFFFFFFFF
end

---While the byte `events` is set, scenarioEvents runs the map's events in sync mode 99 and game
---mode 2 or 3 as long as the local player's end state is 0, and stores the address of that end
---state at `opened`.
function game.installGate(b, events, opened)
  core.insertCode(b.gate, GATE_SIZE, { core.AssemblyLambda([[
    cmp byte [events], 0
    je near native
    cmp dword [syncMode], 99
    jne near native
    cmp dword [gameMode], 2
    je near playing
    cmp dword [gameMode], 3
    jne near native
  playing:
    push edx
    mov edx, dword [localSlot]
    imul edx, edx, playerSize
    add edx, endState
    cmp dword [edx], 0
    jne near busy
    mov dword [opened], edx
    pop edx
    jmp near open
  busy:
    pop edx
  native:
    cmp dword [gameMode], edi
    jne near closed
  ]], { events = events, opened = opened, syncMode = b.syncMode, gameMode = b.gameMode,
    localSlot = b.localSlot, playerSize = game.PLAYER_SIZE, endState = b.players + game.END_STATE,
    open = b.gateOpen, closed = b.gateClosed }) })
end

---At the start of a game day, calls `routines.daily` while the byte `flags.active` is set, in sync
---mode 0 before the scenario events and in sync mode 99 after them. In sync mode 99 it first calls
---`routines.ask` while the byte `flags.asking` is set, and after the scenario events, in any tick,
---calls `routines.ended` instead of `daily` when the end state at the dword `flags.opened` (set by
---the gate) is no longer 0. The routines keep every register.
function game.installTick(b, flags, routines)
  core.insertCode(b.call, 5, { core.AssemblyLambda([[
    cmp dword [syncMode], 0
    je near scenario
    cmp dword [syncMode], 99
    jne near native
    cmp byte [asking], 0
    je near skirmish
    cmp dword [startOfDay], 0
    je near skirmish
    call near ask
  skirmish:
    mov dword [opened], 0
    call near events
    mov eax, dword [opened]
    test eax, eax
    je near rules
    cmp dword [eax], 0
    je near rules
    call near ended
    jmp near done
  rules:
    cmp byte [active], 0
    je near done
    cmp dword [startOfDay], 0
    je near done
    call near daily
    jmp near done
  scenario:
    cmp byte [active], 0
    je near native
    cmp dword [startOfDay], 0
    je near native
    call near daily
  native:
    call near events
  done:
  ]], { active = flags.active, asking = flags.asking, opened = flags.opened,
    startOfDay = b.startOfDay, syncMode = b.syncMode, events = b.events,
    daily = routines.daily, ask = routines.ask, ended = routines.ended }) })
end

---While the byte `ended` is set, skirmishEnd writes the 8 winner words at `words` (slots 1-8).
function game.installWinners(b, ended, words)
  core.insertCode(b.winnerWrite, WINNER_SIZE, { core.AssemblyLambda([[
    cmp byte [ended], 0
    jne near own
    mov word [eax*2 + winners], si
    jmp near done
  own:
    push ecx
    push edx
    xor ecx, ecx
  copy:
    mov dx, word [ecx*2 + words]
    mov word [ecx*2 + firstWinner], dx
    inc ecx
    cmp ecx, 8
    jl copy
    pop edx
    pop ecx
  done:
  ]], { ended = ended, winners = b.winners, words = words, firstWinner = b.winners + 2 }) })
end

---While the byte `ended` is set, a scenario's win flag sets the local player's end state to won when
---its winner word at `words` is set, else to lost.
function game.installEndState(b, ended, words)
  local endState = b.players + game.END_STATE
  core.insertCode(b.endStateWrite, END_STATE_SIZE, { core.AssemblyLambda([[
    cmp byte [ended], 0
    je near native
    push eax
    mov eax, dword [localSlot]
    cmp word [eax*2 + slotWords], 0
    pop eax
    je near lost
    mov dword [ecx + endState], 1
    jmp near done
  lost:
    mov dword [ecx + endState], 2
    jmp near done
  native:
    mov dword [ecx + endState], ebp
  done:
  ]], { ended = ended, localSlot = b.localSlot, slotWords = words - 2, endState = endState }) })
end

---While the byte `ended` is set, a won economic or build-only scenario opens the mission finished
---screen instead of the quit dialog.
function game.installQuitDialog(b, ended)
  core.insertCode(b.quitDialog, QUIT_DIALOG_SIZE, { core.AssemblyLambda([[
    cmp byte [ended], 0
    jne near done
    cmp dword [mapKind], esi
    jge near quit
  done:
  ]], { ended = ended, mapKind = core.readInteger(b.quitDialog + 2), quit = b.quitDialogTarget }) })
end

---The damage routines' destructions, the cost table and the resource gain, as `b.pillage`; an error
---when one is not found or they don't agree with each other and with `b`.
function game.bindPillage(b)
  local p = { sites = {} }
  for _, routine in ipairs(DAMAGE) do
    local head = core.AOBScan(plain(routine.head))
    local wallOwner = at(head + routine.owner[1], routine.owner[2])
    at(head + routine.wall[1], routine.wall[2])
    for _, slot in ipairs(routine.slots) do
      at(head + slot[1], slot[2])
    end
    local site = head + routine.building[1]
    local jump, owner = at(site, routine.building[2])
    if (p.wallOwner and wallOwner ~= p.wallOwner) or (p.owner and owner ~= p.owner) then
      error("the damage routines don't read the same owners", 0)
    end
    p.wallOwner, p.owner = wallOwner, owner
    if routine.state then
      p.state = at(head + routine.state[1], routine.state[2])
    end
    p.sites[#p.sites + 1] = { routine = routine, wall = head + routine.wall[1], building = site,
      alive = (site + BUILDING_SIZE + jump) & 0xFFFFFFFF }
  end
  if p.state + STATE_TO_OWNER ~= p.owner then
    error("the damage routines' buildings are not the building state's records", 0)
  end
  local _, stone, wood, iron, pitch, gold = extract(COSTS)
  if stone ~= wood + 4 or iron ~= wood + 8 or pitch ~= wood + 12 or gold ~= wood + 16 then
    error("the cost table is not five ints per type", 0)
  end
  p.costs = wood
  local gain, goods = extract(GAIN)
  if goods ~= b.players + GOODS then
    error("the resource gain doesn't use the players' goods", 0)
  end
  p.gain = core.exposeCode(gain, 4, CallingConvention.THISCALL)
  b.pillage = p
end

---While the byte `active` is set, calls `routines.building` as a building is destroyed (ebx the
---attacking slot, esi its record offset), and `routines.wall` as a wall tile is (eax its owner, edx
---the attacking slot). The routines keep every register.
function game.installPillage(b, active, routines)
  local p = b.pillage
  for _, site in ipairs(p.sites) do
    local r = site.routine
    core.insertCode(site.wall, WALL_SIZE, { core.AssemblyLambda(string.format([[
    cmp byte [active], 0
    je near done
    push eax
    push edx
    movzx eax, byte [%s + %s + wallOwner]
    and eax, 7
    inc eax
    mov edx, dword [esp + attacker + 8]
    call near wall
    pop edx
    pop eax
  done:
    ]], r.tile, r.map), { active = active, wallOwner = p.wallOwner, attacker = r.attacker,
      wall = routines.wall }) }, nil, "after")
    core.insertCode(site.building, BUILDING_SIZE, { core.AssemblyLambda([[
    test ax, ax
    jg near alive
    cmp byte [active], 0
    je near done
    call near building
  done:
    ]], { active = active, alive = site.alive, building = routines.building }) })
  end
end

return game
