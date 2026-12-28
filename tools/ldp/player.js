// player.js - the Philips 22VP931's own program in a fast 8049 emulator, with the same drive model as rtl/ldp/ldp_22vp931.sv.
// For questions that need thousands of searches; the RTL stays the reference (sim/fx/fx_player_tb.sv).
// Class Player: tick() runs one machine cycle; host side: write(byte), read(), dav, dak.
'use strict';
const CYC = 15 / 11;                            // us per machine cycle
class Player {
  constructor(rom, opt = {}) {
    this.rom = rom; this.o = Object.assign({ first: 1000, slow: 60, fast: 10, scan: 67, scan2: 133, last: 53999, half: 286 / 9, reset_line: 0 }, opt);
    this.ram = new Uint8Array(128); this.a = 0; this.c = 0; this.ac = 0; this.f0 = 0; this.f1 = 0; this.bs = 0; this.sp = 0; this.pc = 0; this.mb = 0;
    this.t = 0; this.tm = 0; this.pre = 0; this.tf = 0; this.tie = 0; this.ie = 0; this.tirq = 0; this.inisr = 0;
    this.p1 = 255; this.p2 = 255; this.t1 = 0; this.t1q = 0;
    this.out0 = 0; this.out1 = 255; this.fromHost = 0; this.toHost = 0; this.dav = false; this.full = false; this.datic = 0;
    this.time = 0; this.frame = this.o.first; this.dir = 0; this.hc = 0; this.slowq = 1; this.field = 0; this.line = 0; this.nf = 0; this.lt = 0; this.hl = 0; this.erp = 0; this.incode = 0; this.code = [0, 0, 0]; this.usf = 0; this.lus = 63;
    this.onField = null; this.onLine = null;
  }
  get dak() { return !this.full; }
  write(b) { this.fromHost = b; this.full = true; }
  read() { this.dav = false; return this.toHost; }
  us() {                                        // one microsecond of the disc
    this.usf++;
    if (this.usf >= this.o.half) { this.usf -= this.o.half; this.hl = (this.hl + 1) % 1050; const hf = this.hl >= 525 ? this.hl - 525 : this.hl;
      let ls = false;
      if (hf === 0) { this.field = this.hl ? 1 : 0; this.line = 0; ls = true; this.fieldStart(); }
      else if (!(this.hl & 1)) { ls = true; if (hf !== 1) this.line++; }
      if (ls) { if (this.line === 15) this.erp = 0; this.lus = 0; this.incode = this.line >= 16 && this.line <= 19;
        if (this.line === 12) { const f = this.frame, d = k => Math.floor(f / k) % 10; this.code = [(this.field ? 0xF8 : 0xA8) | d(10000), d(1000) << 4 | d(100), d(10) << 4 | d(1)]; }
        if (this.onLine) this.onLine(this.line); }
    } else if (this.lus < 63) this.lus++;
    if (this.hasCode()) { if (this.lus === 24) this.datic = this.code[0]; else if (this.lus === 40) this.datic = this.code[1]; else if (this.lus === 55) this.datic = this.code[2]; }
    // steps
    const p = this.p1, sl = p >> 4 & 1;
    if (p & 1) this.dir = 0;
    else if (!this.dir) { if (!(p & 4)) { this.dir = -1; this.t1 = 1; this.hc = 99; } else if (!(p & 2)) { this.dir = 1; this.t1 = 0; this.hc = 99; } }
    else if (sl !== this.slowq) this.hc = 99;
    else if (this.hc) this.hc--;
    else { this.hc = (sl ? this.o.slow : this.o.fast) - 1; this.t1 ^= 1; if (this.dir > 0 && this.t1) this.move(1); if (this.dir < 0 && !this.t1) this.move(-1); }
    this.slowq = sl;
  }
  move(n) { this.frame = Math.min(this.o.last, Math.max(1, this.frame + n)); }
  get moving() { return this.dir !== 0 || !(this.out1 & 2); }
  hasCode() { return this.incode && (this.line === 17 || this.line === 18) && this.dir === 0; }
  fieldStart() {
    this.nf++; this.erp = 1; let n = this.field ? 1 : 0;
    if (!(this.out1 & 2)) { const v = this.out1 & 4 ? this.o.scan2 : this.o.scan; n += this.out1 & 1 ? -v : v; }
    this.move(n); if (this.onField) this.onField();
  }
  t0() { const l = this.lus; return this.hasCode() && (l >= 25 && l < 30 || l >= 41 && l < 46 || l >= 56 && l < 61); }
  intn() { return !(this.incode && this.lus < 6); }
  rin1() { return this.p1 & (0x80 | (this.erp ? 0 : 0x40) | 0x3F); }
  rin2() { return this.p2 & (0xC0 | (this.dav ? 0 : 0x20) | (this.full ? 0 : 0x10) | 0x0F); }
  busy(n) {                                     // n machine cycles pass
    for (let i = 0; i < n; i++) {
      this.time += CYC; while (this.time >= 1) { this.time -= 1; this.us(); }
      if (this.tm === 1) { if (++this.pre >= 32) { this.pre = 0; this.inc(); } }
      else if (this.tm === 2) { if (this.t1q && !this.t1) this.inc(); }
      this.t1q = this.t1;
    }
  }
  inc() { this.t = this.t + 1 & 255; if (!this.t) { this.tf = 1; if (this.tie) this.tirq = 1; } }
  psw() { return this.c << 7 | this.ac << 6 | this.f0 << 5 | this.bs << 4 | 8 | this.sp; }
  setpsw(v) { this.c = v >> 7 & 1; this.ac = v >> 6 & 1; this.f0 = v >> 5 & 1; this.bs = v >> 4 & 1; this.sp = v & 7; }
  push() { const s = 8 + 2 * this.sp; this.ram[s] = this.pc & 255; this.ram[s + 1] = this.psw() & 0xF0 | this.pc >> 8 & 15; this.sp = this.sp + 1 & 7; }
  pop(r) { this.sp = this.sp - 1 & 7; const s = 8 + 2 * this.sp, h = this.ram[s + 1]; this.pc = (h & 15) << 8 | this.ram[s]; if (r) { const sp = this.sp; this.setpsw(h & 0xF0 | sp); this.inisr = 0; } }
  add(v, k) { const l = (this.a & 15) + (v & 15) + k, s = this.a + v + k; this.ac = l > 15 ? 1 : 0; this.c = s > 255 ? 1 : 0; this.a = s & 255; }
  movxr(ad) { switch (ad >> 4 & 3) { case 2: return this.datic; case 3: this.full = false; return this.fromHost; default: return 0; } }
  movxw(ad, v) { switch (ad >> 4 & 3) { case 0: this.out0 = v; break; case 1: this.out1 = v; break; case 3: this.toHost = v; this.dav = true; } }
  tick() {
    if (!this.inisr) {
      if (this.ie && !this.intn()) { this.inisr = 1; this.busy(2); this.push(); this.pc = 3; return; }
      if (this.tirq) { this.tirq = 0; this.inisr = 1; this.busy(2); this.push(); this.pc = 7; return; }
    }
    const rom = this.rom, f = () => { const b = rom[this.pc & 0x7FF]; this.pc = this.pc & 0x800 | this.pc + 1 & 0x7FF; return b; };
    const op = f(), R = this.bs ? 24 : 0, ram = this.ram, lo = op & 15;
    const src = () => lo >= 8 ? ram[R + (op & 7)] : ram[ram[R + (op & 1)] & 127];     // register or @R0/@R1
    const dst = v => { if (lo >= 8) ram[R + (op & 7)] = v; else ram[ram[R + (op & 1)] & 127] = v; };
    const reg = lo >= 8 || lo === 0 || lo === 1;
    const jcc = x => { this.busy(1); const ad = this.pc & 0xF00 | f(); this.busy(1); if (x()) this.pc = ad; };
    const hi = op >> 4;
    if ((op & 0x1F) === 0x04) { const b = f(); this.pc = (this.inisr ? 0 : this.mb) << 11 | hi >> 1 << 8 | b; this.busy(2); return; }
    if ((op & 0x1F) === 0x14) { const b = f(); this.push(); this.pc = (this.inisr ? 0 : this.mb) << 11 | hi >> 1 << 8 | b; this.busy(2); return; }
    if ((op & 0x1F) === 0x12) return jcc(() => this.a >> (hi >> 1) & 1);
    if (reg) switch (hi) {
      case 0x1: this.busy(1); if (lo === 0xF || 1) dst(src() + 1 & 255); return;
      case 0x2: { this.busy(1); const v = src(); dst(this.a); this.a = v; return; }
      case 0x4: this.busy(1); this.a |= src(); return;
      case 0x5: this.busy(1); this.a &= src(); return;
      case 0x6: this.busy(1); this.add(src(), 0); return;
      case 0x7: this.busy(1); this.add(src(), this.c); return;
      case 0xA: this.busy(1); dst(this.a); return;
      case 0xB: { const b = f(); this.busy(2); dst(b); return; }
      case 0xD: this.busy(1); this.a ^= src(); return;
      case 0xF: this.busy(1); this.a = src(); return;
      case 0xC: if (lo >= 8) { this.busy(1); dst(src() - 1 & 255); return; } break;
      case 0xE: if (lo >= 8) { const b = f(); this.busy(2); const v = src() - 1 & 255; dst(v); if (v) this.pc = this.pc - 1 & 0xF00 | b; return; } break;
      case 0x8: if (lo < 2) { this.busy(2); this.a = this.movxr(ram[R + lo]); return; } break;
      case 0x9: if (lo < 2) { this.busy(2); this.movxw(ram[R + lo], this.a); return; } break;
      case 0x3: if (lo < 2) { this.busy(1); const ad = ram[R + lo] & 127, v = ram[ad]; ram[ad] = v & 0xF0 | this.a & 15; this.a = this.a & 0xF0 | v & 15; return; } break;
      case 0x0: if (lo === 9) { this.busy(2); this.a = this.rin1(); return; } if (lo === 10) { this.busy(2); this.a = this.rin2(); return; } if (lo === 0) { this.busy(1); return; } break;
    }
    switch (op) {
      case 0x39: this.busy(1); this.p1 = this.a; this.busy(1); return;
      case 0x3A: this.busy(1); this.p2 = this.a; this.busy(1); return;
      case 0x89: { const b = f(); this.busy(1); this.p1 |= b; this.busy(1); return; }
      case 0x8A: { const b = f(); this.busy(1); this.p2 |= b; this.busy(1); return; }
      case 0x99: { const b = f(); this.busy(1); this.p1 &= b; this.busy(1); return; }
      case 0x9A: { const b = f(); this.busy(1); this.p2 &= b; this.busy(1); return; }
      case 0x03: { const b = f(); this.busy(2); this.add(b, 0); return; }
      case 0x13: { const b = f(); this.busy(2); this.add(b, this.c); return; }
      case 0x23: this.a = f(); this.busy(2); return;
      case 0x43: this.a |= f(); this.busy(2); return;
      case 0x53: this.a &= f(); this.busy(2); return;
      case 0xD3: this.a ^= f(); this.busy(2); return;
      case 0x07: this.busy(1); this.a = this.a - 1 & 255; return;
      case 0x17: this.busy(1); this.a = this.a + 1 & 255; return;
      case 0x27: this.busy(1); this.a = 0; return;
      case 0x37: this.busy(1); this.a ^= 255; return;
      case 0x47: this.busy(1); this.a = (this.a << 4 | this.a >> 4) & 255; return;
      case 0x57: { this.busy(1); let v = this.a; if ((v & 15) > 9 || this.ac) { v += 6; if (v > 255) this.c = 1; } if ((v >> 4 & 15) > 9 || v > 255 || this.c) { v += 0x60; this.c = 1; } this.a = v & 255; return; }
      case 0x67: { this.busy(1); const b = this.a & 1; this.a = this.c << 7 | this.a >> 1; this.c = b; return; }
      case 0x77: this.busy(1); this.a = (this.a >> 1 | this.a << 7) & 255; return;
      case 0xE7: this.busy(1); this.a = (this.a << 1 | this.a >> 7) & 255; return;
      case 0xF7: { this.busy(1); const b = this.a >> 7; this.a = (this.a << 1 | this.c) & 255; this.c = b; return; }
      case 0x97: this.busy(1); this.c = 0; return;
      case 0xA7: this.busy(1); this.c ^= 1; return;
      case 0x85: this.busy(1); this.f0 = 0; return;
      case 0x95: this.busy(1); this.f0 ^= 1; return;
      case 0xA5: this.busy(1); this.f1 = 0; return;
      case 0xB5: this.busy(1); this.f1 ^= 1; return;
      case 0xC5: this.busy(1); this.bs = 0; return;
      case 0xD5: this.busy(1); this.bs = 1; return;
      case 0xE5: this.busy(1); this.mb = 0; return;
      case 0xF5: this.busy(1); this.mb = 1; return;
      case 0xC7: this.busy(1); this.a = this.psw(); return;
      case 0xD7: this.busy(1); this.setpsw(this.a); return;
      case 0x42: this.busy(1); this.a = this.t; return;
      case 0x62: this.busy(1); this.t = this.a; return;
      case 0x55: this.busy(1); this.tm = 1; this.pre = 0; return;
      case 0x45: this.busy(1); this.tm = 2; return;
      case 0x65: this.busy(1); this.tm = 0; return;
      case 0x25: this.busy(1); this.tie = 1; return;
      case 0x35: this.busy(1); this.tie = 0; this.tirq = 0; return;
      case 0x05: this.busy(1); this.ie = 1; return;
      case 0x15: this.busy(1); this.ie = 0; return;
      case 0xE3: this.busy(2); this.a = rom[0x300 | this.a]; return;
      case 0xA3: this.busy(2); this.a = rom[this.pc & 0x700 | this.a]; return;
      case 0xB3: this.busy(2); this.pc = this.pc & 0xF00 | rom[this.pc & 0x700 | this.a]; return;
      case 0x83: this.busy(2); this.pop(0); return;
      case 0x93: this.busy(2); this.pop(1); return;
      case 0x16: return jcc(() => { const v = this.tf; this.tf = 0; return v; });
      case 0x26: return jcc(() => !this.t0());
      case 0x36: return jcc(() => this.t0());
      case 0x46: return jcc(() => !this.t1);
      case 0x56: return jcc(() => this.t1);
      case 0x76: return jcc(() => this.f1);
      case 0xB6: return jcc(() => this.f0);
      case 0x86: return jcc(() => !this.intn());
      case 0x96: return jcc(() => this.a);
      case 0xC6: return jcc(() => !this.a);
      case 0xE6: return jcc(() => !this.c);
      case 0xF6: return jcc(() => this.c);
    }
    throw new Error('opcode ' + op.toString(16) + ' at ' + (this.pc - 1).toString(16));
  }
}
// Host with the timing of Firefox: reads each byte shortly after it is offered, sends three bytes at line 141 with a time limit.
class Host {
  constructor(p, cmd, line = 141) {
    this.p = p; this.cmd = cmd; this.msg = []; this.last = []; this.wait = 0; this.q = []; this.w = 0; this.refused = 0;
    p.onLine = l => { if (l === line) { const b = this.cmd(this); if (b && !this.q.length) { this.q = b.slice(); this.w = 0; this.t = 0; } } if (l === 60) { if (this.msg.length >= 6) this.last = this.msg.slice(0, 6); this.msg = []; } };
  }
  tick() {
    const p = this.p;
    if (p.dav) { if (++this.wait > 12) { this.msg.push(p.read()); this.wait = 0; } } else this.wait = 0;
    if (this.q.length) {
      if (this.w > 0) this.w--;
      else if (p.dak) { p.write(this.q.shift()); this.w = 8; this.t = 0; }
      else if (++this.t > 98) { this.q = []; this.refused++; }
    }
  }
}
module.exports = { Player, Host };
