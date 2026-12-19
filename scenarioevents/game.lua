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
-- slot the winner. The game mode test ("cmp [gameMode], ebx / je return") lets every game mode but
-- the campaign through, the editor too.
local WIN_FLAG = "39 1D I(? ? ? ?) 74 ? 89 1D ? ? ? ? B9 I(? ? ? ?) B8 I(? ? ? ?) 90 66 89 18"
local WIN_FLAG_GUARDS = { offset = -0x18, size = 12,
  aob = "39 1D I(? ? ? ?) 0F 84 I(? ? ? ?) 39 1D I(? ? ? ?) 0F 85" }
local GAME_MODE_EDITOR = 1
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

-- A lord's death. In a single-player scenario: "movzx eax, word [esi + attacker] / test ax, ax /
-- mov [ebp + LORD_KILLED_BY], 10 / je / movsx eax, ax / cmp eax, [localSlot] / je / mov [ebp +
-- LORD_KILLED_BY], eax / jmp", so LORD_KILLED_BY stays 10 when the attacker is none or the local
-- player. Outside it, once per lord: "mov al, 0x63 / cmp [esi + dead], al / je / mov [esi + dead],
-- al / ... / movsx edi, word [esi + attacker] / test edi, edi / movsx ebx, word [esi + owner] / ... /
-- je / cmp word [esi + ...], 0 / jne / mov edx, ebx / imul edx, edx, player size". Past both jumps
-- the game credits the attacking slot (edi) with the kill of the lord of slot ebx. PlayerData's
-- LORD_KILLED_BY of a lord killed there becomes 1, whoever killed it.
local LORD_DEATH = "0F B7 86 I(? ? ? ?) 66 85 C0 C7 85 ? ? ? ? 0A 00 00 00 0F 84 ? ? ? ? 0F BF C0"
  .. " 3B 05 I(? ? ? ?) 0F 84 ? ? ? ? 89 85 ? ? ? ? E9 ? ? ? ?"
  .. " B0 63 38 86 ? ? ? ? 0F 84 ? ? ? ? 88 86 ? ? ? ? A1 ? ? ? ? 0F BF BE I(? ? ? ?) 85 FF"
  .. " 0F BF 9E I(? ? ? ?) 8D 14 40 A1 ? ? ? ? 8D 0C 90 89 7C 24 10 89 5C 24 20 89 0C 9D ? ? ? ?"
  .. " 0F 84 ? ? ? ? 66 83 BE ? ? ? ? 00 0F 85 ? ? ? ? 8B D3 69 D2 F4 39 00 00"
local LORD_DEATH_SCENARIO = 0x1A
local LORD_DEATH_SCENARIO_SIZE = 9
local LORD_DEATH_CREDIT = 0x8B
local LORD_DEATH_SIZE = 8
local UNIT_ATTACKER = 0x400

-- The end of a lord's death outside a single-player scenario: "cmp [syncMode], 0 / je / ... / mov
-- [ebp + LORD_KILLED_BY], ebx / call / ... / push esi / mov ecx, gameState / ... / call
-- destroyPlayerCompletely / cmp esi, [localSlot] / jne": the lord's slot esi loses everything.
local CONQUEST = "83 3D I(? ? ? ?) 00 0F 84 ? ? ? ? 8B 95 ? ? ? ? 8B 85 ? ? ? ? 68 F4 00 00 00 52 50"
  .. " B9 ? ? ? ? 89 9D I(? ? ? ?) E8 ? ? ? ? 66 8B 8D ? ? ? ? 66 8B 95 ? ? ? ? 66 89 8D ? ? ? ? 56"
  .. " B9 I(? ? ? ?) 66 C7 85 ? ? ? ? 05 00 66 89 95 ? ? ? ? E8 ? ? ? ? 3B 35 I(? ? ? ?) 0F 85"
local CONQUEST_DESTROY = 0x5B
-- destroyPlayerCompletely(slot), a thiscall on the game state: "push esi / mov esi, [esp + 8] / push esi /
-- mov ecx, units / call / push esi / mov ecx, buildings / call / push esi / mov ecx, map / call / push
-- esi / mov ecx, entities / call": kills the slot's units, crumbles its buildings, walls and entities.
local DESTROY_HEAD = "56 8B 74 24 08 56 B9 I(? ? ? ?) E8 ? ? ? ? 56 B9 I(? ? ? ?) E8 ? ? ? ? 56 B9 I(? ? ? ?)"
  .. " E8 ? ? ? ? 56 B9 I(? ? ? ?) E8 ? ? ? ? 5E C2 04 00"
-- changePlayerOwnership(from, to), a thiscall on the game state: the same states give `to` the active
-- units of `from` but its lord, lady and jester (who leave), its active buildings, tribes, walls, moat
-- and entities.
local CHANGE = "56 8B 74 24 0C 57 8B 7C 24 0C 56 57 B9 I(? ? ? ?) E8 ? ? ? ? 56 57 B9 I(? ? ? ?) E8 ? ? ? ?"
  .. " 56 57 B9 ? ? ? ? E8 ? ? ? ? 56 57 B9 I(? ? ? ?) E8 ? ? ? ? 56 57 B9 I(? ? ? ?) E8 ? ? ? ?"
  .. " 56 57 B9 I(? ? ? ?) E8 ? ? ? ? 5F 5E C2 08 00"
