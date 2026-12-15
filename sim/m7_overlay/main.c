// M7: Singe overlay plane. Fills overlay buffer A, enables the plane, runs code from DDR
// (I-cache + D-cache traffic) while the testbench sweeps lines, then fills buffer B and flips.
#define REG(a) (*(volatile unsigned *)(a))
#define DBG      REG(0x40000008)
#define INV      REG(0x4000000C)
#define OVL_CTRL REG(0x40000424)
#define OVL_PAL  REG(0x40000428)
#define OVL_A    ((volatile unsigned char *)0x20F80000)
#define OVL_B    ((volatile unsigned char *)0x20FA0000)
extern char __ddr1_vma[], __ddr1_end[], __ddr1_lma[];
extern char __ddr2_vma[], __ddr2_end[], __ddr2_lma[];
__attribute__((section(".ddrdata"))) unsigned buf[4096];

static void copyw(char *d, const char *s, const char *e_vma, const char *vma) {
    unsigned n = (unsigned)(e_vma - vma);
    for (unsigned i = 0; i < n; i += 4) *(volatile unsigned *)(d + i) = *(const unsigned *)(s + i);
}
#define BODY(x, salt) do { unsigned h = (x) ^ (salt); \
    for (unsigned i = 0; i < 4096; i++) { h = h * 1664525u + 1013904223u; \
        if (h & 0x100) buf[i] ^= h; else buf[i] += h >> 3; \
        if ((i & 255) == 7) h ^= buf[(h >> 7) & 4095] / ((i | 1)); } \
    for (unsigned i = 0; i < 4096; i += 17) h += buf[i]; return h; } while (0)
__attribute__((section(".ddr1"), noinline)) unsigned d1(unsigned x) { BODY(x, 0x1111); }
__attribute__((section(".ddr2"), noinline)) unsigned d2(unsigned x) { BODY(x, 0x2222); }

// Lines the testbench sweeps: 0..7 and 100..103.
static void fill(volatile unsigned char *b, unsigned k) {
    for (unsigned n = 0; n < 12; n++) {
        unsigned y = n < 8 ? n : 92 + n;
        for (unsigned x = 0; x < 360; x++)
            b[y * 360 + x] = (((x ^ y) & 0x1F) == 0) ? 0
                           : (unsigned char)(((k ? x * 3 + y : x + y * 3) % 251u) + 1u);
    }
}

#define NV ((volatile unsigned *)0x40002000)
int main(void) {
    // Save area: the testbench loaded bytes 0..15 = 0x10..0x1F through the ioctl port.
    if (NV[0] != 0x13121110u || NV[3] != 0x1F1E1D1Cu) { DBG = 0xBAD30000 | (NV[0] & 0xFFFF); for (;;); }
    NV[1] = 0xCAFEF00Du;                      // the testbench reads this back as an upload
    NV[1023] = 0x55AA55AAu;
    for (unsigned i = 0; i < 256; i++) OVL_PAL = (i << 24) | ((i * 0x010203u) & 0xFFFFFFu);
    fill(OVL_A, 0);
    OVL_CTRL = 1;
    DBG = 0xA1100000;
    copyw(__ddr1_vma, __ddr1_lma, __ddr1_end, __ddr1_vma);
    copyw(__ddr2_vma, __ddr2_lma, __ddr2_end, __ddr2_vma);
    INV = 3;
    for (unsigned i = 0; i < 4096; i++) buf[i] = i * 3;
    unsigned a = d1(123); a = d2(a); a = d1(a); a = d2(a);
    if (a != 0x230de6f2u) { DBG = 0xBAD10000 | (a & 0xFFFF); for (;;); }
    fill(OVL_B, 1);
    OVL_CTRL = 3;
    while (!((OVL_CTRL >> 2) & 1)) { }
    DBG = 0xB2200000;
    unsigned f0 = (OVL_CTRL >> 8) & 0xFF;
    while ((((OVL_CTRL >> 8) & 0xFF) - f0 & 0xFF) < 3) { }
    DBG = 0x600D0000 | (a & 0xFFFF);
    for (;;);
}
