#!/usr/bin/env python3
"""Check a text netlist and turn it into structural Verilog.

usage: netlist.py check FILE...      report wiring that cannot be right
       netlist.py verilog FILE OUT   write module <file name> using sim74.v models
"""
import re
import sys
from collections import defaultdict
from pathlib import Path


def gates(kind, groups):
    return {'kind': kind, 'units': [{'out': [o], 'in': list(i)} for *i, o in groups]}


Q2 = [(1, 2, 3), (4, 5, 6), (9, 10, 8), (12, 13, 11)]
NOR = [(2, 3, 1), (5, 6, 4), (8, 9, 10), (11, 12, 13)]
INV = [(1, 2), (3, 4), (5, 6), (9, 8), (11, 10), (13, 12)]
# family number -> units; pins are listed in the order the Verilog model takes them
LIB = {
    '00': gates('nand', Q2), '02': gates('nor', NOR), '04': gates('not', INV), '14': gates('not', INV),
    '08': gates('and', Q2), '32': gates('or', Q2),
    '10': gates('nand', [(1, 2, 13, 12), (3, 4, 5, 6), (9, 10, 11, 8)]),
    '20': gates('nand', [(1, 2, 4, 5, 6), (9, 10, 12, 13, 8)]),
    '244': gates('buf', [(2, 18), (4, 16), (6, 14), (8, 12), (11, 9), (13, 7), (15, 5), (17, 3)]),
    '74': {'kind': 'm_74', 'units': [{'in': [1, 2, 3, 4], 'out': [5, 6]}, {'in': [13, 12, 11, 10], 'out': [9, 8]}]},
    '161': {'kind': 'm_161', 'units': [{'in': [1, 2, 3, 4, 5, 6, 7, 9, 10], 'out': [14, 13, 12, 11, 15]}]},
    '85': {'kind': 'm_85', 'units': [{'in': [10, 12, 13, 15, 9, 11, 14, 1, 2, 3, 4], 'out': [7, 6, 5]}]},
    '154': {'kind': 'm_154', 'units': [{'in': [23, 22, 21, 20, 18, 19], 'out': list(range(1, 12)) + list(range(13, 18))}]},
    '279': {'kind': 'm_279', 'units': [{'in': [2, 3, 1], 'out': [4]}, {'in': [6, 5], 'out': [7]},
                                       {'in': [11, 12, 10], 'out': [9]}, {'in': [15, 14], 'out': [13]}]},
    '374': {'kind': 'm_374', 'units': [{'in': [1, 11, 3, 4, 7, 8, 13, 14, 17, 18], 'out': [2, 5, 6, 9, 12, 15, 16, 19]}]},
    '82S123': {'kind': 'm_82s123', 'units': [{'in': [10, 11, 12, 13, 14, 15], 'out': [1, 2, 3, 4, 5, 6, 7, 9]}]},
    'OSC24': {'kind': None, 'units': [{'in': [], 'out': [8]}]},
}
PINS = {k: 14 for k in LIB} | {'244': 20, '374': 20, '161': 16, '85': 16, '279': 16, '154': 24, '82S123': 16}


def family(t):
    m = re.match(r'74[A-Za-z*]*?(\d+)$', t)
    return m.group(1) if m else t