local CHANGE_BUILDINGS_CALL = 0x1D
-- Its buildings' part: "lea eax, [ecx + owner of record 1] / ... / cmp word [eax - 6], 2 / jne / movsx
-- ebp, word [eax] / cmp ebp, esi / jne / ... / mov word [eax], dx / cmp [syncMode], ebp / ... / add eax,
-- record size / ... / imul eax, eax, player size / mov edi, [eax + keep]": an active building of `from`
-- becomes `to`'s, then `from`'s keep, stockpile, granary and other main building entries are copied
-- over `to`'s and cleared.
local CHANGE_BUILDINGS = "8B 54 24 08 55 56 8B 74 24 0C 57 33 ED 8D 81 I(? ? ? ?) 33 FF B9 ? ? ? ? 8D 9B 00 00"
  .. " 00 00 66 83 78 FA 02 75 23 0F BF 28 3B EE 75 1A 33 ED 66 89 10 39 2D I(? ? ? ?) BF 01 00 00 00 74"
  .. " 0A 89 90 32 FF FF FF EB 02 33 ED 05 2C 03 00 00 83 E9 01 75 CC 3B FD 0F 8E ? ? ? ? 8B C6 69 C0 F4"
  .. " 39 00 00 8B B8 I(? ? ? ?)"
-- killUnits(slot), destroyPlayerCompletely's first call: "push esi / mov esi, 1 / cmp [ecx], esi / ... /
-- lea eax, [ecx + byte 0x32C of unit 1]": units 1 up to the count at the start of the units' state.
local KILL_UNITS = "56 BE 01 00 00 00 39 31 8B D6 7E ? 55 57 8B 7C 24 10 8D 81 I(? ? ? ?) EB"
local KILL_UNITS_CALL = 0xB
local UNIT_STALKED = 0x32C
-- The AI's release of a tribe before it orders it: "mov word [eax + held], 0" for each active unit. Only
-- the AI's own orders set held; a player's move order leaves out units with held set and never clears it.
local RELEASE = "E8 ? ? ? ? 69 C0 90 04 00 00 83 C6 01 66 83 B8 ? ? ? ? 02 75 13 66 83 B8 ? ? ? ? 00 75 09"
  .. " 66 C7 80 I(? ? ? ?) 00 00 0F BF 4D 00 3B F1 7C C9"
game.UNIT_HELD = 0x42C
-- SetFlagEntityColor(), cdecl: each active flag entity (kinds 10-13) gets its owner as its colour, "mov
-- ecx, kind of entity 1 / ... / movsx eax, word [ecx + 2] / mov [ecx - 0x22], eax". The change of
-- ownership gives flags their new owner and leaves their colour.
local FLAG_COLOURS = "B9 I(? ? ? ?) C7 05 ? ? ? ? ? ? 00 00 BA 02 00 00 00 66 39 51 FE 75 22 0F B7 01 66 3D 0A"
  .. " 00 74 12 66 3D 0B 00 74 0C 66 3D 0C 00 74 06 66 3D 0D 00 75 07 0F BF 41 02 89 41 DE 81 C1 E8 00 00"
  .. " 00 81 F9 ? ? ? ? 7C CA C3"
local ENTITY_KIND = 0x126 -- of entity 1, from the entities' state
-- PlayerData's main building entries (keep first), as updatePrimaryBuildingPlayerDataReferences reads
-- them: { building id, ... } each
game.KEEP = 0x94
game.ENTRY_SIZE = 0x28
game.ENTRIES = 20
game.BUILDING_RECORD = 0x32C

-- ClickPlaceBuilding, the command that places a building of the build menu for a player: "movzx edx,
-- word [tool] / push ecx / mov ecx, [x] / push edx / mov edx, [player] / push eax / push ecx / mov ecx,
-- tileMap / je / mov edx, [sender] / push edx / call placeBuilding / pop esi / ret". The je reads the
-- flags of a test before it; the tool is the build menu's button.
local PLACE = "0F B7 15 ? ? ? ? 51 8B 0D ? ? ? ? 52 8B 15 ? ? ? ? 50 51 B9 I(? ? ? ?) 74 06 8B 15 ? ? ? ? 52"
  .. " E8 ? ? ? ? 5E C3"
local PLACE_MAP, PLACE_MAP_SIZE = 0x17, 5
local PLACE_END = 0x2A
-- A build menu button: "mov eax, [esp + 4] / push eax / mov ecx, mapState / call isMapperAvailable /
-- test eax, eax / jne / mov [greyed], 1 / ret". isMapperAvailable(tool), a thiscall on the map's
-- state, ends with "movsx eax, word [ecx + edx*2 + flags] / ret 4".
local BUTTON = "8B 44 24 04 50 B9 I(? ? ? ?) E8 ? ? ? ? 85 C0 75 0B C7 05 ? ? ? ? 01 00 00 00 C3"
local BUTTON_CALL = 0xA
local TOOL_FLAG = { offset = 0x8D, aob = "0F BF 84 51 I(? ? ? ?) C2 04 00" }
-- commitBuildingAvailability(), a thiscall on the map's state: sets every tool's flag, then the flags
-- of each building's tools from its short in the map's building availability ("lea eax, [edx +
-- availability]"), in the game's order (buildings.lua).
local COMMIT = "51 8B D1 B8 01 00 01 00 55 57 8D BA I(? ? ? ?) B9 BE 00 00 00 F3 AB"
local COMMIT_LIST = { offset = 0x58, aob = "8D 82 I(? ? ? ?) 53 33 C9" }
-- countBuildingsForPlayer(slot, type, 0), a thiscall on the building state: the slot's active buildings
-- ("cmp word [record + state], 2") of the type, from record 1 ("add ecx, owner of record 1").
local COUNT = "8B 51 08 33 C0 83 FA 01 7E 4F 53 8B 5C 24 08 55 56 8B 74 24 18 57 8B 7C 24 18 81 C1 I(? ? ? ?)"
  .. " 83 C2 FF 66 83 79 FA 02"
