# HOTAC mission setup

The **HOTAC MISSION** button (on the HotAC layout's controls, above EPIC HOTAC LAYOUT)
opens a panel to pick one of the Mission Pack's 17 missions and:

- **Set up mission**: lays the mission's obstacles out at random, range 1 apart (and
  from the edges where the mission says), puts down its emplacements, tokens, markers
  and allied ships, and the Imperial squads that start on the board, each in
  formation at the approach vector it rolled, as AI ships with their HOTAC orders.
  The Imperial squads that arrive later are drawn now, as the Campaign Book has it,
  and wait.
- **Reinforcements**: brings in the squads due next (all those due the same round),
  each at a vector rolled as it arrives. The buttons below it bring in one squad, for
  those the mission's special rules bring in, or to bring one in early.
- **Clear mission**: takes away everything the mission put down. Setting up another
  mission clears the last one first.

Players and Rebel Initiative are read from the Rebel ships on the table (the average
Initiative, rounded down) unless chosen in the panel. The HOTAC Mission Pack PDF (from
Shaun Tiernan's HotAC bag, `MissionSetup.MISSION_PACK`) is taken out and opened at the
mission's page, above the AI sheets, with a second copy to its right at the next page: the briefing, setup, objectives and special rules
are read there. The chat gets only the mission's title, each squad as it arrives (with
its HOTAC pilot card's Initiative and abilities) and the rounds the reinforcements arrive, in short lines. The panel says what a setup is doing while it
runs. The plan is saved with the game.

## Where things come from

| Module | What it does |
| --- | --- |
| `MissionData.lua` | The missions, the Imperial pilot deck and the obstacle outlines, generated from the [xwing-hotac](https://github.com/ddfisher/xwing-hotac) play engine. Don't edit it: regenerate it. |
| `MissionPlan.lua` | A mission's setup as plain data: squads, obstacle layout, pieces, deployment. Pure Lua. |
| `Squads.lua`, `ObstacleLayout.lua`, `Geometry.lua`, `Random.lua` | Ports of the engine's squad building, formations and obstacle layout. Pure Lua. |
| `Board.lua`, `Pieces.lua` | The board's place on the table, and which TTS piece or X-Wing pilot stands for what. |
| `MissionSetup.lua` | The TTS side: the panel, spawning and placing, saving. |

To regenerate `MissionData.lua` after the engine changes (Node 22+, from this
repository's root, with xwing-hotac checked out beside it):

```bash
(cd ../xwing-hotac && npm ci)   # the engine's card loader needs its dev dependencies
node tools/hotac/export-missions.ts ../xwing-hotac TTS_xwing/src/Game/HotAC/Mission/MissionData.lua
```

The generator refuses missions whose setup scripts do something the Lua doesn't
know about (`RANDOM_SETUPS`, `SCRIPTED_SQUADS` in the generator).

## Pieces

- Asteroids and debris come from the Obstacles bag. The engine's outlines were traced
  from this mod's own meshes; `Pieces.OBSTACLES` says where each outline's centre is
  from the mesh's pivot (`Test/HotAC/Mission/MissionPieces_spec.lua` checks it).
- Ion clouds, emplacements, minefields and tracking tokens come from the HOTAC
  Obstacles bag (the one on the table, else the copy the mod carries). The clouds'
  meshes aren't in this repository, so the clouds are put down together, given up to
  10 seconds to load, and each measured by casting rays down across it, then laid out
  by what it really covers. A Cloud Edge goes with its flat side against a board edge
  the mission's obstacle area runs along (as the engine does with its clouds cut for an
  edge), sliding only along it: its flat side is the side of its bounds whose outermost row
  of rays is fullest, found to a fraction of a millimetre, and it goes against the mat's
  edge, about 2 mm inside the engine's 914.4 mm board (`Board.MAT_INSET`).
- Imperial ships are spawned as generic X-Wing pilots of their type (`Pieces.IMPERIAL_PILOTS`),
  with the Initiative, extra shields and hull their HOTAC pilot card gives them, through
  the Data Pad's spawn list (`buildSpawnList`) and the Spawner, with no pilot card or
  dial, with no colour marks on their bases, and locked once in place. They're marked as
  set up (`finished_setup`, which placing a dial does for a player's ship), so their own
  right-click menu keeps the AI items when the ship rebuilds it. Typing `setup` in any
  ship's description does the same by hand. The first ship of each type to arrive puts its AI
  sheet (from the Imperial AI Sheets bag, `Pieces.AI_SHEETS`) out in a row north of the
  board. Allied ships keep their pilot cards and dials, south of the board.
- Pieces with no art (Refueling Station tiles, docking bay entrances, Nobody Home's
  crippled shuttle) are plain labelled markers.
