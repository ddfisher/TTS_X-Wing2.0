# HotAC enemy AI

The Imperial AI follows the HotAC Campaign Book (pp. 17-23), as the
[xwing-hotac](https://github.com/ddfisher/xwing-hotac) play engine does
(`src/play/engine/ai.ts`, `formation.ts`, `movement.ts`).

## Playing with it

Right-click the table (not a ship) for the AI's round:

- **AI: activate next Initiative**: every AI ship at the lowest Initiative still
  to activate moves and takes its actions, one at a time, in the order of the
  numbers on their bases. AI ships go before Rebels of the same Initiative, so
  once it's done, the Rebels at that Initiative (and below) move, then press it
  again. When every AI ship has activated, the next press starts a new round.
- **AI: activate all**: every AI ship still to activate this round.
- **AI: new round**: start a new round without activating anything.
- **AI: attack next Initiative**: in the Engagement Phase, every AI ship at the
  highest Initiative still to attack makes its attack, in the order of the
  numbers on their bases. AI ships attack before Rebels of the same Initiative,
  so once it's done the Rebels at that Initiative (and down to the next AI
  Initiative) attack, then press it again.
- **AI: attack all**: every AI ship still to attack this round.

Right-click an AI ship for:

- **AI move and action** / **AI move only**: activate just that ship.
- **AI attack now**: just that ship attacks.
- **AI status**: its behaviour, formation, number and whether it has activated
  and attacked.
- **AI hit by Rebel**: it suffered damage from a Rebel ship, so its whole
  formation breaks (p23, condition 3). Collisions with Rebels are noticed
  automatically; damage isn't.

The chat explains each choice: the target, the table and roll, swerves, keeping
to the board.

## Setting a ship's behaviour

Mission setup does this for you. By hand, type into a ship's description:

| Command | Behaviour |
| --- | --- |
| `ai` | Make it an AI ship (Attack AI) |
| `ai attack` | Attack AI: the statcard's targeting |
| `ai strike <name>[, <name>...]` | Strike AI: pursues that target (a ship, or any object such as a station or token) and uses it for its moves and actions. With nothing left to pursue it flies as Attack AI. `strike <names>` still works too. |
| `ai escort <name>` | Escort AI: moves as Attack AI; after moving, if the escorted ship is at range 1 it Protects it (an evade token) instead of its other actions |
| `ai flee` / `ai flee north` (or `top`, `T`, ...) | Flee AI: heads for the nearest point of that edge (the nearest edge if none given) at the fastest speed for each bearing, and leaves by it |
| `ai flee <name>` | Flee toward an object (an escape area marker), leaving by the edge nearest it |
| `ai formation <id>` / `ai formation none` | Fly in formation with the other ships with that id |
| `ai number <n>` | The number on its base: activation order within an Initiative |
| `ai weapon <card> [charges]` | A weapon its Imperial pilot card gives it: Advanced Proton Torpedoes, Cluster Missiles, Concussion Missiles, Heavy Laser Cannon, Homing Missiles, Ion Cannon, Ion Pulse Missile, Plasma Torpedoes, Proton Rockets, Proton Torpedoes. Charges default to the card's (`ai weapon Cluster Missiles 4` for the TIE Advanced v1's); typing it again refills them. `ai weapon none` removes them all. |
| `ai status` | Show its settings |

Edges: `north`/`top`/`T` is +z, `south`/`bottom`/`B` is -z, `west`/`left`/`L`
is -x, `east`/`right`/`R` is +x, as for approach vectors.

The settings are stored on the ship as its `HotacAI` table and saved with the
game; `Global.call('SetHotacAI', { ship = obj, config = {...} })` sets them.
An Attack ship whose config has `hunting = <Rebel ship's name>` (Revenge's
Aces) targets that Rebel while it is in play, and the nearest ship otherwise.

## The rules it follows

- **Target**: by the statcard's priorities. "Nearest" is the nearest range band,
  then distance, then the one most nearly ahead; touching ships are ignored
  unless nothing else is in range, and then count as range 1 behind (p19).
