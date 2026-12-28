#!/usr/bin/env python3
"""Run the Freedom Fighter tests in parallel.  usage: run.py [--slow] [name ...]

Uses Icarus Verilog, and ModelSim for the boot tests when it is installed (twice as fast). The player and attract
tests need ModelSim, because the 8049 core is VHDL.
--slow adds the unpatched ROM run through one real key delay (about 6 minutes) and the attract mode with the player's real ROM,
and the video decoder following jumps (needs ffmpeg and ffr.m2v, about 3 minutes).
Work files go to sim/ff/build, which git ignores.
"""
import os, re, shutil, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SIM, RTL, NET = ROOT / 'sim/ff', ROOT / 'rtl/boards/freedomfighter', ROOT / 'tools/netlist'
BUILD = SIM / 'build'
MSIM = Path('C:/intelFPGA_lite/17.0/modelsim_ase/win32aloem')
CPU = [RTL / 'ff_cpu_board.sv', RTL / 'pia6821.sv', RTL / 'ff_ram.sv', ROOT / 'rtl/cpu/MC6809/mc6809is.v']
PIF = CPU + [RTL / 'ff_pif.sv', SIM / 'ld_mock_player.sv']
SND = [RTL / f for f in ('ff_sound.sv', 'ptm6840.sv', 'fifo2812.sv', 'pia6821.sv', 'ff_ram.sv')] + [ROOT / 'rtl/cpu/MC6809/mc6809is.v']
LDP = [ROOT / 'rtl/ldp/ldp_22vp931.sv']
T48 = [ROOT / 'rtl/cpu/T48' / f'{f}.vhd' for f in '''t48_pack-p t48_tb_pack-p alu_pack-p cond_branch_pack-p decoder_pack-p dmem_ctrl_pack-p
    pmem_ctrl_pack-p alu bus_mux clock_ctrl cond_branch db_bus int decoder dmem_ctrl p1 p2 pmem_ctrl psw timer t48_core'''.split()]
LDROM = (ROOT / 'roms/at-6-1_a.bin').as_posix()
BOARDS = LDP + PIF[:-1] + SND[:3] + [RTL / f'ff_{f}.sv' for f in ('boards', 'clocks', 'disc_sync', 'expander', 'vgg', 'vgg_mem', 'vgg_timing')] + [ROOT / 'rtl/boards/starrider/sr_biphase.sv']
LD = ROOT / 'rtl/boards/laserdisc'
MERGED = [f for f in BOARDS if f.name not in ('ff_boards.sv', 'ff_pif.sv')] + [LD / 'ld_boards.sv', LD / 'ld_pif.sv', ROOT / 'rtl/boards/starrider/sr_ahead.sv', ROOT / 'rtl/ldp/ldp_pr8210a.sv']
STREAM = [RTL / f'ff_{f}.sv' for f in ('disc_sync', 'ram', 'field_decoder', 'disc_stream')]
FFD = f'+ffd={(BUILD / "test.ffd").as_posix()}'       # tools/ff/make_disc.py ... --frames 1800 1900
VIDEO = ROOT / 'Freedom Fighter/ffr.m2v'
DISC = BUILD / 'disc'
ROMS = f'+roms={(ROOT / "roms/ffr_conv/extracted").as_posix()}/'

