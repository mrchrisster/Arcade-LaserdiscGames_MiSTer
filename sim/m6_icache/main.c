// M6: execute code from DDR3 ram2 through the I-cache.
#define REG(a) (*(volatile unsigned *)(a))
#define DBG    REG(0x40000008)
#define INV    REG(0x4000000C)
extern char __ddr1_vma[], __ddr1_end[], __ddr1_lma[];
extern char __ddr2_vma[], __ddr2_end[], __ddr2_lma[];
__attribute__((section(".ddrdata"))) unsigned buf[4096];

static void copyw(char *d, const char *s, const char *e_vma, const char *vma) {
    unsigned n = (unsigned)(e_vma - vma);
    for (unsigned i = 0; i < n; i += 4) *(volatile unsigned *)(d + i) = *(const unsigned *)(s + i);
}
// Body shared by the DDR and ROM copies: a loop with branches, mul/div, DDR loads/stores.
#define BODY(x, salt) do { unsigned h = (x) ^ (salt); \
    for (unsigned i = 0; i < 4096; i++) { h = h * 1664525u + 1013904223u; \
        if (h & 0x100) buf[i] ^= h; else buf[i] += h >> 3; \
        if ((i & 255) == 7) h ^= buf[(h >> 7) & 4095] / ((i | 1)); } \
    for (unsigned i = 0; i < 4096; i += 17) h += buf[i]; return h; } while (0)

__attribute__((section(".ddr1"), noinline)) unsigned d1(unsigned x) { BODY(x, 0x1111); }
__attribute__((section(".ddr2"), noinline)) unsigned d2(unsigned x) { BODY(x, 0x2222); }
__attribute__((noinline)) unsigned r1(unsigned x) { BODY(x, 0x1111); }
__attribute__((noinline)) unsigned r2(unsigned x) { BODY(x, 0x2222); }
// Leaf, position-independent: copied over d1 to test invalidation.
__attribute__((section(".ddr2"), noinline)) unsigned d3(unsigned x) { return x * 7u + 0x5a5a; }

int main(void) {
    copyw(__ddr1_vma, __ddr1_lma, __ddr1_end, __ddr1_vma);
    copyw(__ddr2_vma, __ddr2_lma, __ddr2_end, __ddr2_vma);
    INV = 3;
    for (unsigned i = 0; i < 4096; i++) buf[i] = i * 3;
    unsigned a = d1(123); a = d2(a); a = d1(a); a = d2(a);   // d1/d2 share I-cache sets
    for (unsigned i = 0; i < 4096; i++) buf[i] = i * 3;
    unsigned b = r1(123); b = r2(b); b = r1(b); b = r2(b);
    if (a != b) { DBG = 0xBAD10000 | (a & 0xFFFF); for (;;); }
    // Overwrite d1 with d3's code, invalidate, call through d1's address.
    char *d3p = (char *)d3;
    for (unsigned i = 0; i < 64; i += 4) *(volatile unsigned *)(__ddr1_vma + i) = *(volatile unsigned *)(d3p + i);
    INV = 2;
    unsigned c = ((unsigned (*)(unsigned))__ddr1_vma)(1000);
    if (c != 1000u * 7u + 0x5a5a) { DBG = 0xBAD20000 | (c & 0xFFFF); for (;;); }
    DBG = 0x600D0000 | (a & 0xFFFF);
    for (;;);
}
