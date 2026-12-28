#!/usr/bin/env python3
"""Run the Star Rider tests in parallel (needs ModelSim ASE).  usage: run.py [name ...]     Work files: sim/sr/build"""
import subprocess, shutil, sys, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SIM, FF, SR = ROOT / 'sim/sr', ROOT / 'rtl/boards/freedomfighter', ROOT / 'rtl/boards/starrider'
MSIM = Path('C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem')
BOARDS = [SR / f'sr_{f}.sv' for f in ('boards', 'pif', 'ahead', 'biphase')] + [ROOT / 'rtl/ldp/ldp_pr8210a.sv', ROOT / 'rtl/cpu/MC6809/mc6809is.v'] + \
         [FF / f'{f}.sv' for f in ('ff_clocks', 'ff_cpu_board', 'ff_disc_sync', 'ff_expander', 'ff_ram', 'ff_sound', 'ff_vgg', 'ff_vgg_mem', 'ff_vgg_timing', 'fifo2812', 'pia6821', 'ptm6840')]
ROMS = f'+roms={(ROOT / "roms/starrider/extracted").as_posix()}/'
TESTS = {
    'tar': ('tar_tb', [FF / 'ff_tar.sv'], [f'+tar={(SIM / "build/t.tar").as_posix()}', f'+ffd={(SIM / "build/t.ffd").as_posix()}']),
    'parts': ('parts_tb', [SR / f'sr_{f}.sv' for f in ('rom', 'biphase', 'controls', 'status')] + [ROOT / 'rtl/ldp/ldp_pr8210a.sv'], []),
    **{f'pif_{n}': ('sr_pif_tb', [SR / 'sr_pif.sv', ROOT / 'rtl/ldp/ldp_pr8210a.sv', ROOT / 'rtl/cpu/MC6809/mc6809is.v'] + [FF / f'{f}.sv' for f in ('ff_clocks', 'ff_disc_sync', 'ff_ram', 'pia6821')], [ROMS, f'+part={i}']) for i, n in ((1, 'reset'), (4, 'again'), (2, 'speeds'), (3, 'search'))},
    'ahead': ('sr_ahead_tb', [SR / 'sr_ahead.sv'], []),
    **{f'sound_{i}': ('sr_sound_tb', [FF / f'{f}.sv' for f in ('ff_sound', 'ptm6840', 'fifo2812', 'pia6821', 'ff_ram')] + [ROOT / 'rtl/cpu/MC6809/mc6809is.v'],
                      [ROMS, f'+first={a}', f'+last={b}', '+ms=300']) for i, (a, b) in enumerate((('0', '5'), ('6', 'b'), ('c', '11'), ('12', '17')))},
    'sound_link': ('sr_sound_link_tb', [FF / f'{f}.sv' for f in ('ff_sound', 'ptm6840', 'fifo2812', 'pia6821', 'ff_ram')] + [ROOT / 'rtl/cpu/MC6809/mc6809is.v'], [ROMS]),
    'boot': ('sr_boards_tb', BOARDS, [ROMS, '+quick', '+fields=200', '+from=20', '+every=20']),
}
LD = ROOT / 'rtl/boards/laserdisc'
T48 = [ROOT / 'rtl/cpu/T48' / f'{f}.vhd' for f in '''t48_pack-p t48_tb_pack-p alu_pack-p cond_branch_pack-p decoder_pack-p dmem_ctrl_pack-p
    pmem_ctrl_pack-p alu bus_mux clock_ctrl cond_branch db_bus int decoder dmem_ctrl p1 p2 pmem_ctrl psw timer t48_core'''.split()]
# the same bench for both games' shared boards, ld_boards
TESTS['ld_boot'] = ('sr_boards_tb', [f for f in BOARDS if f.name not in ('sr_boards.sv', 'sr_pif.sv')] + [LD / 'ld_boards.sv', LD / 'ld_pif.sv', ROOT / 'rtl/ldp/ldp_22vp931.sv'], TESTS['boot'][2])


def tar_files():
    b = SIM / 'build'
    b.mkdir(exist_ok=True)
    (b / 'idx0.bin').write_bytes(bytes((i * 7 + (i >> 8)) & 255 for i in range(40000)))
    (b / 't.ffd').write_bytes(b'FFDISC01' + bytes(4) + (0x18000).to_bytes(4, 'little') + bytes(i & 255 for i in range(0x18000 - 16)))
    subprocess.run([sys.executable, ROOT / 'tools/ff/pack_tar.py', b / 't.tar', b / 'idx0.bin', b / 't.ffd'], check=True, stdout=subprocess.DEVNULL)


def run(name):
    if name == 'tar':
        tar_files()
    top, src, args = TESTS[name]
    d = SIM / 'build' / name
    shutil.rmtree(d, ignore_errors=True)
    if d.exists():
        d = d.with_name(f'{name}_{int(time.time())}')
    d.mkdir(parents=True)
    call = lambda *c: subprocess.run([str(x) for x in c], cwd=d, capture_output=True, text=True, timeout=5400)
    t = time.time()
    call(MSIM / 'vlib', 'work')
    ld = name.startswith('ld_')
    if ld:
        call(MSIM / 'vcom', '-2008', '-quiet', *T48)
    r = call(MSIM / 'vlog', '-sv', '-quiet', *(['+define+MERGED'] if ld else []), SIM / f'{top}.sv', *src)
    if not r.returncode:
        r = call(MSIM / 'vsim', '-c', '-quiet', top, *args, '-do', 'run -all; quit -f')
    text = [l.lstrip('# ') for l in (r.stdout + r.stderr).split('\n')]
    (d / 'out.txt').write_text('\n'.join(text))
    keep = [l for l in text if l.startswith(('PASS', 'FAIL')) or 'rror' in l and 'Errors: 0' not in l][:12]
    return name, any(l.startswith('PASS') for l in keep) and not any(l.startswith('FAIL') for l in keep), time.time() - t, keep


if __name__ == '__main__':
    with ThreadPoolExecutor(4) as ex:
        res = list(ex.map(run, sys.argv[1:] or list(TESTS)))
    for name, ok, sec, keep in res:
        print(f'{"PASS" if ok else "FAIL"} {name} ({sec:.0f} s)', *keep, sep='\n     ')
    sys.exit(not all(r[1] for r in res))
