// Exports the HOTAC Mission Pack's missions from the xwing-hotac play engine
// (https://github.com/ddfisher/xwing-hotac, src/play/engine) to a Lua table
// for the mod's mission setup: TTS_xwing/src/Game/HotAC/Mission/MissionData.lua.
//
// Usage (Node 22.18 or later, which runs TypeScript as is):
//   cd <xwing-hotac checkout> && npm ci        (the engine's card loader needs its node_modules)
//   node tools/hotac/export-missions.ts <xwing-hotac checkout> [output.lua]
//
// What it writes, for each mission (in campaign order: the introduction, then each story arc by part):
//   * the mission's own data as the engine has it: vectors, setup areas, obstacle rules, squad
//     tables, objectives, special rules, victory and defeat text;
//   * `pieces`: what the mission's setup puts on the board besides obstacles and Imperial squads
//     (emplacements, allied ships, tokens), for each player count 1-6. These come from running the
//     engine's own setup (newGame) with several seeds; only pieces every seed puts in the same
//     place are kept. The few that are placed at random (Tread Softly's minefields, Disable Sensor
//     Net's beacons, the tracking tokens in the ion clouds) are left to the mod's Lua, which places
//     them by the same rules; `random` names them, and this script fails if a mission places
//     something at random that the Lua doesn't know about.
//   * `scripted`: a mission whose setup script builds Imperial squads its squad tables don't have
//     (Revenge's Aces), which the Lua builds itself; this script fails on one it doesn't know.
//   * `bags`: the Mission Pack's draw bags of number tokens the mission's setup fills, for each player
//     count 1-6 (sorted), and `draws`, the Lua's rule for what scanning and drawing does in that
//     mission (MissionDraws.lua); this script fails on a mission with a bag the Lua doesn't know.
// Plus the Imperial pilot deck, the AI statcards' ship types, the emplacements' stats, and the
// obstacle outlines.
//
// Nothing here is edited by hand in the output: change the engine, then run this again.
import { execFileSync } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = resolve(process.argv[2] ?? '');
if (!process.argv[2]) {
  console.error('usage: node tools/hotac/export-missions.ts <xwing-hotac checkout> [output.lua]');
  process.exit(2);
}
const out = resolve(process.argv[3] ?? join(import.meta.dirname, '../../TTS_xwing/src/Game/HotAC/Mission/MissionData.lua'));
const engine = (file: string) => import(pathToFileURL(join(root, 'src/play/engine', file)).href);

const { newGame } = await engine('engine.ts');
const { CAMPAIGN_MISSIONS, MISSION_ARCS } = await engine('campaign/index.ts');
const { MISSION_CARDS } = await engine('campaign/deck.ts');
const { PILOT_DECK } = await engine('imperial.ts');
const { AI_CARDS } = await engine('ai-cards.ts');
const { ASTEROIDS, DEBRIS } = await engine('tts-obstacles.ts');
const { ION_CLOUDS } = await engine('ion-clouds.ts');
const { BOARD } = await engine('geometry.ts');
const { GRID } = await engine('areas.ts');
const { addEmplacement } = await engine('mission-kit.ts');

const require = createRequire(join(root, 'test/play/'));
require('coffeescript/register');
const cards = require(join(root, 'test/helpers/load-cards.coffee'))();

let revision = 'unknown';
try {
  revision = execFileSync('git', ['-C', root, 'rev-parse', 'HEAD'], { encoding: 'utf8' }).trim();
} catch {
  // not a git checkout
}

/** Missions whose setup places pieces at random; the Lua places these itself (MissionPlan.lua). */
const RANDOM_SETUPS: Record<string, string> = {
  'tread-softly': 'minefield-mesh',
  'sensor-net': 'asteroid-beacons',
  'needle-haystack': 'cloud-tracking-tokens',
  'cloak-dagger': 'cloud-tracking-tokens',
};

/** Missions whose setup fills a number bag to draw from in play; the Lua's rule for each (MissionDraws.lua). */
const DRAWS: Record<string, string> = {
  // scan a tracking token, draw: 12 the Escape Pod (the Phantom squad comes next turn), 11 the Container
  'needle-haystack': 'escape-pod',
  // scan a signal token, draw: 10-12 the R&D Station once all three are out, 1-3 a Docking Port and a TIE Phantom
  'cloak-dagger': 'rd-station',
  // disable or destroy a holonet channel, draw: 12 is the spy's channel; the Slicer Techs scan it to secure it
  'secure-holonet': 'holonet',
  // scan a Prototype TIE Defender, draw: 1 is the Defector
  defector: 'defector',
};