-- The skirmish start allows every troop, the European and the mercenary ones in turn: "mov [euro], eax /
-- mov [mercenary], eax / ...". The barracks and the mercenary post offer a troop while its int is not 0:
-- 7 each, in the order of their unit types (MapAndTimeState fields).
local TROOPS = "A3 I(? ? ? ?) A3 I(? ? ? ?)" .. string.rep(" A3 ? ? ? ?", 12) .. " 89 44 24 10"
local EURO_TROOPS, MERCENARY_TROOPS = 0xD7C, 0x28F8
-- ProcessRecruitUnit(slot, unit type, ...), cdecl, the recruit command's action: "mov ecx, [esp + 4] /
-- mov eax, ecx / imul eax, eax, player size / ...".
local RECRUIT = "8B 4C 24 04 8B C1 69 C0 F4 39 00 00 8B 90 ? ? ? ? 03 90 ? ? ? ? 3B 15 ? ? ? ? 0F 8D"
local RECRUIT_SIZE = 6
game.UNIT_TYPES = 128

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
game.GOODS = 0x4D0 -- PlayerData's goods array, an int per resource
game.GOODS_COUNT = 25

-- processResourceLoss(slot, resource, amount, 0), a thiscall on the building state: takes the amount
-- from the player's stores of the resource, at most what they hold, and from the goods array; gold
-- (store kind 0x28) only from the goods array. Its head, up to "... sub [eax*4 + goods], edx".
local LOSS = "83 EC 10 8B 54 24 18 85 D2 89 0C 24 C7 44 24 08 00 00 00 00 0F 84 ? ? ? ? 83 3D ? ? ? ? 06"
  .. " 75 ? 83 7C 24 20 00 0F 85 ? ? ? ? 8B 44 24 14 8B 4C 24 1C 69 C0 7D 0E 00 00 03 C2 29 0C 85"
  .. " ? ? ? ? 8D 04 85 ? ? ? ? 83 C4 10 C2 10 00 52 E8 ? ? ? ? 83 F8 28 89 44 24 0C 75 ? 83 7C 24"
  .. " 20 00 0F 85 ? ? ? ? 8B 44 24 14 69 C0 7D 0E 00 00 03 C2 8B 54 24 1C 29 14 85 I(? ? ? ?)"

-- The theft event's message: "push voice / mov ecx, texts / jne / ... push 0xE / push 0xC9 / call
-- getText / push eax / mov ecx, eventMessages / call showEventMessage". showEventMessage(text, video,
-- voice), a thiscall, shows the text in the message line with the video and the voice (both copied,
-- "" for none) and keeps the text's address.
local MESSAGE = "68 I(? ? ? ?) B9 ? ? ? ? 75 0B 8B 15 ? ? ? ? 52 6A 10 EB 08 A1 ? ? ? ? 50 6A 0E"
  .. " 68 C9 00 00 00 E8 ? ? ? ? 50 B9 I(? ? ? ?) E8"
local MESSAGE_CALL = 0x2F

-- A map's invasion (event kind 1) in scenarioEvents. Its record's side field is its troops' side, 0
-- European (the editor's "Crusader.") and 1 Arab ("Arabian."); it picks the warning, and the invading
-- slot is side + 2.
-- The wave's owner: "mov cl, [ebp + side] / imul edx, edx, 0x39 / add cl, 2 / ... / mov [eax + owners], cl",
-- with ebp the record.
local WAVE_OWNER = "8A 8D I(? ? ? ?) 6B D2 39 80 C1 02"
local WAVE_OWNER_SIZE = 6
-- For each unit row: "mov edx, [esp + record] / mov ecx, [edx + side] / ... / add ecx, 2 / push ecx /
-- shl eax, 4 / mov ecx, [eax + spotY] / mov eax, [eax + spotX] / push ecx / push eax / push esi / push
-- edx / mov ecx, tribes / call spawnUnitsIntoNewTribe / mov eax, [esp + spot] / add eax, 1": a batch of
-- slot side + 2 spawns on one of the 50 map border tiles stored for the wave's sign post ([wave],
-- [posts], 50 per post), as a new tribe of the slot, returned in eax, whose units have no AI behaviour.
local INVASION_SPAWN = "8B 54 24 2C 8B 8A I(? ? ? ?) 8B 94 8C 8C 00 00 00 8B 6C 24 24 8D 42 01 89 84 8C 8C"
  .. " 00 00 00 A1 I(? ? ? ?) 8B 04 85 I(? ? ? ?) 6B C0 32 03 44 24 28 6A 00 55 6A 00 57 83 C1 02 51"
  .. " C1 E0 04 8B 88 I(? ? ? ?) 8B 80 I(? ? ? ?) 51 50 56 52 B9 I(? ? ? ?) E8 ? ? ? ? 8B 44 24 28 83 C0 01"
