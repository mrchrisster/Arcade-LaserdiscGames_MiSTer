#!/usr/bin/env python3
"""Run the Firefox tests in parallel with Icarus Verilog. usage: run.py [name ...]
   or: run.py link ROMS.zip [+fields=N] [+coin]   the main board with the player's own program, in ModelSim
   or: run.py search ROMS.zip [A:B ...]   searches of the player's program with the game's link logic, in ModelSim
   or: run.py player ROMS.zip [LINE ...]   the player's program alone, started at different lines, in ModelSim
Work files go to sim/fx/build (git ignores it) or $FX_BUILD. These tests need no ROMs; the comparisons with MAME do:
gfx.sh + gfx_compare.py (pictures), chips.py (sound), iv.sh +trace + trace_compare.py (both CPUs)."""
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import fast                                                 # noqa: E402

SIM, FX, FF = ROOT / 'sim/fx', ROOT / 'rtl/boards/firefox', ROOT / 'rtl/boards/freedomfighter'
BUILD = Path(os.environ.get('FX_BUILD', SIM / 'build'))
RAM = FF / 'ff_ram.sv'
ALL = sorted(FX.glob('*.sv')) + [RAM, FF / 'ff_disc_sync.sv', ROOT / 'rtl/cpu/cpu6502.sv', ROOT / 'rtl/cpu/MC6809/mc6809is.v', SIM / 'ldp_mock.sv']
TESTS = {'sync': [FX / 'fx_sync.sv', FX / 'fx_boards.sv', FF / 'ff_disc_sync.sv'], 'x2212': [FX / 'x2212.sv', RAM], 'riot6532': [FX / 'riot6532.sv', RAM],
         'pokey': [FX / 'pokey.sv'], 'fx_stick': [FX / 'fx_stick.sv'], 'fx_rom': ALL,
         'fx_crt_sync': [FX / 'fx_crt_sync.sv', FX / 'fx_sync.sv', FX / 'fx_boards.sv', FF / 'ff_disc_sync.sv', BUILD / 'sys_csync.v'],
         'fx_osd': [FX / 'fx_crt_sync.sv', FX / 'fx_sync.sv', FX / 'fx_boards.sv', FF / 'ff_disc_sync.sv', BUILD / 'sys_osd.v'],
         'disc_size': [FF / 'ff_disc_stream.sv', FF / 'ff_field_decoder.sv', RAM]}

def search(roms, *pairs):
    """fx_search_tb: the real player core and the game's own link logic, once for each pair A:B."""
    d = BUILD / 'search'
    d.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, str(ROOT / 'tools/fx/image.py'), str(roms), str(d / 'fx.bin')], check=True)
    for c in (['vlib', 'work'], ['vcom', '-2008', '-quiet', *T48], ['vlog', '-sv', '-quiet', ROOT / 'rtl/ldp/ldp_22vp931.sv', RAM, FF / 'ff_disc_sync.sv', SIM / 'fx_search_tb.sv']):
        r = subprocess.run([str(MSIM / c[0]), *map(str, c[1:])], cwd=d, capture_output=True, text=True)
        if r.returncode:
            sys.exit(r.stdout[-3000:])

    def one(job):
        i, p = job
        a, b = p.split(':')
        with open(d / f's{i}.txt', 'w') as f:
            fast.run([str(MSIM / 'vsim'), '-c', '-quiet', 'fx_search_tb', f'-gA={a}', f'-gB={b}', '-gN=1', f'-gSEED={i + 1}', '-do', 'run -all; quit -f'], 3600, cwd=d, stdout=f, stderr=f)
        got = [l.lstrip('# ') for l in (d / f's{i}.txt').read_text().split('\n') if l.startswith(('# PASS', '# FAIL'))]
        print(got[0] if got else f'FAIL {p}: no result', flush=True)
        return bool(got) and got[0].startswith('PASS')

    with ThreadPoolExecutor(10) as ex:
        return not all(list(ex.map(one, enumerate(pairs or SEARCHES))))


SEARCHES = ['11885:19141', '11660:19141', '11700:19141', '11930:19141', '13010:19141', '124:1811', '1811:4302', '4302:11885']

T48 = [ROOT / 'rtl/cpu/T48' / f'{f}.vhd' for f in '''t48_pack-p t48_tb_pack-p alu_pack-p cond_branch_pack-p decoder_pack-p dmem_ctrl_pack-p
    pmem_ctrl_pack-p alu bus_mux clock_ctrl cond_branch db_bus int decoder dmem_ctrl p1 p2 pmem_ctrl psw timer t48_core'''.split()]
MSIM = Path(os.environ.get('MSIM', 'C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem'))


