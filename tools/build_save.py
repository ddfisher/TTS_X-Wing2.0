#!/usr/bin/env python3
"""Build a Tabletop Simulator save from the Lua/XML in this checkout.

Takes a base save (by default older_versions/TS_Save_110.json), and for every
script in it that was bundled by the VSCode "Tabletop Simulator Lua" extension
(luabundle), re-bundles the script from the local source files, the same way
Ctrl+Alt+S does. XmlUI blocks of the form
    <!-- include Foo.xml --> ... <!-- include Foo.xml -->
are refreshed from the local files too. Objects, positions and everything else
come from the base save unchanged.

The result can be dropped straight into the TTS Saves folder, e.g.

    python3 tools/build_save.py --name "HotAC PR 1" \
        --out "%USERPROFILE%/Documents/My Games/Tabletop Simulator/Saves/HotAC_PR1.json"

Modules that are not found locally (such as the extension's own
"vscode/console" helpers) keep the code they had in the base save.
Needs only Python 3.8+; no third-party packages.
"""

import argparse
import json
import os
import re
import sys
import time
from datetime import datetime

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_BASE = os.path.join(REPO, "older_versions", "TS_Save_110.json")
SEARCH_ROOTS = []


def set_repo(repo):
    global REPO
    REPO = os.path.abspath(repo)
    # Same roots the VSCode extension is pointed at; earlier roots win.
    SEARCH_ROOTS[:] = [os.path.join(REPO, "TTS_xwing", "src"), REPO, os.path.join(REPO, "TTS_lib")]


set_repo(REPO)
LUA_EXTS = [".ttslua", ".lua"]

HEADER_RE = re.compile(
    r'__bundle_register\("((?:[^"\\]|\\.)*)", function\(require, _LOADED, __bundle_register, __bundle_modules\)\r?\n'
)
ROOT_RE = re.compile(r'"rootModuleName":"([^"]+)"')


# ---------------------------------------------------------------- file lookup
_dir_cache = {}


def _listdir_lower(path):
    if path not in _dir_cache:
        try:
            _dir_cache[path] = {n.lower(): n for n in os.listdir(path)}
        except OSError:
            _dir_cache[path] = {}
    return _dir_cache[path]


def find_ci(root, rel_parts):
    """Case-insensitive path lookup (the mod was written on Windows)."""
    path = root
    for part in rel_parts:
        real = _listdir_lower(path).get(part.lower())
        if real is None:
            return None
        path = os.path.join(path, real)
    return path


def resolve_module(name):
    rel = name.replace(".", "/").split("/")
    for root in SEARCH_ROOTS:
        for ext in LUA_EXTS:
            p = find_ci(root, rel[:-1] + [rel[-1] + ext])
            if p and os.path.isfile(p):
                return p
    return None


def resolve_xml(name):
    for root in SEARCH_ROOTS:
        p = find_ci(root, name.replace("\\", "/").split("/"))
        if p and os.path.isfile(p):
            return p
    return None


