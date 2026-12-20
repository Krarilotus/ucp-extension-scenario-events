# Scenario Events

A UCP3 module for Stronghold Crusader and Crusader Extreme 1.41: win and lose rules for skirmish and scenario games.

An extension gives a game its rules when it starts. A rule names who wins or who loses once a condition holds: goods in stock, gold income, population, popularity, troops, kills and losses, buildings, living lords, teams, or a date. Conditions combine with `all`, `any`, `not` and `count`, and name players by colour, by role (`you`, `enemies`, `allies`, `everyone`) or by team. They are checked once a game day.

When a rule holds, the game ends through its own end: the skirmish end screen, or a scenario's mission finished or game lost screen. Economic and build-only maps can be won this way.

With `"map_events": true` in its rules, a skirmish runs the map's own events, the ones made in the map editor, as a scenario does. Their Win and Lose end a skirmish scenario for you, and a loss on the same day wins over any win. `"map_events": { "fair": { "players": "everyone", "months": 600 } }` runs them too, and from the day a Traveling Fair's performers arrive gives the players named the Fair's popularity for that many months, or for the rest of the game without `months`. The option "Scenario events in skirmish" switches this off for every game.

In such a skirmish, a map's invasion arrives at its sign post, and `"map_events": { "invasions": { "crusader": "yellow", "arabian": "blue" } }` names the player who owns each side's invasions (slot 2 and 3 when left out). An AI's invasion troops join the attack roles the AI itself would recruit their unit type for at that moment (for example moat diggers only against a target with a moat), then its main attack, and the others become raiders; a human's become ordinary troops. Bandits, and invasions of a slot no AI plays, attack as in a scenario.

With `pillage` in its rules, a player who destroys a listed structure of an enemy receives a share of its build cost, part by part: `{ "percent": 50, "structures": ["walls", "granary", "round_tower"], "players": "you" }`. Gold always arrives; wood, stone, iron and pitch arrive only in a store with room. A wall tile counts as half a stone. A demolition, a cede and the buildings of a lost lord pay nothing. Pillage works in single player.

With `conquest` in its rules, a player who kills an enemy lord in a skirmish takes over that lord's castle instead of seeing it crumble: its finished buildings, walls and units, with the goods and gold of its stores, `{ "players": "you", "castles": 1 }`. Workers keep working and troops take orders for the new owner, under their colour; the lady and the jester leave. A conqueror who has no castle gets the whole castle, keep and campfire included. One who has a keep keeps their own keep, stockpile, granary and other main buildings, and the dead lord's keep crumbles. The dead lord counts as defeated. Each player conquers `castles` castles (1 when left out); later kills end as in the game. Conquest works in single-player skirmishes.

Conquest can limit you from your first conquest on. `"recruit_lords"` lists per lord (its AI character: `rat`, `snake`, `pig`, `wolf`, `saladin`, `caliph`, `sultan`, `richard`, `frederick`, `phillip`, `wazir`, `emir`, `nizar`, `sheriff`, `marshal`, `abbot`) the troops and engines that come with its castle: `{ "snake": { "troops": ["archers", "spearmen"], "engines": ["catapult"] } }`. Your conquest of a lord makes its engines available in the build menu. With `"recruit": "lord"` you recruit only the troops listed for the lords you conquered, plus `"recruit_extra": ["monks"]`, of the troops the map offers. With `"building_limits": true` you own at most as many buildings of each kind as you owned right after the conquest, plus `"building_owned_extra": 1` for each kind you owned (`"unlimited"` lifts the limit of these kinds), plus `"building_extra": { "barracks": 1 }`; destroyed ones can be built again, and walls are not limited. A building at its limit shows as not available in the build menu. Saves keep the limits.

```json
{
  "win": { "when": { "goods_in_stock": { "player": "you", "good": "food", "at_least": 500 } } },
  "lose": { "when": { "not": { "lord_alive": { "player": "blue" } } } }
}
```

`{ "lord_killed_by": { "player": "yellow", "killer": "orange" } }` holds once yellow's lord was killed by orange. The killer is the player whose troops dealt the killing blow, also with fire, in scenarios and skirmishes; saves keep it.

`events` run actions when their own conditions hold. An event with `for_each` is checked for each player named, as `them`, and counts its visits per player; one without it is checked once for the game. `every` makes it come back that many months after a visit, `times` limits the visits, and `lasts` sets how many months the lasting effect of its actions holds (the end of the game with `"game"`). The first action is `fair`: the players get a Traveling Fair's popularity. `take` takes goods from the players' stores, at most what they have: `{ "take": { "goods": { "bow": 12 } } }`; with `{ "fair_arrives": { "player": "you" } }` in its condition, a Traveling Fair is paid for on the day its performers come. `say` shows a text in the game's message line, with the game's voice of the theft message, to the players on their own computer: `{ "say": { "text": "The travelling players took twelve bows as their pay." } }`. The mission gives the text in the player's game language.

```json
{
  "events": [
    { "id": "enemy-fair", "for_each": "enemies", "when": { "lord_alive": { "player": "them" } },
      "do": [ { "fair": {} } ], "every": 12, "times": 3, "lasts": 2 },
    { "id": "fair-for-all", "when": { "date": { "year": 1190 } },
      "do": [ { "fair": { "players": "everyone" } } ], "lasts": "game" }
  ]
}
```

`"teams": { "green": 2 }` puts players on other teams on the game's first day. Another extension can ask whether a condition holds now (`holds`).

In the map editor the game's end check stays off, so a map saved from a skirmish shows no Victory or Defeat there.

The rules and their state are kept in saves and replays through Map Extensions. Maps and saves still open without this module; their rules are then not active.

The format is described in [schemas/rules.schema.json](schemas/rules.schema.json).

## Requirements

UCP3 framework 3.0.8 or later, Map Extensions 1.2.3 or later and Text Resource Modifier 0.3.0 or later.