class Netlist:
    def __init__(self, path):
        self.path, self.chips, self.ports, self.two, self.questions, self.errors, self.nopinout = Path(path), {}, {}, [], [], [], []
        for no, line in enumerate(Path(path).read_text(encoding='utf-8').splitlines(), 1):
            if line.startswith('?'):
                self.questions.append(line[1:].strip())
                continue
            f = line.split('#')[0].split()
            if not f:
                continue
            if f[0] == 'chip':
                pins = {}
                for p in f[3:]:
                    n, net = p.split('=')
                    n = re.sub(r'\D', '', n.split('/')[0])   # "23/A15=NET": the name is only for reading
                    if int(n) in pins:
                        self.errors.append(f'line {no}: {f[1]} pin {n} given twice')
                    pins[int(n)] = net
                if f[1] in self.chips:
                    self.errors.append(f'line {no}: {f[1]} listed twice')
                self.chips[f[1]] = (f[2], pins)
            elif f[0] == 'port':
                self.ports[f[1]] = f[2]
            elif f[0] in ('r', 'c', 'jumper'):
                self.two.append(f)
            else:
                self.errors.append(f'line {no}: cannot read "{line}"')

    def shorts(self):
        return {f[4]: f[3] for f in self.two if f[0] == 'jumper' and f[2] == 'fitted'}

    def check(self):
        e, drv, use = self.errors, defaultdict(list), defaultdict(list)
        rail = {'VCC', 'GND'}
        passive, pulled = defaultdict(int), set()
        for f in self.two:
            for n in f[3:5]:
                passive[n] += 1
            if f[0] == 'r' and rail & set(f[3:5]):
                pulled |= set(f[3:5])
        for ref, (t, pins) in self.chips.items():
            lib = LIB.get(family(t))
            if not lib:
                self.nopinout.append(f'{ref} {t}')
                continue
            known = {p for u in lib['units'] for p in u['in'] + u['out']}
            for p in pins:
                if p not in known:
                    e.append(f'{ref} pin {p}: a {t} has no signal on that pin')
            for u in lib['units']:
                got = [p for p in u['in'] + u['out'] if p in pins]
                if got and len(got) < len(u['in'] + u['out']):
                    e.append(f'{ref}: unit with pins {u["in"] + u["out"]} is missing {[p for p in u["in"] + u["out"] if p not in pins]}')
                for p in got:
                    if pins[p] == 'nc':
                        if p in u['in']:
                            e.append(f'{ref} pin {p}: an input drawn unconnected')
                        continue
                    (drv if p in u['out'] else use)[pins[p]].append(f'{ref}.{p}')
        for n, d in self.ports.items():
            (drv if d == 'in' else use)[n].append('port')
        for a, b in self.shorts().items():
            drv[a].append('jumper')
            use[b].append('jumper')
        if self.nopinout:                       # direction of some pins unknown: only look for double drivers
            e += [f'net {n}: driven by {" and ".join(d)}' for n, d in drv.items() if len(d) > 1]
            self.drv, self.use = drv, use
            return e
        for n in set(drv) | set(use):
            if len(drv[n]) > 1:
                e.append(f'net {n}: driven by {" and ".join(drv[n])}')
            if not drv[n] and n not in rail and n not in pulled and passive[n] < 1:
                e.append(f'net {n}: used by {", ".join(use[n])} but nothing drives it')
            if drv[n] and not use[n] and not passive[n] and n != 'GND':
                e.append(f'net {n}: driven by {drv[n][0]} but goes nowhere')
        self.drv, self.use = drv, use
        return e

    def verilog(self, name, cut=()):
        """cut: nets that become inputs, for analogue parts the models cannot cover."""
        v = lambda n: '' if n == 'nc' else "1'b1" if n == 'VCC' else "1'b0" if n == 'GND' else 'n_' + n
        self.check()
        out, nets = [], set()
        tied = {}
        for f in self.two:
            if f[0] == 'r':
                for a, b in ((f[3], f[4]), (f[4], f[3])):
                    if a in ('VCC', 'GND') and not self.drv.get(b):
                        tied[b] = a
        for ref, (t, pins) in self.chips.items():
            lib = LIB[family(t)]
            for i, u in enumerate(lib['units']):
                if not lib['kind'] or u['out'][0] not in pins:
                    continue
                if all(pins[p] in cut for p in u['out']):
                    continue
                nets |= {pins[p] for p in u['in'] + u['out']}
                o, a = [v(pins[p]) for p in u['out']], [v(pins[p]) for p in u['in']]
                k = lib['kind'] + (f'_{len(a)}' if lib['kind'] == 'm_279' else '')
                out.append(f'  {k} #1 {ref}_{i} ({", ".join(o + a)});')
        ins = sorted(n for n in nets if n in cut or n == 'CLK24' or self.ports.get(n) == 'in' and n != 'GND')
        nets |= set(self.shorts())
        nets -= {'nc', 'VCC', 'GND'}
        body = [f'  wire n_{n};' for n in sorted(nets - set(ins))]
        body += [f'  assign n_{n} = {v(t)};' for n, t in sorted(tied.items()) if n in nets and n not in ins]
        body += [f'  assign n_{a} = n_{b};' for a, b in self.shorts().items() if b in nets]
        return '\n'.join([f'module {name} (', ',\n'.join(f'  input wire n_{n}' for n in ins), ');'] + body + out + ['endmodule', ''])


if __name__ == '__main__':
    if sys.argv[1] == 'verilog':
        n = Netlist(sys.argv[2])
        Path(sys.argv[3]).write_text(n.verilog(Path(sys.argv[2]).stem, sys.argv[4:]))
    else:
        bad = 0
        for p in sys.argv[2:]:
            n = Netlist(p)
            err = n.check()
            bad += len(err)
            print(f'{p}: {len(n.chips)} chips, {sum(len(c[1]) for c in n.chips.values())} pins, {len(set(n.drv) | set(n.use))} nets, {len(err)} problems, {len(n.questions)} questions')
            print('\n'.join('  ' + x for x in err + (['no pinout, pins not checked: ' + ', '.join(n.nopinout)] if n.nopinout else [])))
        sys.exit(bool(bad))