def read_text(path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        return f.read()


# ------------------------------------------------------------- lua scanning
def strip_comments(src):
    """Return src with comments removed (strings kept), for finding requires."""
    out = []
    i, n = 0, len(src)
    long_open = re.compile(r"\[(=*)\[")
    while i < n:
        c = src[i]
        if c == "-" and src.startswith("--", i):
            m = long_open.match(src, i + 2)
            if m:
                end = src.find("]" + m.group(1) + "]", m.end())
                i = n if end < 0 else end + len(m.group(1)) + 2
            else:
                end = src.find("\n", i)
                i = n if end < 0 else end
            continue
        if c in "\"'":
            j = i + 1
            while j < n and src[j] != c and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            out.append(src[i:j + 1])
            i = j + 1
            continue
        if c == "[":
            m = long_open.match(src, i)
            if m:
                end = src.find("]" + m.group(1) + "]", m.end())
                end = n if end < 0 else end + len(m.group(1)) + 2
                out.append(" ")  # long string: not code
                i = end
                continue
        out.append(c)
        i += 1
    return "".join(out)


REQUIRE_RE = re.compile(r"""(?<![\w.:])require\s*\(?\s*(["'])([^"'\n]+)\1""")


def find_requires(src):
    return [m.group(2) for m in REQUIRE_RE.finditer(strip_comments(src))]


# ------------------------------------------------------------ bundle parsing
def parse_bundle(script):
    """-> (prelude, root_name, {name: body}) or None if not a luabundle script."""
    m = ROOT_RE.search(script[:300])
    if not m:
        return None
    root = m.group(1)
    headers = list(HEADER_RE.finditer(script))
    if not headers:
        return None
    prelude = script[:headers[0].start()]
    tail = script.rfind("return __bundle_require(")
    modules = {}
    for k, h in enumerate(headers):
        end = headers[k + 1].start() if k + 1 < len(headers) else tail
        body = script[h.end():end]
        body = re.sub(r"\r?\nend\)\r?\n$", "", body)
        modules[h.group(1)] = body
    if root not in modules:
        return None
    return prelude, root, modules


def lua_str(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


class Bundler:
    def __init__(self):
        self.cache = {}       # module name -> local source or None
        self.missing = set()  # names kept from the base save
        self.unresolved = set()

    def local_source(self, name):
        if name not in self.cache:
            p = resolve_module(name)
            self.cache[name] = read_text(p) if p else None
        return self.cache[name]

    def rebundle(self, script):
        parsed = parse_bundle(script)
        if parsed is None:
            return script, False
        prelude, root, base_mods = parsed
        order, bodies = [], {}
        queue = [root]
        while queue:
            name = queue.pop(0)
            if name in bodies:
                continue
            if name == root:
                body = base_mods[root]  # object's own stub, e.g. require("Global")
            else:
                body = self.local_source(name)
                if body is None:
                    if name in base_mods:
                        self.missing.add(name)
                        body = base_mods[name]
                    else:
                        # luabundle would fail here too; leave the require to TTS
                        self.unresolved.add(name)
                        continue
            bodies[name] = body
            order.append(name)
            queue.extend(find_requires(body))
        parts = [prelude]
        for name in order:
            parts.append(
                '__bundle_register("%s", function(require, _LOADED, __bundle_register, __bundle_modules)\n'
                % lua_str(name)
            )
            parts.append(bodies[name])
            parts.append("\nend)\n")
        parts.append('return __bundle_require("%s")' % lua_str(root))
        out = "".join(parts)
        return out, out != script


def bundle_prelude(objs):
    """luabundle's loader code, taken from any bundled script in the save, with {ROOT} for the root name."""
    for o in objs:
        parsed = parse_bundle(o.get("LuaScript") or "")
        if parsed:
            prelude, root, _ = parsed
            return prelude.replace('"rootModuleName":"%s"' % root, '"rootModuleName":"{ROOT}"', 1)
    raise SystemExit("no bundled script in the base save to copy the loader from")


# ---------------------------------------------------------------- xml include
XML_INC_RE = re.compile(r"<!-- include (\S+) -->")


def refresh_xml(xml, warn):
    def repl(block):
        name = block.group(1)
        p = resolve_xml(name)
        if not p:
            warn.add(name)
            return block.group(0)
        return "<!-- include %s -->\n%s\n<!-- include %s -->" % (name, read_text(p), name)

    pattern = re.compile(r"<!-- include (\S+) -->.*?<!-- include \1 -->", re.S)
    return pattern.sub(repl, xml)


# -------------------------------------------------------------------- driver
def walk(objs):
    for o in objs:
        yield o
        yield from walk(o.get("ContainedObjects") or [])
        for st in (o.get("States") or {}).values():
            yield from walk([st])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=REPO, help="checkout to take the Lua/XML from (default: this one)")
    ap.add_argument("--base", default=DEFAULT_BASE, help="base save JSON (default: %(default)s)")
    ap.add_argument("--out", help="output save path (default: build/XWing_<branch>.json in the repo)")
    ap.add_argument("--drop", action="append", default=[], metavar="GUID",
                    help="leave out the top-level object with this GUID (repeatable)")
    ap.add_argument("--bundle", action="append", default=[], metavar="NAME=MODULE",
                    help="give every object with this Nickname a script bundled from MODULE (e.g. "
                         "'StarViper Mk.II roll token=Ship.Maneuver.StarViperMkIIRollGizmo'), for objects "
                         "whose saved script is a plain copy rather than a bundle (repeatable)")
    ap.add_argument("--name", help="SaveName shown in TTS (default: base name + current git branch)")
    args = ap.parse_args()
    set_repo(args.repo)

    with open(args.base, encoding="utf-8-sig") as f:
        save = json.load(f)

    if args.drop:
        drop = set(args.drop)
        kept = [o for o in save.get("ObjectStates", []) if o.get("GUID") not in drop]
        missing = sorted(drop - {o.get("GUID") for o in save.get("ObjectStates", [])})
        save["ObjectStates"] = kept
        if missing:
            print("  WARNING: no top-level object with GUID " + ", ".join(missing))
        print("  dropped %d object(s)" % (len(drop) - len(missing)))

    b = Bundler()
    xml_warn = set()
    changed = 0
    targets = [save] + list(walk(save.get("ObjectStates", [])))
    if args.bundle:
        prelude = bundle_prelude(targets)
        for spec in args.bundle:
            nick, _, module = spec.partition("=")
            if not module or b.local_source(module) is None:
                print("  WARNING: --bundle %s: module not found locally" % spec)
                continue
            hits = [o for o in targets if o.get("Nickname") == nick]
            for o in hits:
                root = "%s.%s.lua" % (nick, o.get("GUID", "000000"))
                o["LuaScript"] = (
                    prelude.replace("{ROOT}", lua_str(root))
                    + '__bundle_register("%s", function(require, _LOADED, __bundle_register, __bundle_modules)\n'
                    % lua_str(root)
                    + 'require("%s")\n\nend)\nreturn __bundle_require("%s")' % (lua_str(module), lua_str(root))
                )
            print("  --bundle %s: %d object(s)" % (nick, len(hits)))
    for o in targets:
        if o.get("LuaScript"):
            new, did = b.rebundle(o["LuaScript"])
            if did:
                changed += 1
                o["LuaScript"] = new
        if o.get("XmlUI") and "<!-- include " in o["XmlUI"]:
            o["XmlUI"] = refresh_xml(o["XmlUI"], xml_warn)

    branch = ""
    head = os.path.join(REPO, ".git", "HEAD")
    if os.path.isfile(head):
        ref = open(head).read().strip()
        branch = ref.rsplit("/", 1)[-1] if ref.startswith("ref:") else ref[:8]
    save["SaveName"] = args.name or ("%s (%s)" % (save.get("SaveName", "X-Wing"), branch or "local"))
    save["EpochTime"] = int(time.time())
    save["Date"] = datetime.now().strftime("%m/%d/%Y %I:%M:%S %p")

    if not args.out:
        args.out = os.path.join(REPO, "build", "XWing_%s.json" % re.sub(r"[^\w.-]", "_", branch or "local"))
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(save, f, indent=2, ensure_ascii=False)

    print("Wrote %s (\"%s\")" % (args.out, save["SaveName"]))
    print("  %d scripts rebuilt from local source" % changed)
    if b.missing:
        print("  kept from base save (not in repo): " + ", ".join(sorted(b.missing)))
    if b.unresolved:
        print("  WARNING: required but not found anywhere: " + ", ".join(sorted(b.unresolved)))
    if xml_warn:
        print("  WARNING: XML includes not found locally: " + ", ".join(sorted(xml_warn)))
    return 1 if b.unresolved else 0


if __name__ == "__main__":
    sys.exit(main())