local BATCH_OWNER = 0x38
local BATCH_OWNER_SIZE = 7
local SPOT_LOAD = 0x3F
local SPOT_SIZE = 12
local SPAWNED = 0x59
local SPAWNED_SIZE = 7
-- After the rows: "mov ecx, [wave] / mov eax, [ecx*4 + posts] / shl eax, 4 / mov edx, [eax + postY] /
-- mov eax, [eax + postX] / push edx / push eax / mov ecx" points the warning at the sign post.
local INVASION_POST = "8B 0D I(? ? ? ?) 8B 04 8D I(? ? ? ?) C1 E0 04 8B 90 I(? ? ? ?) 8B 80 I(? ? ? ?) 52 50 B9"
-- An AI's approach tile to its enemy's keep: "movsx ecx, word [eax*2 + tileY] / ... / lea ecx, [ecx +
-- ecx*2] / sub eax, [ecx*4 + rowStart] / mov edi, ebp / ... / shl edi, 4 / mov [edi + approachX], eax"
-- turns the tile into x/y and stores them at approachX + slot*16, which is the x/y of sign post
-- slot - 1. Only the post's tile, 8 bytes after its x, stays the post's.
local APPROACH_TILE = "0F BF 0C 45 I(? ? ? ?) 89 8E ? ? ? ? 89 86 ? ? ? ? 8D 0C 49 2B 04 8D I(? ? ? ?) 8B FD"
  .. " 89 86 ? ? ? ? C1 E7 04 89 87 I(? ? ? ?)"
local POST_TILE = 8

-- The tribes' update, for each active tribe (ecx the tribe, edx its owner, ebx -1): "cmp [edx*4 +
-- networkIDs], ebx / jne own / cmp [syncMode], 0 / jne own / movsx ecx, word [ecx + kind] / add ecx,
-- -2 / cmp ecx, 0x1D / ja": only in a single-player scenario does a tribe of a slot without a network
-- ID reach the switch that hands a wave's tribes (bandits, invasions) to the waves' controller.
local TRIBE_TICK = "39 1C 95 ? ? ? ? 75 ? 83 3D I(? ? ? ?) 00 75 ? 0F BF 49 42 83 C1 FE 83 F9 1D 77"
local TRIBE_TICK_TEST = 9
local TRIBE_TICK_SIZE = 9
-- The waves' controller, every tick for each wave whose owner isn't slot 1: "imul eax, eax, player
-- size / cmp byte [esi + active], bl / mov dword [eax + attackTarget], 1 / je": the owner attacks slot 1.
local WAVE_TARGET = "69 C0 I(? ? ? ?) 38 9E I(? ? ? ?) C7 80 I(? ? ? ?) 01 00 00 00 0F 84"
local WAVE_TARGET_SIZE = 22
local ATTACK_TARGET = 0x2BD8

-- The AI's routines, thiscall on the AI state. Its routine that spawns units into its attack ends
-- with "push 0x14 / jmp / push 0x11 / push eax / mov ecx, aiState / call addUnitToItsTribe":
-- addUnitToItsTribe(unit, behaviour) sets the unit's AI behaviour and adds it to that behaviour's
-- smallest tribe.
local AI_ATTACK_SPAWN = "6A 14 EB 02 6A 11 50 B9 I(? ? ? ?) E8"
local AI_ATTACK_ADD = 0xC
-- A recruit by the AI's purpose for it: "cmp ecx, 1 / jne / push eax / mov ecx, edi / call raider /
-- jmp / cmp ecx, 2 / jne / mov edx, [esp + behaviour] / push edx / push eax / mov ecx, edi / call
-- addUnitToItsTribe": purpose 1 makes it a raider (behaviour 2), purpose 2 an attacker.
local AI_RECRUIT = "83 F9 01 75 ? 50 8B CF E8 ? ? ? ? EB ? 83 F9 02 75 ? 8B 54 24 18 52 50 8B CF E8"
local AI_RECRUIT_RAID, AI_RECRUIT_ADD = 0x8, 0x1C
-- A tunneler of the AI back into its tribe: "test ax, ax / je / movsx ecx, ax / push ecx / push edi /
-- mov ecx, tribes / call removeUnitFromTribe / push 15 / push edi / mov ecx, ebx / call
-- addUnitToItsTribe".
local AI_RETRIBE = "66 85 C0 74 ? 0F BF C8 51 57 B9 I(? ? ? ?) E8 ? ? ? ? 6A 0F 57 8B CB E8"
local AI_RETRIBE_REMOVE, AI_RETRIBE_ADD = 0xF, 0x19
-- A tribe's members: "push esi / push ebx / mov ecx, edi / call getUnitIDForIndexInTribe / imul eax,
-- eax, unit size / lea ecx, [eax + state] / movzx eax, word [ecx] / add esi, 1 / cmp ax, 1 / je".
local TRIBE_MEMBER = "56 53 8B CF E8 ? ? ? ? 69 C0 90 04 00 00 8D 88 ? ? ? ? 0F B7 01 83 C6 01 66 3D 01"
  .. " 00 74"
local TRIBE_MEMBER_CALL = 4
-- addUnitToItsTribe's head: "... imul eax, eax, unit size / movsx edx, word [eax + owner] / ... / imul
-- esi, esi, player size / cmp dword [esi + aiType], 0 / je / ... / mov word [eax + behaviour], si".
local AI_ADD_HEAD = "56 57 8B 7C 24 0C 8B C7 69 C0 90 04 00 00 0F BF 90 I(? ? ? ?) 8B F2 69 F6 F4 39 00 00"
  .. " 83 BE I(? ? ? ?) 00 74 ? 8B 74 24 10 56 57 52 66 89 B0 I(? ? ? ?)"
