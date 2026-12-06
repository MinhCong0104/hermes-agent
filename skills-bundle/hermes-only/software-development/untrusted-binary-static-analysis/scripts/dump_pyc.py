"""Dump .pyc code objects: qualname, args, consts, names (+ dis with -f).
Run with the SAME Python version that built the pyc:
  uv run -q --python 3.14 --no-project python dump_pyc.py [-f] a.pyc b.pyc
ponytail: no decompiler for 3.13+; consts/names usually enough to rebuild flow.
"""
import marshal, sys, types, dis


def load(p):
    return marshal.loads(open(p, 'rb').read()[16:])


def walk(co, depth=0, full=False):
    pad = '  ' * depth
    print(f"{pad}== {co.co_qualname} (line {co.co_firstlineno}) args={co.co_varnames[:co.co_argcount]}")
    consts = [c for c in co.co_consts if isinstance(c, (str, bytes, int, float))]
    if consts:
        print(pad + '   consts:', repr(consts)[:1500])
    print(pad + '   names:', co.co_names)
    if full:
        dis.dis(co, depth=0)
    for c in co.co_consts:
        if isinstance(c, types.CodeType):
            walk(c, depth + 1, full)


full = '-f' in sys.argv
for p in [a for a in sys.argv[1:] if a != '-f']:
    print('#####', p)
    walk(load(p), full=full)