def link(roms, *args):
    """fx_link_tb: ModelSim Starter runs at a crawl beyond a certain design size, hence the stand-ins and not the whole core."""
    d = BUILD / f'link_{int(time.time())}'
    d.mkdir(parents=True)
    subprocess.run([sys.executable, str(ROOT / 'tools/fx/image.py'), str(roms), str(d / 'fx.bin')], check=True)
    src = [f for f in ALL if f.name not in ('ldp_mock.sv', 'fx_gfx.sv', 'tms5220.sv', 'pokey.sv', 'fx_stick.sv')] + [ROOT / 'rtl/ldp/ldp_22vp931.sv', SIM / 'fx_stubs.sv', SIM / 'fx_link_tb.sv']
    for c in (['vlib', 'work'], ['vcom', '-2008', '-quiet', *T48], ['vlog', '-sv', '-quiet', *src]):
        r = subprocess.run([str(MSIM / c[0]), *map(str, c[1:])], cwd=d, capture_output=True, text=True)
        if r.returncode:
            sys.exit(r.stdout[-3000:])
    print('running in', d, flush=True)
    fast.run([str(MSIM / 'vsim'), '-c', '-quiet', 'fx_link_tb', *args, '-do', 'run -all; quit -f'], 6 * 3600, cwd=d)


def player(roms, *lines):
    """fx_player_tb once for each line at which the player leaves reset."""
    d = BUILD / 'player'
    d.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, str(ROOT / 'tools/fx/image.py'), str(roms), str(d / 'fx.bin')], check=True)
    for c in (['vlib', 'work'], ['vcom', '-2008', '-quiet', *T48], ['vlog', '-sv', '-quiet', ROOT / 'rtl/ldp/ldp_22vp931.sv', RAM, FF / 'ff_disc_sync.sv', SIM / 'fx_player_tb.sv']):
        r = subprocess.run([str(MSIM / c[0]), *map(str, c[1:])], cwd=d, capture_output=True, text=True)
        if r.returncode:
            sys.exit(r.stdout[-3000:])

    def one(rel):
        with open(d / f'rel{rel}.txt', 'w') as f:
            fast.run([str(MSIM / 'vsim'), '-c', '-quiet', 'fx_player_tb', f'-gREL={rel}', '-do', 'run -all; quit -f'], 1500, cwd=d, stdout=f, stderr=f)
        got = [l.lstrip('# ') for l in (d / f'rel{rel}.txt').read_text().split('\n') if 'REL' in l and ('PASS' in l or 'FAIL' in l)]
        print(got[0] if got else f'FAIL REL {rel}: no result', flush=True)
        return bool(got) and got[0].startswith('PASS')

    with ThreadPoolExecutor(10) as ex:
        return not all(list(ex.map(one, lines or range(0, 260, 26))))


def run(name):
    d = BUILD / name
    d.mkdir(parents=True, exist_ok=True)
    t = time.time()
    if name == 'fx_crt_sync':                               # MiSTer's own module, as it is in sys
        text = (ROOT / 'sys/sys_top.v').read_text()
        at = text.index('module csync')
        (BUILD / 'sys_csync.v').write_text(text[at:text.index('endmodule', at) + 10])
    if name == 'fx_osd':                                    # registers start at 0, as in the FPGA
        text = (ROOT / 'sys/osd.v').read_text()
        at, out = text.index('module osd'), []
        for l in text[at:text.index('endmodule', at) + 10].replace('reg [23:0] rdout;', 'wire osd_mux_n = osd_de[2];\nreg [23:0] rdout;', 1).split('\n'):
            m = re.match(r'^(\s*(?:\(\*.*?\*\)\s*)?)reg\s+(\[[^\]]+\]\s*)?([\w\s,=]+?);(.*)$', l)
            if m and 'osd_buffer' not in l:
                l = f"{m[1]}reg {m[2] or ''}{', '.join(x if '=' in x else x.strip() + ' = 0' for x in m[3].split(','))};{m[4]}"
            out.append(l)
        (BUILD / 'sys_osd.v').write_text('`timescale 1ns/1ps\n' + '\n'.join(out))
    r = subprocess.run(['iverilog', '-g2012', '-s', f'{name}_tb', '-o', str(d / 'a.vvp'), str(SIM / f'{name}_tb.sv'), *map(str, TESTS[name])], capture_output=True, text=True)
    text = '\n'.join(l for l in (r.stdout + r.stderr).split('\n') if l and 'sorry' not in l and 'lifetime' not in l)
    if not r.returncode:
        with open(d / 'out.txt', 'w') as f:
            if fast.run(['vvp', 'a.vvp'], 600, cwd=d, stdout=f, stderr=f) is None:
                text += '\nFAIL time limit'
        text += (d / 'out.txt').read_text()
    keep = [l for l in text.split('\n') if l.startswith(('PASS', 'FAIL')) or 'rror' in l]
    return name, any(l.startswith('PASS') for l in keep) and not any(l.startswith('FAIL') for l in keep), time.time() - t, keep


if __name__ == '__main__':
    if sys.argv[1:2] == ['link']:
        sys.exit(link(*sys.argv[2:]))
    if sys.argv[1:2] == ['search']:
        sys.exit(search(*sys.argv[2:]))
    if sys.argv[1:2] == ['player']:
        sys.exit(player(*sys.argv[2:]))
    with ThreadPoolExecutor(6) as ex:
        res = list(ex.map(run, sys.argv[1:] or list(TESTS)))
    for name, ok, sec, keep in res:
        print(f'{"PASS" if ok else "FAIL"} {name} ({sec:.0f} s)', *(f'\n      {l}' for l in keep[:12]))
    sys.exit(not all(r[1] for r in res))