-- The AI's attack recruit: "cmp eax, 2 / jne / push ebp / mov ecx, edi / call
-- randomlySelectAttackUnitTypeToRecruit / push eax / push ebp / mov ecx, edi / mov [esp + 0x20], eax /
-- call getUnitTypeForUnitBehaviourType".
local AI_ATTACK_RECRUIT = "83 F8 02 75 17 55 8B CF E8 ? ? ? ? 50 55 8B CF 89 44 24 20 E8"
local AI_ATTACK_ROLE, AI_ATTACK_TYPE = 0x8, 0x15
-- randomlySelectAttackUnitTypeToRecruit's head: "... mov eax, [esi + aiType] / ... / mov eax,
-- required / mov [eax], edi / add eax, 8 / cmp eax": it clears, then marks, the roles the AI needs
-- now in its table of { behaviour, required } pairs.
local AI_ROLES_HEAD = "56 8B 74 24 08 69 F6 F4 39 00 00 8B 86 I(? ? ? ?) 85 C0 75 09 B8 14 00 00 00 5E C2"
  .. " 04 00 53 8B 9E ? ? ? ? 55 57 8D 50 FF 33 FF B8 I(? ? ? ?) 89 38 83 C0 08 3D"
game.UNIT_SIZE = 0x490
-- Unit fields
game.UNIT_TYPE = 0x8E
game.UNIT_OWNER = 0x96
game.UNIT_BEHAVIOUR = 0x42A
-- PlayerData fields: the AI character (0 for a human) and the AI's attack role counts, an int per
-- behaviour from 10
game.AI_TYPE = 0x2300
game.ROLE_COUNTS = 0x2BA8
-- An AI character's settings, from the AI state
game.AI_SETTINGS_SIZE = 0x2A4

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

---The lord's death in a scenario and its credit to its killer outside one, as `b.lordDeath`; an
---error when not found or not reading the unit's owner and attacker.
function game.bindLordDeath(b)
  local site, scenarioAttacker, localSlot, attacker, owner = extract(LORD_DEATH)
  if attacker - owner ~= UNIT_ATTACKER - game.UNIT_OWNER or scenarioAttacker ~= attacker then
    error("the lord's death doesn't read the unit's owner and attacker", 0)
  end
  b.lordDeath = { scenario = site + LORD_DEATH_SCENARIO, credit = site + LORD_DEATH_CREDIT,
    owner = owner, localSlot = localSlot }
end

---In a single-player scenario and in sync mode 99, the dword of `killers` (slots 0-8) of a killed
---lord's slot becomes its attacking slot, the one the game credits with the kill.
function game.installLordDeath(b, killers)
  local death = b.lordDeath
  core.insertCode(death.scenario, LORD_DEATH_SCENARIO_SIZE, { core.AssemblyLambda([[
    movsx eax, ax
    push ecx
    movsx ecx, word [esi + owner]
    mov dword [ecx*4 + killers], eax
    pop ecx
    cmp eax, dword [localSlot]
  ]], { owner = death.owner, killers = killers, localSlot = death.localSlot }) })
  core.insertCode(death.credit, LORD_DEATH_SIZE, { core.AssemblyLambda([[
    cmp dword [syncMode], 99
    jne near done
    mov dword [ebx*4 + killers], edi
  done:
    mov edx, ebx
    imul edx, edx, playerSize
  ]], { syncMode = b.syncMode, killers = killers, playerSize = game.PLAYER_SIZE }) })
end

---The end of a lord's death and the game's change of ownership, as `b.conquest`; an error when not
---found or when they don't use the same states, players and buildings as `b`.
function game.bindConquest(b)
  local site, syncMode, killedBy, state, localSlot = extract(CONQUEST)
  if syncMode ~= b.syncMode or killedBy ~= b.players + game.LORD_KILLED_BY
      or localSlot ~= b.lordDeath.localSlot then
    error("the end of the lord's death doesn't use the players and sync mode of the lord killers", 0)
  end
  local destroy = callTarget(site + CONQUEST_DESTROY)
  local units, buildings, map, entities = at(destroy, DESTROY_HEAD)
  local change, toUnits, toBuildings, walls, moat, toEntities = extract(CHANGE)
  if toUnits ~= units or toBuildings ~= buildings or walls ~= map or moat ~= map or toEntities ~= entities then
    error("the change of ownership doesn't use the states the lord's death clears", 0)
  end
  local firstOwner, buildingsSyncMode, keep = at(callTarget(change + CHANGE_BUILDINGS_CALL), CHANGE_BUILDINGS)
  if firstOwner ~= STATE_TO_OWNER + game.BUILDING_RECORD or buildingsSyncMode ~= b.syncMode
      or keep ~= b.players + game.KEEP then
    error("the change of ownership doesn't move the players' buildings and keep entries", 0)
  end
  local records = b.lordDeath.owner - game.UNIT_OWNER
  local firstUnit = at(callTarget(destroy + KILL_UNITS_CALL), KILL_UNITS)
  local _, held = extract(RELEASE)
  if firstUnit ~= records - units + game.UNIT_SIZE + UNIT_STALKED or held ~= records + game.UNIT_HELD then
    error("the units the lord's death clears are not those the lord's death and the AI's release read", 0)
  end
  local flagColours, firstKind = extract(FLAG_COLOURS)
  if firstKind ~= entities + ENTITY_KIND then
    error("the flags' colours are not set on the entities the lord's death clears", 0)
  end
  b.conquest = { site = site + CONQUEST_DESTROY, destroy = destroy, state = state, map = map,
    buildings = buildings, owners = buildings + STATE_TO_OWNER, units = units, records = records,
    change = core.exposeCode(change, 3, CallingConvention.THISCALL),
    flagColours = core.exposeCode(flagColours, 0, CallingConvention.CDECL) }