TESTS = {  # name: (top, sources, plusargs, use ModelSim)
    'pia': ('pia_tb', [RTL / 'pia6821.sv'], [], False),
    'clocks': ('clocks_tb', [RTL / 'ff_clocks.sv', BUILD / 'clocks/vgg3.v', NET / 'sim74.v'], [], False),
    'vgg_timing': ('vgg_timing_tb', [RTL / 'ff_clocks.sv', RTL / 'ff_vgg_timing.sv', BUILD / 'vgg_timing/vgg3.v', NET / 'sim74.v'], [], False),
    'player_audio': ('player_audio_tb', LDP, [], False),
    'gun': ('gun_tb', [RTL / 'ff_gun.sv', RTL / 'ff_image_rom.sv'], [], False),
    'vgg_mem': ('vgg_mem_tb', [RTL / 'ff_vgg_mem.sv', RTL / 'ff_ram.sv'], [f'+proms={(ROOT / "roms/starrider/extracted").as_posix()}/'], False),
    'disc_video': ('disc_video_tb', [RTL / 'ff_disc_sync.sv', RTL / 'ff_expander.sv', RTL / 'ff_ram.sv'], [], False),
    'sound_a': ('sound_tb', SND, [ROMS, '+cmds=05', '+ncmd=1', '+gap=330'], True),
    'sound_b': ('sound_tb', SND, [ROMS, '+cmds=01', '+ncmd=1', '+gap=430'], True),
    'cpu_board': ('cpu_board_tb', CPU, [], False),
    'boot_blank': ('cpu_boot_tb', CPU, [ROMS, '+fast'], True),
    'boot_warm': ('cpu_boot_tb', CPU, [ROMS, '+nvram=good.hex'], True),
    'boot_badsum': ('cpu_boot_tb', CPU, [ROMS, '+fast', '+nvram=bad.hex', '+expect=7'], True),
    **{f'player_{n}': ('vp931_tb', LDP + [RTL / 'ff_ram.sv'], [f'+rom={LDROM}', f'+part={i}'], True)
       for i, n in ((1, 'jumps'), (4, 'long_jumps'), (2, 'mute_still'), (3, 'search'))},
    'player_search_carry': ('vp931_tb', LDP + [RTL / 'ff_ram.sv'], [f'+rom={LDROM}', '+part=5', '-g/vp931_tb/dut/FIRST_FRAME=13357'], True),
    't48_da': ('t48_da_tb', LDP + [RTL / 'ff_ram.sv'], [], True),
    'attract_mock': ('cpu_boot_tb', PIF, [ROMS, '+fast', '+nvram=good.hex', '+fields=54', '+attract'], True),
}
SLOW = {'player_full_clock': ('vp931_tb', LDP + [RTL / 'ff_ram.sv'], [f'+rom={LDROM}', '+part=1'], True),      # 12 MHz and the 8049's divide by 3
        'attract_disc_start': ('cpu_boot_tb', PIF + LDP, [ROMS, '+fast', '+nvram=good.hex', '+fields=75', '+attract', f'+ldrom={LDROM}', '-g/cpu_boot_tb/ld/FIRST_FRAME=1'], True),
        'attract_real': ('cpu_boot_tb', PIF + LDP, [ROMS, '+fast', '+nvram=good.hex', '+fields=50', '+attract', f'+ldrom={LDROM}'], True),
        'video_jumps_a': ('video_jump_tb', '0', ['+late=1'], False), 'video_jumps_b': ('video_jump_tb', '4', ['+late=1'], False),
        # a jump that was forecast, one that was not, and a slow card (3 ms to answer, 2.3 MB/s)
        'stream_jump': ('stream_tb', STREAM, [FFD, '+first=1', '+count=4'], True),
        'stream_miss': ('stream_tb', STREAM, [FFD, '+first=5', '+count=5'], True),
        'stream_slow': ('stream_tb', STREAM, [FFD, '+first=1', '+count=4', '+lat=3000', '+hw=40'], True),
        # Star Rider at top speed, with what MiSTer really hands over: 16 KB in 3.2 ms
        'stream_fast': ('stream_tb', STREAM, [FFD, '+speed=932', '+lat=1100', '+hw=20'], True),
        'stream_over': ('stream_tb', STREAM, [FFD, '+speed=300', '+lat=5000', '+hw=40'], True),     # the card is too slow: 1.2 turns per frame
        'stream_idle': ('stream_tb', STREAM, [FFD, '+speed=680', '+count=6', '+lat=100', '+hw=2'], True),       # a fast card: the reader is idle when the player jumps
        'emu': ('emu_tb', BOARDS + [RTL / f'ff_{f}.sv' for f in ('field_decoder', 'disc_stream', 'gun', 'image_rom', 'tar')] + [SIM / 'emu_stubs.sv', ROOT / 'FreedomFighter.sv'], ['+image=index0.bin'], True),
        'boards_menu': ('boards_tb', BOARDS, [ROMS, '+menu', '+fields=90'], True),
        'boards_attract': ('boards_tb', BOARDS, [ROMS, '+nvram=good.hex', '+attract', '+quick', '+fields=60', '+from=30', '+every=5', f'+disc={DISC.as_posix()}'], True),
        'reset_again': ('gate_tb', BOARDS, ['+image=index0.bin', '+nvram=good.hex', '+again=60000', '+fields=12', '+check'], True),   # MiSTer resets the boards twice
        'boards_real': ('boards_tb', BOARDS, [ROMS, '+nvram=good.hex', '+real', '+attract', '+fields=82'], True),       # no patches: 0.5 s start-up delay
        'boards_play': ('boards_tb', BOARDS, [ROMS, '+nvram=good.hex', '+quick', '+play=30', '+fields=236', '+from=100', '+every=12', f'+disc={DISC.as_posix()}'], True),
        'trace': ('cpu_boot_tb', PIF, [ROMS, '+fast', '+nvram=good.hex', '+fields=40', '+vartrace', '+linktrace'], True),
        'long_attract': ('cpu_boot_tb', PIF, [ROMS, '+fast', '+nvram=good.hex', '+quick', '+fields=150'], True),
        'long_play': ('cpu_boot_tb', PIF, [ROMS, '+fast', '+nvram=good.hex', '+quick', '+fields=210', '+play=50'], True),
        'boot_delay': ('cpu_boot_tb', CPU, [ROMS, '+limit=2350000', '+delay'], True)}

