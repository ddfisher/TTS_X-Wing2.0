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

## Imperial Pilot cards

Each ship type flies one Imperial Pilot card for the whole mission: the first squad with that type
draws it, and every other squad of that type, Elite or not, flies the same card. (The Campaign Book,
p30, draws one per type per squad; this is the playgroup's rule.) TIE/ln Fighters are Academy Pilots
with no card, and squads whose rules say so still draw none.

The card is drawn at random from the Imperial Pilot deck in Shaun Tiernan's HotAC bag, found by its
cards' back (`Pieces.IMPERIAL_PILOT_DECK`). When the type's first squad arrives, a new card with that
card's picture is put out face up under the type's AI sheet. Its Initiative and abilities set the ships'.
(It's a new card rather than a copy of the deck's card data: in the save, each card's own CustomDeck
key doesn't match its CardID, so a copy came out blank. The picture comes from the deck's CustomDeck
entry for the card's CardID, whose keys TTS can give Lua as numbers or strings.)

The deck's 24 cards have no names, so `Pieces.IMPERIAL_PILOT_DECK.cards` says which of the engine's
pilots each one is, by its CardID. That list was read off the cards' pictures. The deck has 4 cards
each of the TIE Interceptor, TIE Bomber, TIE Advanced, TIE Defender, TIE Phantom and Lambda Shuttle.
Its Lambda Shuttle cards are the engine's p12-1, p12-2 and p12-3 twice (Fleet Officer: there's no
Weapons Engineer card), so Fleet Officer comes up half the time. It has no cards for the VT-49 Decimator or the TIE Advanced v1, so those draw from the engine's list,
and no card comes out for them. If the deck can't be found, every type draws from the engine's list,
no cards come out, and the chat says so.

## Scans and draws

Four missions draw number tokens from a bag (`MissionDraws.lua`, a port of the engine's mission
scripts). The pieces they act on get right-click items that check range, draw, say the number in
chat and carry out what it means:

| Mission | Right-click on | What a draw does |
| --- | --- | --- |
| Needle in a Haystack | a tracking token: **Scan** (a Rebel ship at range 1) | 12 puts down the Escape Pod, and the Phantom squad is due next round; 11 the Container |
| Cloak and Dagger | a tracking token: **Scan** | once 10, 11 and 12 are all out, the R&D Station's five emplacements go down there; 1-3 (with 4-6 players) a Docking Port: a Turbolaser and a TIE Phantom, brought in at once |
| Secure the Holonet Receiver | a Satellite Relay or Sensor Array: **Channel disabled** / **Channel destroyed**; on the spy's channel, **Slicer Techs scan** (the Slicer Techs at range 1) | a 12 for a disabled channel marks the spy's (the Inspection squad is due next round); the Slicer Techs draw until the 12 secures it |
| Defector | a Prototype TIE Defender: **Scan** / **Destroyed unscanned** | 1 is the Defector: she stops being an AI ship (unlocked, the clicking player's), and the other Prototypes strike at her; her own **Destroyed** item then fails the mission |

A holonet channel that has been drawn for is greyed out if it isn't the spy's, and the spy's is
tinted and highlighted gold (green once secured); a destroyed one goes dark.

The scanner is the clicking player's ship if it's at range 1, else the nearest Rebel ship that is.
"Next round" is the AI's round (the Turn Marker's). The bags come from the engine (`bags` in
`MissionData.lua`); the state is saved with the plan, and the items are given again when a save loads.
A ship's items come from its own menu: `Ship/CompositeBase.lua` asks `HotacMission_ShipMenu`.

## Where things come from

| Module | What it does |
| --- | --- |
| `MissionData.lua` | The missions, the Imperial pilot deck and the obstacle outlines, generated from the [xwing-hotac](https://github.com/ddfisher/xwing-hotac) play engine. Don't edit it: regenerate it. |
| `MissionPlan.lua` | A mission's setup as plain data: squads, obstacle layout, pieces, deployment. Pure Lua. |
| `MissionDraws.lua` | The missions' number bags and what scanning and drawing does, as plain data for `MissionSetup` to carry out. Pure Lua. |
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
  edge, about 9 mm inside the engine's 914.4 mm board (`Board.MAT_INSET`).
- Imperial ships are spawned as generic X-Wing pilots of their type (`Pieces.IMPERIAL_PILOTS`),
  with the Initiative, extra shields and hull their HOTAC pilot card gives them, through
  the Data Pad's spawn list (`buildSpawnList`) and the Spawner, with no X-Wing pilot card or
  dial, with no colour marks on their bases, and locked once in place. They're marked as
  set up (`finished_setup`, which placing a dial does for a player's ship), so their own
  right-click menu keeps the AI items when the ship rebuilds it. Typing `setup` in any
  ship's description does the same by hand. The first ship of each type to arrive puts its AI
  sheet (from the Imperial AI Sheets bag, `Pieces.AI_SHEETS`) out in a row north of the
  board. Allied ships keep their pilot cards and dials, south of the board.
- Pieces with no art (Refueling Station tiles, docking bay entrances, Nobody Home's
  crippled shuttle) are plain labelled markers.
