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
game.FAIR = 0x2228        -- a Fair's performers set it for their owner; the game never clears it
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

-- A juggler's update: "movsx eax, [unit + owner] / imul eax, eax, player size / mov ecx, 1 / ... /
-- mov [eax + fair], ecx": its owner gets the Fair's popularity.
local FAIR_WRITE = "0F BF 86 ? ? ? ? 69 C0 F4 39 00 00 B9 01 00 00 00 01 88 ? ? ? ? 33 DB 66 89 9E"
  .. " ? ? ? ? 66 01 8E ? ? ? ? 57 0F B7 BE ? ? ? ? 66 3B FB 89 88 I(? ? ? ?)"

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

---The Fair's field, checked against the juggler's write; an error when they differ.
function game.checkFair(b)
  local _, field = extract(FAIR_WRITE)
  if field ~= b.players + game.FAIR then
    error("the Fair's performers don't set the field of the players' records", 0)
  end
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

return game