# the same benches for both games' shared boards, ld_boards; compare.py checks that field for field nothing changed
SLOW |= {f'ld_{n}': (SLOW[n][0], MERGED, *SLOW[n][2:]) for n in ('boards_menu', 'boards_attract', 'reset_again', 'boards_real', 'boards_play')}

SR = ROOT / 'rtl/boards/starrider'
TESTS['ld_rom'] = ('ld_rom_tb', [LD / 'ld_rom.sv'], [], True)
for n in '123':      # three parts to run side by side
    SLOW[f'ld_emu_{n}'] = ('emu_ld_tb', MERGED + [RTL / f'ff_{f}.sv' for f in ('field_decoder', 'disc_stream', 'gun', 'tar')] + [SR / 'sr_controls.sv', SR / 'sr_status.sv', LD / 'ld_rom.sv', SIM / 'emu_stubs.sv',
                  ROOT / 'LaserdiscArcade.sv'], ['+ff=ff.bin', '+sr=sr.bin', f'+part={n}', '+progress'], True)


def nvram(d):
    """A valid settings block: the bytes the setup menu saves, checksum as computed at EE7A."""
    b = [2] * 7 + [0x5F] * 1 + [0] * (0x3E - 8)
    s = 0x5AA5 + sum(b)
    nib = [n for v in b + [s >> 8, s & 255] for n in (v >> 4, v & 15)] + [0] * (1024 - 128)
    (d / 'good.hex').write_text('\n'.join(f'{n:x}' for n in nib))
    nib[3] ^= 1
    (d / 'bad.hex').write_text('\n'.join(f'{n:x}' for n in nib))


def build_video(d, first, call):
    """Base core's MPEG-2 decoder fed with keyframes from the disc in jump order. The pictures are small (176x48), so the
    display's read-ahead queues are scaled down too: at full depth they would hold a whole picture instead of 1% of one."""
    r = call(sys.executable, SIM / 'jump_stream.py', ROOT / 'Freedom Fighter/ffr.m2v', '--first', first, '--n', '5', '--out', d)
    if r.returncode:
        return r
    ovr = ROOT / 'rtl/mpeg2/mem_override'
    shutil.copytree(ovr, d / 'inc')
    t, n = re.subn(r"(DISP_ADDR_DEPTH|DISP_DTA_DEPTH|RESAMPLE_DEPTH)( *= 9'd)10", lambda m: f'{m[1]}{m[2]}{8 if "DTA" in m[1] else 7}', (ovr / 'fifo_size.v').read_text(encoding='utf-8'))
    assert n == 3
    (d / 'inc/fifo_size.v').write_text(t, encoding='utf-8')
    src = [ROOT / f for f in re.findall(r'"(rtl/mpeg2/[^"]+\.s?v)"', (ROOT / 'sim/run_m2_sim.py').read_text(encoding='utf-8'))]
    return call('iverilog', '-g2012', '-D__IVERILOG__', '-I', d / 'inc', '-I', ROOT / 'rtl/mpeg2', '-s', 'video_jump_tb', '-o', 'a.vvp', *src, SIM / 'video_jump_tb.sv')


