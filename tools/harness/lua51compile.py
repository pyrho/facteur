"""lua51compile.py -- compile a Lua file with a REAL Lua 5.1 compiler (lupa's bundled lua51).

fengari (the harness VM) is Lua 5.3 and never trips Lua 5.1's compile limits, so this is the check that
would have caught QM-009's 62-upvalue Main:Build ("function at line N has more than 60 upvalues").
It only COMPILES (load), never runs the addon.   Usage: python3 lua51compile.py file.lua [...]
Needs:  python3 -m pip install --target <dir> lupa   and  PYTHONPATH=<dir>.
"""
import sys

try:
    from lupa import lua51
except Exception as e:  # pragma: no cover
    print("lupa lua51 unavailable: %s" % e)
    sys.exit(2)

lua = lua51.LuaRuntime()
version = lua.eval("_VERSION")
try_compile = lua.eval(
    "function(src, name) local f, e = loadstring(src, name); if f then return true, '' end return false, e end"
)
bad = 0
for path in sys.argv[1:]:
    with open(path, "rb") as fh:
        src = fh.read().decode("utf-8")
    ok, err = try_compile(src, "=" + path.replace("\\", "/").split("/")[-1])  # type: ignore[misc]
    if ok:
        print("ok   %s compiles under %s" % (path, version))
    else:
        bad += 1
        print("FAIL %s :: %s" % (path, err))
sys.exit(1 if bad else 0)