- **Maneuver**: the table for the target's direction and range band; range 1-2
  closing, range 3 or a target flying away, range 4+, or the stressed table
  (p20). Ionized ships fly a blue 1 straight.
- **Board edges**: a maneuver that would leave the board becomes the most similar
  one that stays on; with none, the ship is destroyed (p21). Flee AI may leave
  by its own edge.
- **Obstacles**: swerve 45° once, at the same speed or the closest on the dial,
  toward the target; if that still hits, fly the original (p21). No swerving
  when it starts on an obstacle.
- **Red maneuvers**: no stress, but no actions (p20).
- **Formations**: the first of a formation to activate chooses the target and
  maneuver; the rest fly the same one, swerving on their own. A stressed ship
  that can't fly a red one rolls on its stressed table. Once the whole formation
  has moved, ships out of range 1 of the rest, or facing a different way from
  most of it, break off; a collision with a Rebel breaks the whole formation
  (p23).

### Attacks (p22)

- **Target**: the statcard's attack priorities: "the ship it has locked, then
  the nearest enemy" for the TIE Advanced x1, Bomber, Defender and VT-49, "the
  nearest enemy" for the rest. Nearest is the attack's range band, then
  distance, then the one most nearly ahead. Strike AI fires on its objective
  unless it has a range 1 shot at something else (p19); a hunting Ace attacks
  the Rebel it hunts when it can. Touching ships (range 0) can't be attacked.
- **Weapon**: the one with the most red dice against that target (+1 at range
  1, a little less at range 3 or obstructed, for the defender's extra die); on a
  tie its torpedo, missile or cannon before its primary weapon. Primary weapons
  come from the ship's printed stats (`AiShipStats.lua`, generated by
  `tools/gen_ship_stats.py` from the pilot builder's card data); turrets fire
  where their arc indicator points. Ordnance needs its lock or focus and a
  charge; the charges are counted and saved with the ship.
- **Can't attack**: cloaked, disarmed, or on an asteroid.
- **Dice**: the weapon's value, +1 at range 1 (not ordnance), +1 for the TIE
  Advanced x1's Advanced Targeting Computer against a locked defender, -1 for
  a deplete token. Then, as p22 says: a lock on the defender rerolls every
  blank, and every focus result too if it has no focus token; a focus token
  turns every focus result into a hit; then a calculate token for each focus
  result left. Then the weapon's own effect (Proton Torpedoes' hit to crit, the
  Heavy Laser Cannon's crits to hits, the Advanced Targeting Computer's crit).
  The tokens it spends are taken off the table: its lock token comes off the
  defender.
- **Defense**: the chat says how many defense dice the defender rolls (its
  printed agility, +1 at range 3 for a non-ordnance weapon, +1 obstructed). The
  players roll them, modify them and deal the damage as usual. Ion and Plasma
  weapons, and the cards whose effects the players resolve (Cluster Missiles'
  second attack, Concussion and Homing Missiles), say what to do.

Not yet: the statcards' flee threshold and Hyperspace maneuver (a Flight Group
Alpha rule HotAC doesn't use); the AI rolling its own defense dice; Force
charges; the elite pilot abilities that change attacks (Howlrunner, Predator,
Mauler Mithel...) and faceup damage cards on AI ships (Weapons Failure,
Blinded Pilot), which the table doesn't track.

## Code

- `AiController.lua`: an activation, start to finish, through a `world` interface
- `AiAttack.lua`, `AiWeapons.lua`, `AiShipStats.lua`: an attack, through the same `world`
- `AiManeuver.lua`, `AiGeometry.lua`, `AiFormation.lua`, `AiActivation.lua`,
  `AiTargeting.lua`, `AiBehaviour.lua`: the rules, in plain Lua
- `BehaviourDB.lua`: the statcards' maneuver tables and action priorities
- `Global.lua` `AIModule`: the `world` for the real table, and carrying out the plan

Tests run outside TTS: `cd TTS_xwing/src && lua5.2 Test/HotAC/AI/RunAiTests.lua`
(or the offline runner in `Test/Offline`, which also runs `AiGlobal_spec.lua`
against Global.lua itself).