def run(name):
    top, src, args, big = {**TESTS, **SLOW}[name]
    d = BUILD / name
    shutil.rmtree(d, ignore_errors=True)
    if d.exists():                  # a stopped simulator can keep its folder locked
        d = BUILD / f'{name}_{int(time.time())}'
    d.mkdir(parents=True)
    nvram(d)
    call = lambda *c: subprocess.run([str(x) for x in c], cwd=d, capture_output=True, text=True, timeout=6 * 3600 if name.startswith('ld_emu') else 5400)
    if name in ('clocks', 'vgg_timing'):
        (d / 'u114.hex').write_text('\n'.join(f'{x:02x}' for x in (ROOT / 'roms/starrider/extracted/SRPRU114.BIN').read_bytes()))
        call(sys.executable, NET / 'netlist.py', 'verilog', ROOT / 'docs/netlist/vgg3.net', d / 'vgg3.v', 'HSYNC_DISK_n', 'VERT_SYNC_n')
    t = time.time()
    if name.endswith(('boards_attract', 'boards_play')) and not DISC.exists() and VIDEO.exists():
        call(sys.executable, SIM / 'disc_fields.py', VIDEO, '1801', '1960', DISC)
        call(sys.executable, SIM / 'disc_fields.py', VIDEO, '3440', '3520', DISC)
    files = [SIM / f'{top}.sv', *(src if top != 'video_jump_tb' else [])]
    if top == 'video_jump_tb':
        r = build_video(d, src, call)
        if not r.returncode:
            r = call('vvp', 'a.vvp', *args)
    elif big and (MSIM / 'vsim.exe').exists():
        call(MSIM / 'vlib', 'work')
        if LDP[0] in src:
            r = call(MSIM / 'vcom', '-2008', '-quiet', *T48)
            if r.returncode:
                return name, False, time.time() - t, [l for l in r.stdout.split('\n') if 'Error' in l][:5]
        defs = (['+define+WITH_PIF'] if PIF[-1] in src else []) + (['+define+WITH_LD'] if PIF[-1] in src and LDP[0] in src else [])
        defs += ['+define+FULL'] if name == 'player_full_clock' else []
        defs += ['+define+MERGED'] if name.startswith('ld_') else []
        if name in ('emu', 'reset_again', 'ld_reset_again'):
            call(sys.executable, ROOT / 'tools/ff/make_mra.py', ROOT / 'roms', 'index0.bin')
            defs.append(f'+incdir+{ROOT.as_posix()}')
        if name.startswith('ld_emu'):
            call(sys.executable, ROOT / 'tools/ff/make_mra.py', ROOT / 'roms', 'ff.bin')
            call(sys.executable, ROOT / 'tools/sr/make_mra.py', ROOT / 'roms/starrider/extracted', 'sr.bin')
            defs.append(f'+incdir+{ROOT.as_posix()}')
        r = call(MSIM / 'vlog', '-sv', '-quiet', *defs, *files)
        if not r.returncode:
            r = call(MSIM / 'vsim', '-c', '-quiet', top, *args, '-do', 'run -all; quit -f')
    else:
        r = call('iverilog', '-g2012', '-s', top, '-o', 'a.vvp', *files)
        if not r.returncode:
            r = call('vvp', 'a.vvp', *args)
    more = call(sys.executable, SIM / 'sound_check.py', d).stdout if top == 'sound_tb' and not r.returncode else ''
    if top == 'stream_tb' and not r.returncode:
        c = call(sys.executable, SIM / 'stream_check.py', d, BUILD / 'test.ffd', 6)
        more = c.stdout if c.returncode == 0 else c.stdout + '\nFAIL the comparison stopped: ' + (c.stderr.strip().split('\n') or [''])[-1]
    text = [l.lstrip('# ') for l in (r.stdout + r.stderr + more).split('\n')]
    (d / 'out.txt').write_text('\n'.join(text))
    keep = [l for l in text if 'cycles' in l or l.startswith(('PASS', 'FAIL')) or 'rror' in l and 'Errors: 0' not in l]
    ok = any(l.startswith('PASS') for l in keep) and not any(l.startswith('FAIL') for l in keep)
    return name, ok, time.time() - t, keep


if __name__ == '__main__':
    names = [a for a in sys.argv[1:] if a[0] != '-'] or list(TESTS) + (list(SLOW) if '--slow' in sys.argv else [])
    with ThreadPoolExecutor(int(os.environ.get('JOBS', min(4, (os.cpu_count() or 2) // 2)))) as ex:
        res = list(ex.map(run, names))
    for name, ok, sec, keep in res:
        print(f'{"PASS" if ok else "FAIL"} {name} ({sec:.0f} s)')
        for l in keep:
            print('    ', l)
    sys.exit(not all(r[1] for r in res))