end

---While the byte `active` is set in sync mode 99, calls `conquer` (esi the slot of the dead lord; it
---keeps every register) before the game destroys that slot's castle.
function game.installConquest(b, active, conquer)
  local c = b.conquest
  core.insertCode(c.site, 5, { core.AssemblyLambda([[
    cmp byte [active], 0
    je near native
    cmp dword [syncMode], 99
    jne near native
    call near conquer
  native:
    call near destroy
  ]], { active = active, syncMode = b.syncMode, conquer = conquer, destroy = c.destroy }) })
end

---The place command, the build menu's tools and the map's building availability, as `b.limits`;
---an error when not found or not using the states of `b.conquest`.
function game.bindBuildingLimits(b)
  local site, map = extract(PLACE)
  local button, mapState = extract(BUTTON)
  local available = callTarget(button + BUTTON_CALL)
  local flags = at(available + TOOL_FLAG.offset, TOOL_FLAG.aob)
  local commit, committed = extract(COMMIT)
  local list = at(commit + COMMIT_LIST.offset, COMMIT_LIST.aob)
  local count, firstOwner = extract(COUNT)
  if map ~= b.conquest.map or committed ~= flags or firstOwner ~= STATE_TO_OWNER + game.BUILDING_RECORD then
    error("the place command, the build menu and the building count don't use the conquest's states", 0)
  end
  b.limits = { site = site + PLACE_MAP, skip = site + PLACE_END, map = map, mapState = mapState,
    available = available, list = mapState + list,
    commit = core.exposeCode(commit, 1, CallingConvention.THISCALL),
    count = core.exposeCode(count, 4, CallingConvention.THISCALL) }
end

---While the byte `active` is set, the place command calls `refresh` (it keeps every register) and then
---places only a building whose build menu tool is available.
function game.installBuildingLimits(b, active, refresh)
  local l = b.limits
  core.insertCode(l.site, PLACE_MAP_SIZE, { core.AssemblyLambda([[
    pushfd
    cmp byte [active], 0
    je near native
    call near refresh
    push dword [esp + 0xC]
    mov ecx, mapState
    call near available
    test eax, eax
    jne near native
    popfd
    add esp, 0x14
    jmp near skip
  native:
    popfd
    mov ecx, map
  ]], { active = active, refresh = refresh, mapState = l.mapState, available = l.available,
    skip = l.skip, map = l.map }) })
end

---The barracks' and the mercenary post's troops, the recruit command and the AI characters'
---settings, as `b.recruits`; an error when not found or not in the map's state of `b`.
function game.bindRecruits(b)
  local _, euro, mercenary = extract(TROOPS)
  if euro ~= b.mapAndTime + EURO_TROOPS or mercenary ~= b.mapAndTime + MERCENARY_TROOPS then
    error("the troops the barracks offer are not in the map's state", 0)
  end
  local _, aiState = extract(AI_ATTACK_SPAWN)
  b.recruits = { euro = euro, mercenary = mercenary, recruit = core.AOBScan(RECRUIT), ai = aiState }
end

---While the byte `active` is set, the recruit command recruits no unit whose type has a byte other than
---0 in `forbidden` (game.UNIT_TYPES bytes).
function game.installRecruits(b, active, forbidden)
  core.insertCode(b.recruits.recruit, RECRUIT_SIZE, { core.AssemblyLambda([[
    cmp byte [active], 0
    je near native
    mov eax, dword [esp + 8]
    cmp eax, types
    jae near native
    cmp byte [eax + forbidden], 0
    je near native
    ret
  native:
  ]], { active = active, types = game.UNIT_TYPES, forbidden = forbidden }) }, nil, "after")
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
---instead of 0, and sets the slot's byte at `seen` (slot 1 first) when performers set the field (to
---1) since the last tick.
function game.installFair(b, kept, seen)
  core.insertCode(b.fairReset, FAIR_RESET_SIZE, { core.AssemblyLambda([[
    push eax
    mov eax, 8
    sub eax, ebp
    cmp dword [edx + fair], 1
    jne near reset
    mov byte [eax + seen], 1
  reset:
    mov eax, dword [eax*4 + kept]
    mov dword [edx + fair], eax
    pop eax
  ]], { fair = b.fairField, kept = kept, seen = seen }) })
end

---skirmishEnd's winner write; an error when not found or not matching `b`.
function game.bindWinners(b)
  local site, flag, firstEndState, secondWinner = extract(WIN_FLAG)
  local guards = site + WIN_FLAG_GUARDS.offset
  local gameMode, skip, gameOver = at(guards, WIN_FLAG_GUARDS.aob)
  local localSlot, winners = at(site + WINNER_WRITE.offset, WINNER_WRITE.aob)
  if flag ~= b.winNow or firstEndState ~= b.players + game.PLAYER_SIZE + game.END_STATE
      or secondWinner ~= winners + 2 then
    error("the skirmish end doesn't use the win flag and end states of the scenario events", 0)
  end
  b.gameOver, b.localSlot, b.winners = gameOver, localSlot, winners
  b.winnerWrite = site + WINNER_WRITE.offset + WINNER_WRITE.write
  b.endGuard = { site = guards, gameMode = gameMode,
    skip = (guards + WIN_FLAG_GUARDS.size + skip) & 0xFFFFFFFF }
