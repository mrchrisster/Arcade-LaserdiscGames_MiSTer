/*
 * heap.c — Fast bare-metal DDR3 ram2 allocator + minimal libc for Tremor
 *
 * Uses a next-fit coalescing allocator over the 1 MB DDR3 ram2 Vorbis heap
 * (0x2008_0000 .. 0x2017_FFFF) with word-aligned memset/memcpy in calloc/realloc.
 */

#include <stddef.h>
#include <stdint.h>
#include "mmio.h"

#define HEAP_START  DDR2_VORBIS_HEAP
#define HEAP_SIZE   (1024U * 1024U)   /* 1 MB in DDR3 ram2 */

typedef struct block_hdr {
    uint32_t size;          /* payload size in bytes (8-byte aligned) */
    uint32_t is_free;
    struct block_hdr *next;
    struct block_hdr *prev;
} block_hdr_t;

static block_hdr_t *g_heap_head  = NULL;
static block_hdr_t *g_heap_rover = NULL;

void *memcpy(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);

void heap_reset(void)
{
    g_heap_head          = (block_hdr_t *)HEAP_START;
    g_heap_head->size    = HEAP_SIZE - sizeof(block_hdr_t);
    g_heap_head->is_free = 1U;
    g_heap_head->next    = NULL;
    g_heap_head->prev    = NULL;
    g_heap_rover         = g_heap_head;
}

static void *alloc_from(block_hdr_t *b, size_t size)
{
    if (b->size >= size + sizeof(block_hdr_t) + 16U) {
        block_hdr_t *nb = (block_hdr_t *)((uint8_t *)(b + 1) + size);
        nb->size    = b->size - size - sizeof(block_hdr_t);
        nb->is_free = 1U;
        nb->next    = b->next;
        nb->prev    = b;
        if (b->next) b->next->prev = nb;
        b->next      = nb;
        b->size      = (uint32_t)size;
        g_heap_rover = nb;
    } else {
        g_heap_rover = b->next ? b->next : g_heap_head;
    }
    b->is_free = 0U;
    return (void *)(b + 1);
}

void *malloc(size_t size)
{
    if (size == 0U) size = 8U;
    size = (size + 7U) & ~7U;

    if (!g_heap_head) heap_reset();

    block_hdr_t *start = g_heap_rover ? g_heap_rover : g_heap_head;
    for (block_hdr_t *b = start; b != NULL; b = b->next) {
        if (b->is_free && b->size >= size) return alloc_from(b, size);
    }
    for (block_hdr_t *b = g_heap_head; b != start && b != NULL; b = b->next) {
        if (b->is_free && b->size >= size) return alloc_from(b, size);
    }
    return NULL;
}

void free(void *ptr)
{
    if (!ptr) return;
    block_hdr_t *b = ((block_hdr_t *)ptr) - 1;
    b->is_free = 1U;

    if (b->next && b->next->is_free) {
        if (g_heap_rover == b->next) g_heap_rover = b;
        b->size += sizeof(block_hdr_t) + b->next->size;
        b->next  = b->next->next;
        if (b->next) b->next->prev = b;
    }
    if (b->prev && b->prev->is_free) {
        block_hdr_t *p = b->prev;
        if (g_heap_rover == b) g_heap_rover = p;
        p->size += sizeof(block_hdr_t) + b->size;
        p->next  = b->next;
        if (p->next) p->next->prev = p;
    }
}

void *calloc(size_t nmemb, size_t size)
{
    size_t total = nmemb * size;
    void *p = malloc(total);
    if (p) memset(p, 0, total);
    return p;
}

void *realloc(void *ptr, size_t size)
{
    if (!ptr) return malloc(size);
    if (size == 0U) {
        free(ptr);
        return NULL;
    }
    block_hdr_t *b = ((block_hdr_t *)ptr) - 1;
    size_t aligned = (size + 7U) & ~7U;
    if (b->size >= aligned) return ptr;

    void *np = malloc(size);
    if (!np) return NULL;
    memcpy(np, ptr, b->size);
    free(ptr);
    return np;
}

void *memcpy(void *dst, const void *src, size_t n)
{
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    while (n >= 4U && (((uintptr_t)d & 3U) == 0U) && (((uintptr_t)s & 3U) == 0U)) {
        *(uint32_t *)d = *(const uint32_t *)s;
        d += 4; s += 4; n -= 4;
    }
    while (n--) *d++ = *s++;
    return dst;
}

void *memmove(void *dst, const void *src, size_t n)
{
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        return memcpy(dst, src, n);
    } else if (d > s) {
        d += n; s += n;
        while (n--) *--d = *--s;
    }
    return dst;
}

void *memset(void *dst, int c, size_t n)
{
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    uint32_t v32 = ((uint32_t)v << 24) | ((uint32_t)v << 16) | ((uint32_t)v << 8) | v;
    while (n >= 4U && (((uintptr_t)d & 3U) == 0U)) {
        *(uint32_t *)d = v32;
        d += 4; n -= 4;
    }
    while (n--) *d++ = v;
    return dst;
}

int memcmp(const void *a, const void *b, size_t n)
{
    const uint8_t *pa = (const uint8_t *)a;
    const uint8_t *pb = (const uint8_t *)b;
    while (n--) {
        if (*pa != *pb) return (int)*pa - (int)*pb;
        pa++; pb++;
    }
    return 0;
}

void *memchr(const void *s, int c, size_t n)
{
    const uint8_t *p = (const uint8_t *)s;
    uint8_t ch = (uint8_t)c;
    while (n--) {
        if (*p == ch) return (void *)p;
        p++;
    }
    return NULL;
}

int abs(int x) { return (x < 0) ? -x : x; }
long labs(long x) { return (x < 0) ? -x : x; }

static int g_errno_val = 0;
int *__errno(void) { return &g_errno_val; }

void qsort(void *base, size_t nmemb, size_t size, int (*compar)(const void *, const void *))
{
    uint8_t *arr = (uint8_t *)base;
    if (nmemb < 2U) return;

    for (size_t gap = nmemb >> 1; gap > 0; gap >>= 1) {
        for (size_t i = gap; i < nmemb; i++) {
            for (size_t j = i; j >= gap; j -= gap) {
                uint8_t *a = arr + (j - gap) * size;
                uint8_t *b = arr + j * size;
                if (compar(a, b) <= 0) break;
                for (size_t k = 0; k < size; k++) {
                    uint8_t tmp = a[k];
                    a[k] = b[k];
                    b[k] = tmp;
                }
            }
        }
    }
}