/** Missions whose setup script builds Imperial squads the squad tables don't have; the Lua builds these itself. */
const SCRIPTED_SQUADS: Record<string, string> = {
  // Revenge: one Elite TIE Interceptor per player, each hunting a Rebel and arriving at its own vector in round 1
  revenge: 'aces',
};

const SEEDS = [3, 17, 99, 1234];
const round = (n: number, places = 1): number => Math.round(n * 10 ** places) / 10 ** places;

// What a mission's setup puts down, as plain records

const EMPLACEMENT_TYPES: Record<string, string> = { T: 'turbolaser', S: 'shield', F: 'fuel', A: 'sensor', C: 'command', G: 'cargo', B: 'beacon', R: 'relay' };

type Piece = Record<string, unknown>;

const piecesOf = (g: any): Piece[] => {
  const out: Piece[] = [];
  for (const s of g.ships) {
    if (s.rebel) continue;
    // Imperial squads are the Lua's to build and place; minefields come from the obstacle rules
    if (s.ai && !s.art) continue;
    if (s.art === 'minefield') continue;
    const pose = { x: round(s.pose.x), y: round(s.pose.y), h: round(s.pose.h) };
    if (s.ally) {
      out.push({
        kind: 'ally',
        id: s.id,
        name: s.name,
        ship: s.shipType,
        init: s.init,
        ...pose,
        hull: s.maxHull,
        shields: s.maxShields,
        agility: s.agility,
        flown: s.ally.behaviour === 'player',
        placedByPlayers: !!g.data?.[`placeAlly:${s.id}`],
      });
    } else if (s.art) {
      const type = EMPLACEMENT_TYPES[s.short];
      if (!type) throw new Error(`${g.mission.id}: ${s.name} is an emplacement of no known type (${s.short})`);
      out.push({ kind: 'emplacement', type, name: s.name, side: s.side, ...pose, hull: s.maxHull, shields: s.maxShields, agility: s.agility });
    } else {
      out.push({ kind: 'ship', name: s.name, ship: s.shipType, side: s.side, ...pose, hull: s.maxHull, shields: s.maxShields, agility: s.agility });
    }
  }
  for (const m of g.markers ?? []) {
    out.push({ kind: 'marker', id: m.id, markerKind: m.kind, label: m.label, title: m.title, x: round(m.x), y: round(m.y), r: m.r != null ? round(m.r) : undefined });
  }
  for (const o of g.obstacles) {
    // obstacles from the mission's obstacle rules are laid out by the Lua
    if (/^o\d+$/.test(o.id) || /^mine\d+$/.test(o.id)) continue;
    out.push({ kind: 'obstacle', id: o.id, type: o.type, poly: o.poly.map((p: any) => ({ x: round(p.x), y: round(p.y) })) });
  }
  return out;
};

const key = (p: Piece) => JSON.stringify(p);

const rebels = (n: number) => Array.from({ length: n }, (_, i) => ({ name: `Rebel ${i + 1}`, ship: 'X-Wing', init: 3, upgrades: [] }));

/** The pieces every seed puts in the same place, for this many players; and whether any were left out. */
/** The number bags a game's setup filled: { key: numbers, sorted }. */
const bagsOf = (g: any): Record<string, number[]> => {
  const out: Record<string, number[]> = {};
  for (const [k, v] of Object.entries(g.data ?? {})) {
    if (k.startsWith('bag:')) out[k.slice(4)] = (v as number[]).slice().sort((a, b) => a - b);
  }
  return out;
};

const fixedPieces = (mission: any, players: number): { pieces: Piece[]; random: boolean; firstWave: string[]; scripted: string[]; bags: Record<string, number[]> } => {
  const runs = SEEDS.map((seed) => newGame({ mission, rebels: rebels(players), cards, seed }));
  const lists = runs.map(piecesOf);
  const common = lists[0].filter((p) => lists.every((l) => l.some((q) => key(q) === key(p))));
  const random = lists.some((l) => l.length !== common.length);
  // the squads the engine has on the board at setup
  const firstWave = [...new Set(runs[0].ships.filter((s: any) => s.ai && !s.art && s.status === 'active').map((s: any) => s.ai.squad as string))];
  // squads, on the board or in reserve, that the mission's squad tables don't have
  const tables = new Set(mission.squads.map((s: any) => s.name));
  const scripted = [...new Set(runs[0].ships.filter((s: any) => s.ai && !s.art && !tables.has(s.ai.squad)).map((s: any) => s.ai.squad as string))];
  const bags = bagsOf(runs[0]);
  if (runs.some((g) => key(bagsOf(g)) !== key(bags))) throw new Error(`${mission.id} (${players} players): its number bags differ from game to game`);
  return { pieces: common, random, firstWave, scripted, bags };
};

// The export

