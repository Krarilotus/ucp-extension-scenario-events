# Scenario Events

A UCP3 module for Stronghold Crusader and Crusader Extreme 1.41: win and lose rules for skirmish and scenario games.

An extension gives a game its rules when it starts. A rule names who wins or who loses once a condition holds: goods in stock, gold income, population, popularity, troops, kills and losses, buildings, living lords, teams, or a date. Conditions combine with `all`, `any`, `not` and `count`, and name players by colour, by role (`you`, `enemies`, `allies`, `everyone`) or by team. They are checked once a game day.

When a rule holds, the game ends through its own end: the skirmish end screen, or a scenario's mission finished or game lost screen. Economic and build-only maps can be won this way.

With `"map_events": true` in its rules, a skirmish runs the map's own events, the ones made in the map editor, as a scenario does. Their Win and Lose end a skirmish scenario for you, and a loss on the same day wins over any win. `"map_events": { "fair": { "players": "everyone", "months": 600 } }` runs them too, and from the day a Traveling Fair's performers arrive gives the players named the Fair's popularity for that many months, or for the rest of the game without `months`. The option "Scenario events in skirmish" switches this off for every game.

```json
{
  "win": { "when": { "goods_in_stock": { "player": "you", "good": "food", "at_least": 500 } } },
  "lose": { "when": { "not": { "lord_alive": { "player": "blue" } } } }
}
```

The rules and their state are kept in saves and replays through Map Extensions. Maps and saves still open without this module; their rules are then not active.

The format is described in [schemas/rules.schema.json](schemas/rules.schema.json).

## Requirements

UCP3 framework 3.0.8 or later and Map Extensions 1.2.3 or later.
