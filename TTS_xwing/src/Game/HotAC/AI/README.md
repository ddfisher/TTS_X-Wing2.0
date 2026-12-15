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

Moving the Turn Marker to the next turn also starts that AI round (unless the
AI has already started it itself). Picking the marker up and putting it back
in the same place doesn't count as a new turn. Resetting the marker's counter
and dropping it on turn 1 starts a new game: the AI goes back to round 1 and
forgets its formations' choices and the ships that fled.

Right-click an AI ship for:

- **AI move and action** / **AI move only**: activate just that ship.
- **AI status**: its behaviour, number and whether it has activated, then its
  formation: the formation's ships, its leader (the lowest number, which
  chooses the maneuver), this ship's place in it, the maneuver and target
  chosen this round, and a warning if, as it stands, it would break off. For a
  ship that has left its formation: which one, when and why.
- **AI hit by Rebel**: it suffered damage from a Rebel ship, so its whole
  formation breaks (p23, condition 3). Collisions with Rebels are noticed
  automatically; damage isn't.
- **AI rejoin formation**: puts a ship that broke formation by accident (a
  model nudged on the table, a mistaken "AI hit by Rebel") back in the
  formation it left. If the whole formation broke at once, it all rejoins; if
  the ship would otherwise be alone (a pair that broke up), the ships that left
  that round rejoin with it. A ship turned up to 15° off its formation's heading
  is turned back in line; anything else that would still break it off (out of
  range 1) is named in the chat, for you to move it back into place.

The chat gives one line per AI ship: its name, behaviour and formation, what
it's after in red (its target, or "flies in formation" for a ship flying its
formation's maneuver), and anything players should know, such as swerving
round an obstacle or keeping to the board. To also see how it chose (arcs, ranges, tables and rolls), the host
can type `/execute AIModule.verbose = true` in the chat.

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

Not yet: the statcards' flee threshold and Hyperspace maneuver (a Flight Group
Alpha rule HotAC doesn't use), and the AI's attacks.

## Code

- `AiController.lua`: an activation, start to finish, through a `world` interface
- `AiManeuver.lua`, `AiGeometry.lua`, `AiFormation.lua`, `AiActivation.lua`,
  `AiTargeting.lua`, `AiBehaviour.lua`: the rules, in plain Lua
- `BehaviourDB.lua`: the statcards' maneuver tables and action priorities
- `Global.lua` `AIModule`: the `world` for the real table, and carrying out the plan

Tests run outside TTS: `cd TTS_xwing/src && lua5.2 Test/HotAC/AI/RunAiTests.lua`
(or the offline runner in `Test/Offline`, which also runs `AiGlobal_spec.lua`
against Global.lua itself).