const areaOf = (a: any) => ('rect' in a ? { rect: a.rect } : 'circle' in a ? { circle: a.circle } : { poly: a.poly.map((p: any) => ({ x: round(p.x), y: round(p.y) })) });
const roundRect = (r: any) => ({ x: round(r.x), y: round(r.y), w: round(r.w), h: round(r.h) });
const roundArea = (a: any) => {
  const x = areaOf(a) as any;
  if (x.rect) x.rect = roundRect(x.rect);
  if (x.circle) x.circle = { x: round(x.circle.x), y: round(x.circle.y), r: round(x.circle.r) };
  return x;
};

const missionOut = (m: any) => {
  const card = MISSION_CARDS.find((c: any) => c.id === m.id);
  const arc = MISSION_ARCS.find((a: any) => a.missions.some((x: any) => x.id === m.id));
  const pieces: Record<number, Piece[]> = {};
  const bags: Record<number, Record<string, number[]>> = {};
  let random = false;
  for (let players = 1; players <= 6; players++) {
    const r = fixedPieces(m, players);
    pieces[players] = r.pieces;
    if (Object.keys(r.bags).length) bags[players] = r.bags;
    random ||= r.random;
    // the engine's setup puts the 'setup' squads on the board and nothing else: the Lua does the same
    const expected = m.squads.filter((s: any) => s.arrival === 'setup').map((s: any) => s.name);
    const placedAtSetup = r.firstWave;
    const notPlaced = expected.filter((s: string) => !placedAtSetup.includes(s));
    const extra = placedAtSetup.filter((s: string) => !expected.includes(s));
    // a squad table can have no ships for this many players
    if (extra.length) throw new Error(`${m.id} (${players} players): the setup script brings in ${extra.join(', ')}, which the Lua would leave in reserve`);
    void notPlaced;
    if (r.scripted.length && !SCRIPTED_SQUADS[m.id]) throw new Error(`${m.id} (${players} players): the setup script builds ${r.scripted.join(', ')}, and the Lua has no rule for them (SCRIPTED_SQUADS)`);
  }
  if (random && !RANDOM_SETUPS[m.id]) throw new Error(`${m.id}: its setup places pieces at random, and the Lua has no rule for them (RANDOM_SETUPS)`);
  const hasBags = Object.keys(bags).length > 0;
  if (hasBags && !DRAWS[m.id]) throw new Error(`${m.id}: its setup fills a number bag, and the Lua has no rule for drawing from it (DRAWS)`);
  if (!hasBags && DRAWS[m.id]) throw new Error(`${m.id}: DRAWS has a rule for it, but its setup fills no number bag`);
  const o = m.obstacles;
  return {
    id: m.id,
    name: m.name,
    page: m.page,
    arc: arc?.name,
    part: card?.part,
    start: card?.start,
    requires: card?.requires,
    summary: m.summary,
    briefing: m.briefing,
    setupHint: m.setupHint,
    territory: m.territory,
    turnLimit: m.turnLimit,
    rebelSetup: roundRect(m.rebelSetup),
    rebelAreas: m.rebelArea?.map(roundArea),
    rebelHeading: m.rebelHeading,
    rebelHeadings: m.rebelHeadings,
    escapeEdges: m.escapeEdges,
    closedEdges: m.closedEdges,
    areas: m.areas?.map((a: any) => ({ area: roundArea(a.area), label: a.label, kind: a.kind })),
    vectors: Object.entries(m.vectors).map(([name, v]: [string, any]) => ({ name, x: round(v.x), y: round(v.y), h: round(v.h) })),
    obstacles: {
      area: roundRect(o.area),
      asteroids: o.asteroids,
      debris: o.debris,
      gas: o.gas ?? 0,
      mines: o.mines ?? 0,
      mineOwner: o.mineOwner,
      ionStorm: o.ionStorm,
      spacing: o.spacing,
      edge: o.edge != null ? round(o.edge) : undefined,
      polys: o.polys?.map((poly: any) => poly.map((p: any) => ({ x: round(p.x), y: round(p.y) }))),
      avoid: o.avoid?.map(roundArea),
    },
    squads: m.squads.map((s: any) => ({
      name: s.name,
      arrival: s.arrival,
      vectors: Array.isArray(s.vector) ? s.vector : [s.vector],
      ai: s.ai,
      fleeEdge: s.fleeEdge,
      noCard: s.noCard,
      notTypes: s.notTypes,
      columns: s.columns.map((col: any) => col.map((e: any) => ({ op: e.op, ship: e.ship, count: e.count, elite: e.elite, minInit: e.minInit, shields: e.shields }))),
    })),
    objectives: m.objectives.map((x: any) => ({ label: x.label, kind: x.kind, text: x.text, xp: x.xp, required: x.required, squad: x.squad })),
    specialRules: m.specialRules,
    victory: m.victory,
    defeat: m.defeat,
    noHyperspace: m.noHyperspace,
    random: RANDOM_SETUPS[m.id],
    scripted: SCRIPTED_SQUADS[m.id],
    draws: DRAWS[m.id],
    bags: hasBags ? bags : undefined,
    pieces,
  };
};