end

---skirmishEnd returns in the editor as in the campaign, so a map's players never win or lose there.
function game.installEditorEnd(b)
  local g = b.endGuard
  core.insertCode(g.site, WIN_FLAG_GUARDS.size, { core.AssemblyLambda([[
    cmp dword [gameMode], editor
    jbe near skip
  ]], { gameMode = g.gameMode, editor = GAME_MODE_EDITOR, skip = g.skip }) })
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
  if goods ~= b.players + game.GOODS then
    error("the resource gain doesn't use the players' goods", 0)
  end
  p.gain = core.exposeCode(gain, 4, CallingConvention.THISCALL)
  b.pillage = p
end

---The resource loss, as `b.take(slot, resource, amount)`; an error when not found, not using the
---players' goods, or without the building state of `b.pillage`.
function game.bindTake(b)
  local loss, goods = extract(LOSS)
  if goods ~= b.players + game.GOODS or b.pillage == nil then
    error("the resource loss doesn't use the players' goods and the building state", 0)
  end
  local take, state = core.exposeCode(loss, 5, CallingConvention.THISCALL), b.pillage.state
  b.take = function(slot, resource, amount) take(state, slot, resource, amount, 0) end
end

---The event message, as `b.say(text)`: shows the UTF-8 text in the message line with the theft
---event's voice; an error when not found.
function game.bindMessage(b)
  local site, voice, messages = extract(MESSAGE)
  local show = core.exposeCode(callTarget(site + MESSAGE_CALL), 4, CallingConvention.THISCALL)
  local noVideo = core.allocate(1, true)
  local shown = {} -- text -> its address in the game's encoding, kept for the message line
  b.say = function(text)
    local address = shown[text]
    if address == nil then
      local encoded = modules.textResourceModifier:TransformText(text)
      address = core.allocate(#encoded + 1, true)
      core.writeString(address, encoded)
      shown[text] = address
    end
    show(messages, address, noVideo, voice)
  end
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

---The invasion's owner, spawn and sign post, as `b.invasion`; an error when not found or not
---agreeing.
function game.bindInvasion(b)
  local spawn, side, wave, posts, spotY, spotX, tribes = extract(INVASION_SPAWN)
  local owner, ownerSide = extract(WAVE_OWNER)
  local _, postWave, postPosts, _, postX = extract(INVASION_POST)
  if postWave ~= wave or postPosts ~= posts or ownerSide ~= side then
    error("the invasion's owner, spawn and sign post don't read the same wave and record", 0)
  end
  b.invasion = {
    owner = owner, batchOwner = spawn + BATCH_OWNER, spot = spawn + SPOT_LOAD,
    spawned = spawn + SPAWNED, side = side, wave = wave, posts = posts, spotX = spotX, spotY = spotY,
    postX = postX, tribes = tribes,
  }
end

---While the byte `events` is set in sync mode 99, calls `resolve` (ebp the record; it keeps every
---register) as an invasion's wave gets its owner, and the wave and every batch belong to the slot in
---the dword `slot` instead of side + 2 when it isn't 0.
function game.installInvasionOwner(b, events, slot, resolve)
  local v = b.invasion
  core.insertCode(v.owner, WAVE_OWNER_SIZE, { core.AssemblyLambda([[
    mov cl, byte [ebp + side]
    cmp byte [events], 0
    je near done
    cmp dword [syncMode], 99
    jne near done
    call near resolve
    cmp dword [slot], 0
    je near done
    mov cl, byte [slot]
    sub cl, 2
  done:
  ]], { side = v.side, events = events, syncMode = b.syncMode, slot = slot, resolve = resolve }) })
  core.insertCode(v.batchOwner, BATCH_OWNER_SIZE, { core.AssemblyLambda([[
    add ecx, 2
    cmp byte [events], 0
    je near done
    cmp dword [syncMode], 99
    jne near done
    cmp dword [slot], 0
    je near done
    mov ecx, dword [slot]
  done:
    push ecx
    shl eax, 4
  ]], { events = events, syncMode = b.syncMode, slot = slot }) })
end

---While the byte `events` is set in sync mode 99, an invasion's units spawn on its sign post's tile;
---an error when the approach tile code doesn't write the sign posts' x/y.
function game.installInvasionSpot(b, events)
  local v = b.invasion
  local _, tileY, rowStart, approachX = extract(APPROACH_TILE)
  if approachX + 16 ~= v.postX then
    error("the AI's approach tile doesn't share the sign posts' x/y", 0)
  end
  core.insertCode(v.spot, SPOT_SIZE, { core.AssemblyLambda([[
    cmp byte [events], 0
    je near border
    cmp dword [syncMode], 99
    jne near border
    mov eax, dword [wave]
    mov eax, dword [eax*4 + posts]
    shl eax, 4
    mov eax, dword [eax + postTile]
    movsx ecx, word [eax*2 + tileY]
    push ecx
    lea ecx, [ecx + ecx*2]
    sub eax, dword [ecx*4 + rowStart]
    pop ecx
    jmp near done
  border:
    mov ecx, dword [eax + spotY]
    mov eax, dword [eax + spotX]
  done:
  ]], { events = events, syncMode = b.syncMode, wave = v.wave, posts = v.posts,
    postTile = v.postX + POST_TILE, tileY = tileY, rowStart = rowStart, spotX = v.spotX,
    spotY = v.spotY }) })
end

---The tribes' update's scenario test and the waves' controller's target, as `b.waves`; an error when
---not found or not reading the sync mode and players of `b`.
function game.bindWaves(b)
  local site, syncMode = extract(TRIBE_TICK)
  if syncMode ~= b.syncMode then
    error("the tribes' update doesn't read the sync mode of the game tick", 0)
  end
  local target, size, active, attackTarget = extract(WAVE_TARGET)
  if size ~= game.PLAYER_SIZE or attackTarget ~= b.players + ATTACK_TARGET then
    error("the waves' controller doesn't set the owner's attack target", 0)
  end
  local test = site + TRIBE_TICK_TEST
  b.waves = { test = test, own = test + TRIBE_TICK_SIZE + core.readByte(test + 8), target = target,
    active = active }
end

---While the byte `events` is set in sync mode 99, a tribe of a slot 1-8 that no AI runs goes on as
---in a single-player scenario, so the waves' controller leads a map event's bandits and invasions,
---and an AI that owns a wave keeps its own attack target.
function game.installWaves(b, events)
  core.insertCode(b.waves.target, WAVE_TARGET_SIZE, { core.AssemblyLambda([[
    imul eax, eax, playerSize
    cmp byte [events], 0
    je near pin
    cmp dword [syncMode], 99
    jne near pin
    cmp dword [eax + aiType], 0
    jne near done
  pin:
    mov dword [eax + attackTarget], 1
  done:
    cmp byte [esi + active], bl
  ]], { events = events, syncMode = b.syncMode, playerSize = game.PLAYER_SIZE,
    aiType = b.players + game.AI_TYPE, attackTarget = b.players + ATTACK_TARGET, active = b.waves.active }) })
  core.insertCode(b.waves.test, TRIBE_TICK_SIZE, { core.AssemblyLambda([[
    cmp dword [syncMode], 0
    je near done
    cmp byte [events], 0
    je near own
    cmp dword [syncMode], 99
    jne near own
    test edx, edx
    je near own
    push edx
    imul edx, edx, playerSize
    cmp dword [edx + aiType], 0
    pop edx
    je near done
  own:
    jmp near ownPath
  done:
  ]], { events = events, syncMode = b.syncMode, playerSize = game.PLAYER_SIZE,
    aiType = b.players + game.AI_TYPE, ownPath = b.waves.own }) })
end

---The AI's routines to give a unit its role, as `b.ai`; an error when not found or not agreeing
---with `b`.
function game.bindInvasionAI(b)
  local attackSpawn, aiState = extract(AI_ATTACK_SPAWN)
  local add = callTarget(attackSpawn + AI_ATTACK_ADD)
  local recruit = core.AOBScan(AI_RECRUIT)
  local retribe, tribes = extract(AI_RETRIBE)
  if callTarget(recruit + AI_RECRUIT_ADD) ~= add or callTarget(retribe + AI_RETRIBE_ADD) ~= add
      or tribes ~= b.invasion.tribes then
    error("the AI's recruits, tunnelers and attack spawns don't use the same routines", 0)
  end
  local owner, aiType, behaviour = at(add, AI_ADD_HEAD)
  local units = owner - game.UNIT_OWNER
  if aiType ~= b.players + game.AI_TYPE or behaviour ~= units + game.UNIT_BEHAVIOUR then
    error("the AI's units and players are not where addUnitToItsTribe reads them", 0)
  end
  local member = callTarget(core.AOBScan(plain(TRIBE_MEMBER)) + TRIBE_MEMBER_CALL)
  local attackRecruit = core.AOBScan(AI_ATTACK_RECRUIT)
  local needs = callTarget(attackRecruit + AI_ATTACK_ROLE)
  local needsType, required = at(needs, AI_ROLES_HEAD)
  if needsType ~= aiType then
    error("the AI's attack roles don't read the players' AI character", 0)
  end
  local typeCall, typeOf = attackRecruit + AI_ATTACK_TYPE, {}
  local convention = CallingConvention.THISCALL
  b.ai = {
    state = aiState, tribes = tribes, units = units, required = required,
    needs = core.exposeCode(needs, 2, convention),
    -- The recruit's call target is read at each use: other modules route it after startup.
    recruitType = function(player, behaviour)
      local target = callTarget(typeCall)
      typeOf[target] = typeOf[target] or core.exposeCode(target, 3, convention)
      return typeOf[target](aiState, player, behaviour)
    end,
    add = core.exposeCode(add, 3, convention),
    raid = core.exposeCode(callTarget(recruit + AI_RECRUIT_RAID), 2, convention),
    remove = core.exposeCode(callTarget(retribe + AI_RETRIBE_REMOVE), 3, convention),
    member = core.exposeCode(member, 3, convention),
  }
end

---While the byte `events` is set in sync mode 99, calls `supply` after each batch of an invasion
---spawns, with eax its tribe. `supply` keeps every register.
function game.installInvasionSupply(b, events, supply)
  core.insertCode(b.invasion.spawned, SPAWNED_SIZE, { core.AssemblyLambda([[
    cmp byte [events], 0
    je near native
    cmp dword [syncMode], 99
    jne near native
    test eax, eax
    je near native
    call near supply
  native:
    mov eax, dword [esp + 0x28]
    add eax, 1
  ]], { events = events, syncMode = b.syncMode, supply = supply }) })
end

return game