const missions = MISSION_ARCS.flatMap((a: any) => a.missions).map(missionOut);
if (missions.length !== CAMPAIGN_MISSIONS.length) throw new Error('A campaign mission is in no story arc');

const abilities = (list: any[]) => list.map((a) => ({ name: a.name, text: a.text, note: a.note }));
const data = {
  source: `ddfisher/xwing-hotac@${revision}`,
  board: BOARD,
  grid: round(GRID, 3),
  missions,
  pilotDeck: PILOT_DECK.map((p: any) => ({
    id: p.id,
    card: p.card,
    ship: p.ship,
    number: p.number,
    basic: { init: p.basic.init, abilities: abilities(p.basic.abilities) },
    elite: { init: p.elite.init, abilities: abilities(p.elite.abilities) },
    tiers: p.tiers.map((t: any) => ({ minInit: t.minInit, init: t.init, abilities: abilities(t.abilities) })),
  })),
  aiCards: Object.values(AI_CARDS)
    .map((c: any) => ({ id: c.id, name: c.name, ship: c.ship, size: (cards.ships[c.ship]?.base ?? 'Small').toLowerCase() }))
    .sort((a: any, b: any) => a.id.localeCompare(b.id)),
  emplacements: Object.fromEntries(
    ['turbolaser', 'shield', 'fuel', 'sensor', 'command', 'cargo', 'beacon', 'relay'].map((type) => {
      const e = addEmplacement({ ships: [] }, type, { x: 0, y: 0 });
      return [type, { name: e.name, hull: e.maxHull, shields: e.maxShields, agility: e.agility }];
    }),
  ),
  shapes: {
    asteroid: ASTEROIDS.map((s: any) => ({ name: s.name, poly: s.poly })),
    debris: DEBRIS.map((s: any) => ({ name: s.name, poly: s.poly })),
    gas: ION_CLOUDS.map((s: any, i: number) => ({ name: `cloud-${i + 1}`, edge: s.edge, poly: s.poly })),
  },
};

// Lua

const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/;
const LUA_WORDS = new Set(['and', 'break', 'do', 'else', 'elseif', 'end', 'false', 'for', 'function', 'goto', 'if', 'in', 'local', 'nil', 'not', 'or', 'repeat', 'return', 'then', 'true', 'until', 'while']);
const str = (s: string) => `"${s.replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n')}"`;
const num = (n: number) => (Number.isInteger(n) ? String(n) : String(round(n, 3)));

const lua = (v: unknown, indent = ''): string => {
  if (v === null || v === undefined) return 'nil';
  if (typeof v === 'string') return str(v);
  if (typeof v === 'number') return num(v);
  if (typeof v === 'boolean') return String(v);
  const inner = indent + '  ';
  if (Array.isArray(v)) {
    if (v.length === 0) return '{}';
    const items = v.map((x) => lua(x, inner));
    const flat = `{ ${items.join(', ')} }`;
    if (flat.length <= 100 && !flat.includes('\n')) return flat;
    return `{\n${items.map((x) => inner + x).join(',\n')},\n${indent}}`;
  }
  const entries = Object.entries(v as Record<string, unknown>).filter(([, x]) => x !== undefined && x !== null);
  if (entries.length === 0) return '{}';
  const items = entries.map(([k, x]) => {
    const name = /^\d+$/.test(k) ? `[${k}]` : IDENT.test(k) && !LUA_WORDS.has(k) ? k : `[${str(k)}]`;
    return `${name} = ${lua(x, inner)}`;
  });
  const flat = `{ ${items.join(', ')} }`;
  if (flat.length <= 100 && !flat.includes('\n')) return flat;
  return `{\n${items.map((x) => inner + x).join(',\n')},\n${indent}}`;
};

const header = `-- Generated by tools/hotac/export-missions.ts from ${data.source}. Do not edit.
-- The HOTAC Mission Pack's missions, the Imperial pilot deck and the obstacle outlines, as the
-- xwing-hotac play engine has them. Distances are mm on the ${BOARD} mm board: x from the west
-- edge, y from the north edge; headings are degrees clockwise from north.
`;
writeFileSync(out, `${header}\nreturn ${lua(data)}\n`);
console.error(`Wrote ${missions.length} missions, ${data.pilotDeck.length} pilot cards to ${out}`);
