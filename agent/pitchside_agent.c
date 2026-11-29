// Pitchside agent: a tiny read-only memory reader loaded into Football Manager.
//
// Steam starts FM through pitchside_launch.sh, which sets DYLD_INSERT_LIBRARIES to this library.
// When FM starts, the agent opens a Unix socket that only the current user can use:
//   ~/Library/Application Support/Pitchside/agent.sock
// The Pitchside app connects to it and asks for a few primitive things: the loaded images, a census of
// C++ classes on the heap, the addresses of objects of given classes, and batches of bytes. All the
// knowledge about FM lives in the app; the agent never writes to the game's memory.
//
// The same file builds on Linux (reading its own process through /proc) so the protocol and the census
// can be tested without a Mac.
//
// Protocol (little-endian), one request at a time per connection:
//   request:  u32 length, then payload; payload[0] is the command
//   response: u32 length, then payload; payload[0] is 0 (ok) or 1 (error, rest is a UTF-8 message)
//   'P' ping          -> "pong"
//   'H' hello         -> JSON: agent version, pid, executable, images with their segments
//   'C' census        <- u16 n, filter bytes (substring of the engine image path)
//                     -> u64 heapBytes, u64 unreadBytes, u32 regions, u32 ms, u32 n,
//                        n x { u64 vtable, u64 count, i64 offsetToTop, u16 len, name }
//   'F' find          <- u32 n, n x u64 vtable
//                     -> u32 n, n x { u64 address, u32 index into the request }
//   'G' gather        <- u32 n, n x { u64 address, u32 length }
//                     -> n x { u8 ok, length bytes (zeros when not readable) }

#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#ifdef __APPLE__
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#else
#include <link.h>
#include <sys/uio.h>
#endif

#define AGENT_VERSION 1
#define MAX_IMAGES 8192      /* a big Mac game loads close to 1,000 images; the engine comes late */
#define MAX_SEGS 16
#define MAX_REGIONS 400000
#define MAX_OWN 64
#define CHUNK (16u << 20)
#define MAX_FRAME (256u << 20)
#define MAX_HITS 8000000u

// ------------------------------------------------------------------ memory the agent owns

// Every buffer the agent uses comes from mmap and is listed here, and the heap walk skips these ranges.
// Otherwise the scan would find copies of vtable pointers inside the agent's own tables and report them.
static struct { uintptr_t start, size; } own[MAX_OWN];
static pthread_mutex_t own_lock = PTHREAD_MUTEX_INITIALIZER;

static void *own_alloc(size_t size) {
    size = (size + 0xFFFF) & ~(size_t)0xFFFF;
    void *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) return NULL;
    pthread_mutex_lock(&own_lock);
    for (int i = 0; i < MAX_OWN; i++)
        if (own[i].size == 0) { own[i].start = (uintptr_t)p; own[i].size = size; break; }
    pthread_mutex_unlock(&own_lock);
    return p;
}

static void own_free(void *p) {
    if (!p) return;
    pthread_mutex_lock(&own_lock);
    for (int i = 0; i < MAX_OWN; i++)
        if (own[i].start == (uintptr_t)p) { munmap(p, own[i].size); own[i].start = own[i].size = 0; break; }
    pthread_mutex_unlock(&own_lock);
}

static int overlaps_own(uintptr_t start, uintptr_t size) {
    int hit = 0;
    pthread_mutex_lock(&own_lock);
    for (int i = 0; i < MAX_OWN; i++)
        if (own[i].size && start < own[i].start + own[i].size && own[i].start < start + size) { hit = 1; break; }
    pthread_mutex_unlock(&own_lock);
    return hit;
}

// A growable byte buffer for responses, also on own memory.
typedef struct { uint8_t *p; size_t len, cap; int failed; } buf_t;

static void buf_reserve(buf_t *b, size_t extra) {
    if (b->failed || b->len + extra <= b->cap) return;
    size_t cap = b->cap ? b->cap : (1u << 20);
    while (cap < b->len + extra) cap *= 2;
    uint8_t *n = own_alloc(cap);
    if (!n) { b->failed = 1; return; }
    if (b->p) { memcpy(n, b->p, b->len); own_free(b->p); }
    b->p = n; b->cap = cap;
}
static void put(buf_t *b, const void *d, size_t n) { buf_reserve(b, n); if (!b->failed) { memcpy(b->p + b->len, d, n); b->len += n; } }
static void put_u8(buf_t *b, uint8_t v) { put(b, &v, 1); }
static void put_u16(buf_t *b, uint16_t v) { put(b, &v, 2); }
static void put_u32(buf_t *b, uint32_t v) { put(b, &v, 4); }
static void put_u64(buf_t *b, uint64_t v) { put(b, &v, 8); }
static void put_str(buf_t *b, const char *s) { put(b, s, strlen(s)); }
static void put_json_str(buf_t *b, const char *s) {
    put_u8(b, '"');
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') { put_u8(b, '\\'); put_u8(b, c); }
        else if (c < 0x20) { char e[8]; snprintf(e, sizeof e, "\\u%04x", c); put_str(b, e); }
        else put_u8(b, c);
    }
    put_u8(b, '"');
}

// ------------------------------------------------------------------ safe reads

static int read_mem(uintptr_t addr, void *dst, size_t len) {
    if (len == 0) return 1;
#ifdef __APPLE__
    mach_vm_size_t got = 0;
    kern_return_t kr = mach_vm_read_overwrite(mach_task_self(), addr, len, (mach_vm_address_t)dst, &got);
    return kr == KERN_SUCCESS && got == len;
#else
    struct iovec local = { dst, len }, remote = { (void *)addr, len };
    return process_vm_readv(getpid(), &local, 1, &remote, 1, 0) == (ssize_t)len;
#endif
}

static uint64_t rd64(uintptr_t a) { uint64_t v = 0; return read_mem(a, &v, 8) ? v : 0; }

// ------------------------------------------------------------------ images and segments

typedef struct { char name[17]; uintptr_t start, end; } seg_t;
typedef struct { char path[512]; int system; uintptr_t lo, hi; int nseg; seg_t seg[MAX_SEGS]; } image_t;

static image_t *images;
static int nimages;

static int is_system_path(const char *p) {
#ifdef __APPLE__
    return !strncmp(p, "/usr/lib/", 9) || !strncmp(p, "/System/", 8) || !strncmp(p, "/Library/Apple/", 15);
#else
    return !strncmp(p, "/usr/lib", 8) || !strncmp(p, "/lib", 4) || p[0] == 0 || p[0] == '[';
#endif
}

static void add_segment(image_t *im, const char *name, uintptr_t s, uintptr_t e) {
    if (im->nseg >= MAX_SEGS || e <= s) return;
    seg_t *g = &im->seg[im->nseg++];
    snprintf(g->name, sizeof g->name, "%s", name);
    g->start = s; g->end = e;
    if (strcmp(name, "__LINKEDIT") != 0) {
        if (s < im->lo) im->lo = s;
        if (e > im->hi) im->hi = e;
    }
}

#ifdef __APPLE__
static void load_images(void) {
    if (!images) images = own_alloc(sizeof(image_t) * MAX_IMAGES);
    nimages = 0;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n && nimages < MAX_IMAGES; i++) {
        const struct mach_header_64 *h = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!h || h->magic != MH_MAGIC_64) continue;
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        const char *path = _dyld_get_image_name(i);
        image_t *im = &images[nimages];
        memset(im, 0, sizeof *im);
        snprintf(im->path, sizeof im->path, "%s", path ? path : "");
        im->system = is_system_path(im->path);
        im->lo = UINTPTR_MAX; im->hi = 0;
        const uint8_t *cmd = (const uint8_t *)(h + 1);
        for (uint32_t c = 0; c < h->ncmds; c++) {
            const struct load_command *lc = (const struct load_command *)cmd;
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *sc = (const struct segment_command_64 *)cmd;
                char name[17] = {0};
                memcpy(name, sc->segname, 16);
                if (strcmp(name, "__PAGEZERO") != 0 && sc->vmsize > 0)
                    add_segment(im, name, (uintptr_t)(sc->vmaddr + slide), (uintptr_t)(sc->vmaddr + slide + sc->vmsize));
            }
            if (lc->cmdsize == 0) break;
            cmd += lc->cmdsize;
        }
        if (im->hi > im->lo) nimages++;
    }
}
#else
static int phdr_cb(struct dl_phdr_info *info, size_t size, void *data) {
    (void)size; (void)data;
    if (nimages >= MAX_IMAGES) return 1;
    image_t *im = &images[nimages];
    memset(im, 0, sizeof *im);
    const char *path = info->dlpi_name;
    if (!path || !*path) {   // the main executable
        ssize_t n = readlink("/proc/self/exe", im->path, sizeof im->path - 1);
        if (n > 0) im->path[n] = 0;
    } else snprintf(im->path, sizeof im->path, "%s", path);
    im->system = is_system_path(im->path);
    im->lo = UINTPTR_MAX; im->hi = 0;
    for (int i = 0; i < info->dlpi_phnum; i++) {
        const ElfW(Phdr) *ph = &info->dlpi_phdr[i];
        if (ph->p_type != PT_LOAD) continue;
        uintptr_t s = info->dlpi_addr + ph->p_vaddr, e = s + ph->p_memsz;
        s &= ~(uintptr_t)0xFFF;
        const char *name = (ph->p_flags & PF_X) ? "__TEXT" : (ph->p_flags & PF_W) ? "__DATA" : "__CONST";
        add_segment(im, name, s, e);
    }
    if (im->hi > im->lo) nimages++;
    return 0;
}
static void load_images(void) {
    if (!images) images = own_alloc(sizeof(image_t) * MAX_IMAGES);
    nimages = 0;
    dl_iterate_phdr(phdr_cb, NULL);
}
#endif

static int in_any_image(uintptr_t a) {
    for (int i = 0; i < nimages; i++)
        for (int s = 0; s < images[i].nseg; s++)
            if (a >= images[i].seg[s].start && a < images[i].seg[s].end) return 1;
    return 0;
}

// Address ranges where vtables can live: data segments of the engine image(s).
typedef struct { uintptr_t lo, hi; } range_t;
static range_t vt[256];
static int nvt;
static uintptr_t vtmin, vtmax;

static void build_vt_ranges(const char *filter) {
    nvt = 0; vtmin = UINTPTR_MAX; vtmax = 0;
    for (int i = 0; i < nimages; i++) {
        image_t *im = &images[i];
        if (im->system) continue;
        if (filter && *filter && !strcasestr(im->path, filter)) continue;
        for (int s = 0; s < im->nseg && nvt < 256; s++) {
            const char *n = im->seg[s].name;
            if (strncmp(n, "__DATA", 6) && strncmp(n, "__AUTH", 6) && strcmp(n, "__CONST")) continue;
            vt[nvt].lo = im->seg[s].start; vt[nvt].hi = im->seg[s].end; nvt++;
            if (im->seg[s].start < vtmin) vtmin = im->seg[s].start;
            if (im->seg[s].end > vtmax) vtmax = im->seg[s].end;
        }
    }
}

static inline int in_vt(uintptr_t a) {
    if (a < vtmin || a >= vtmax) return 0;
    for (int i = 0; i < nvt; i++) if (a >= vt[i].lo && a < vt[i].hi) return 1;
    return 0;
}

// ------------------------------------------------------------------ heap regions

static range_t *regions;
static int nregions;
static uint64_t heap_bytes;

static void load_regions(void) {
    if (!regions) regions = own_alloc(sizeof(range_t) * MAX_REGIONS);
    nregions = 0; heap_bytes = 0;
#ifdef __APPLE__
    mach_vm_address_t addr = 0;
    for (int guard = 0; guard < 2000000 && nregions < MAX_REGIONS; guard++) {
        mach_vm_size_t size = 0;
        vm_region_basic_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
        mach_port_t obj = MACH_PORT_NULL;
        kern_return_t kr = mach_vm_region(mach_task_self(), &addr, &size, VM_REGION_BASIC_INFO_64,
                                          (vm_region_info_t)&info, &count, &obj);
        if (kr != KERN_SUCCESS) break;
        if (obj != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), obj);
        int rw = (info.protection & (VM_PROT_READ | VM_PROT_WRITE)) == (VM_PROT_READ | VM_PROT_WRITE);
        int ex = (info.protection & VM_PROT_EXECUTE) != 0;
        if (rw && !ex && size >= 0x1000 && !in_any_image(addr) && !overlaps_own(addr, size)) {
            regions[nregions].lo = addr; regions[nregions].hi = addr + size; nregions++;
            heap_bytes += size;
        }
        if (addr + size <= addr) break;
        addr += size;
    }
#else
    FILE *f = fopen("/proc/self/maps", "r");
    if (!f) return;
    char line[1024];
    while (fgets(line, sizeof line, f) && nregions < MAX_REGIONS) {
        unsigned long s, e; char perms[8] = {0}; char path[512] = {0};
        if (sscanf(line, "%lx-%lx %7s %*s %*s %*s %511[^\n]", &s, &e, perms, path) < 3) continue;
        if (perms[0] != 'r' || perms[1] != 'w' || perms[2] == 'x') continue;
        const char *p = path; while (*p == ' ') p++;
        if (*p == '/' || !strcmp(p, "[stack]") || !strcmp(p, "[vvar]")) continue;
        if (e - s < 0x1000 || in_any_image(s) || overlaps_own(s, e - s)) continue;
        regions[nregions].lo = s; regions[nregions].hi = e; nregions++;
        heap_bytes += e - s;
    }
    fclose(f);
#endif
}

// Walk every heap region in chunks; visit(chunkBase, words, count, ctx) sees 8-byte aligned words.
typedef void (*visit_fn)(uintptr_t base, const uint64_t *w, size_t n, void *ctx);

static uint64_t walk_heap(visit_fn visit, void *ctx) {
    static uint8_t *chunk;
    if (!chunk) chunk = own_alloc(CHUNK);
    uint64_t unread = 0;
    if (!chunk) return heap_bytes;
    for (int r = 0; r < nregions; r++) {
        uintptr_t pos = regions[r].lo & ~(uintptr_t)7, end = regions[r].hi;
        while (pos < end) {
            size_t want = end - pos < CHUNK ? end - pos : CHUNK;
            if (!read_mem(pos, chunk, want)) {
                size_t fine = want < (1u << 20) ? want : (1u << 20);
                if (fine == want || !read_mem(pos, chunk, fine)) { pos += fine; unread += fine; continue; }
                want = fine;
            }
            visit(pos, (const uint64_t *)chunk, want / 8, ctx);
            pos += want;
        }
    }
    return unread;
}

// ------------------------------------------------------------------ census

typedef struct { uint64_t key, count; } slot_t;
typedef struct { slot_t *t; size_t cap, used; } table_t;

static int table_init(table_t *h, size_t cap) {
    h->t = own_alloc(cap * sizeof(slot_t)); h->cap = cap; h->used = 0;
    return h->t != NULL;
}

static void table_add(table_t *h, uint64_t k) {
    size_t i = (size_t)((k >> 3) * 0x9E3779B97F4A7C15ULL) & (h->cap - 1);
    for (;;) {
        if (h->t[i].key == k) { h->t[i].count++; return; }
        if (h->t[i].key == 0) {
            if (h->used * 4 >= h->cap * 3) return;          // full: stop adding new keys, keep counting old ones
            h->t[i].key = k; h->t[i].count = 1; h->used++; return;
        }
        i = (i + 1) & (h->cap - 1);
    }
}

static void census_visit(uintptr_t base, const uint64_t *w, size_t n, void *ctx) {
    (void)base;
    table_t *h = ctx;
    for (size_t i = 0; i < n; i++) {
        uint64_t v = w[i];
        if (v >= vtmin && v < vtmax && in_vt((uintptr_t)v)) table_add(h, v);
    }
}

static uint32_t now_ms(void) { struct timeval tv; gettimeofday(&tv, NULL); return (uint32_t)(tv.tv_sec * 1000 + tv.tv_usec / 1000); }

// C++ class of a vtable (Itanium ABI, as clang uses on macOS): [vt-16] offset-to-top, [vt-8] typeinfo,
// typeinfo+8 the mangled name. Returns 0 when it doesn't look like a vtable.
static int class_info(uintptr_t v, int64_t *ott, char *name, size_t namecap) {
    int64_t o = (int64_t)rd64(v - 16);
    uint64_t ti = rd64(v - 8);
    name[0] = 0;
    if (!(o <= 0 && o > -0x10000 && ti && in_any_image(ti))) return 0;
    *ott = o;
    uint64_t np = rd64(ti + 8);
    if (np && in_any_image(np)) {
        char tmp[128];
        if (!read_mem(np, tmp, sizeof tmp)) {
            /* the name may end near an unmapped page: read only up to the end of its page */
            size_t room = 0x4000 - (size_t)(np & 0x3FFF);
            if (room > sizeof tmp) room = sizeof tmp;
            if (!read_mem(np, tmp, room)) tmp[0] = 0; else tmp[room - 1] = 0;
        }
        tmp[sizeof tmp - 1] = 0;
        size_t L = strnlen(tmp, sizeof tmp);
        int ok = L > 0;
        for (size_t i = 0; i < L; i++) if ((unsigned char)tmp[i] < 0x20 || (unsigned char)tmp[i] > 0x7E) { ok = 0; break; }
        if (ok) snprintf(name, namecap, "%s", tmp);
    }
    return 1;
}

static void cmd_census(const uint8_t *req, size_t len, buf_t *out) {
    char filter[256] = {0};
    if (len >= 3) {
        uint16_t n; memcpy(&n, req + 1, 2);
        if (n > 255) n = 255;
        if ((size_t)n + 3 <= len) memcpy(filter, req + 3, n);
    }
    uint32_t t0 = now_ms();
    load_images();
    build_vt_ranges(filter);
    table_t h;
    if (!table_init(&h, 1u << 22)) { put_u8(out, 1); put_str(out, "out of memory"); return; }
    load_regions();
    uint64_t unread = nvt ? walk_heap(census_visit, &h) : heap_bytes;
    put_u8(out, 0);
    put_u64(out, heap_bytes); put_u64(out, unread); put_u32(out, (uint32_t)nregions);
    put_u32(out, now_ms() - t0);
    size_t countAt = out->len; put_u32(out, 0);
    uint32_t n = 0;
    char name[128];
    for (size_t i = 0; i < h.cap; i++) {
        if (!h.t[i].key) continue;
        int64_t ott;
        if (!class_info((uintptr_t)h.t[i].key, &ott, name, sizeof name)) continue;
        uint16_t nl = (uint16_t)strlen(name);
        put_u64(out, h.t[i].key); put_u64(out, h.t[i].count); put(out, &ott, 8); put_u16(out, nl); put(out, name, nl);
        n++;
    }
    if (!out->failed) memcpy(out->p + countAt, &n, 4);
    own_free(h.t);
}

// ------------------------------------------------------------------ find

typedef struct { uint64_t *wanted; uint32_t nwanted; buf_t *out; uint32_t hits; } find_ctx;

static void find_visit(uintptr_t base, const uint64_t *w, size_t n, void *vctx) {
    find_ctx *c = vctx;
    for (size_t i = 0; i < n; i++) {
        uint64_t v = w[i];
        if (v < vtmin || v >= vtmax) continue;
        uint32_t lo = 0, hi = c->nwanted;                  // wanted is sorted
        while (lo < hi) { uint32_t m = (lo + hi) / 2; if (c->wanted[m] < v) lo = m + 1; else hi = m; }
        if (lo < c->nwanted && c->wanted[lo] == v && c->hits < MAX_HITS) {
            put_u64(c->out, base + i * 8); put_u32(c->out, lo); c->hits++;
        }
    }
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b; return x < y ? -1 : x > y;
}

static void cmd_find(const uint8_t *req, size_t len, buf_t *out) {
    uint32_t n = 0;
    if (len >= 5) memcpy(&n, req + 1, 4);
    if (n == 0 || n > 4096 || 5 + (size_t)n * 8 > len) { put_u8(out, 1); put_str(out, "bad find request"); return; }
    uint64_t *wanted = own_alloc((size_t)n * 8);
    if (!wanted) { put_u8(out, 1); put_str(out, "out of memory"); return; }
    memcpy(wanted, req + 5, (size_t)n * 8);
    // Keep the caller's order for the index in the reply: sort a copy, then map back.
    uint64_t *sorted = own_alloc((size_t)n * 8);
    memcpy(sorted, wanted, (size_t)n * 8);
    qsort(sorted, n, 8, cmp_u64);
    vtmin = UINTPTR_MAX; vtmax = 0;
    for (uint32_t i = 0; i < n; i++) { if (sorted[i] < vtmin) vtmin = sorted[i]; if (sorted[i] + 1 > vtmax) vtmax = sorted[i] + 1; }
    load_images();
    load_regions();
    put_u8(out, 0);
    size_t countAt = out->len; put_u32(out, 0);
    find_ctx c = { sorted, n, out, 0 };
    walk_heap(find_visit, &c);
    if (!out->failed) {
        memcpy(out->p + countAt, &c.hits, 4);
        // Translate sorted indices back to request indices.
        uint32_t *map = own_alloc((size_t)n * 4);
        for (uint32_t i = 0; i < n; i++)
            for (uint32_t j = 0; j < n; j++) if (wanted[j] == sorted[i]) { map[i] = j; break; }
        for (uint32_t k = 0; k < c.hits; k++) {
            uint8_t *rec = out->p + countAt + 4 + (size_t)k * 12 + 8;
            uint32_t si; memcpy(&si, rec, 4); memcpy(rec, &map[si], 4);
        }
        own_free(map);
    }
    own_free(sorted); own_free(wanted);
}

// ------------------------------------------------------------------ gather

static void cmd_gather(const uint8_t *req, size_t len, buf_t *out) {
    uint32_t n = 0;
    if (len >= 5) memcpy(&n, req + 1, 4);
    if (5 + (size_t)n * 12 > len) { put_u8(out, 1); put_str(out, "bad gather request"); return; }
    uint64_t total = 0;
    for (uint32_t i = 0; i < n; i++) { uint32_t l; memcpy(&l, req + 5 + i * 12 + 8, 4); total += l + 1; }
    if (total > MAX_FRAME - 16) { put_u8(out, 1); put_str(out, "gather too large"); return; }
    put_u8(out, 0);
    buf_reserve(out, total);
    if (out->failed) return;
    for (uint32_t i = 0; i < n; i++) {
        uint64_t a; uint32_t l;
        memcpy(&a, req + 5 + i * 12, 8); memcpy(&l, req + 5 + i * 12 + 8, 4);
        uint8_t *dst = out->p + out->len + 1;
        int ok = a >= 0x1000 && read_mem((uintptr_t)a, dst, l);
        if (!ok) {
            // A window that runs off the end of a mapping: keep what can be read, page by page.
            memset(dst, 0, l);
            ok = 0;
            for (uint32_t off = 0; off < l && a >= 0x1000; off += 0x100) {
                uint32_t step = l - off < 0x100 ? l - off : 0x100;
                if (read_mem((uintptr_t)(a + off), dst + off, step)) ok = 2;
            }
        }
        out->p[out->len] = (uint8_t)ok;
        out->len += 1 + l;
    }
}

// ------------------------------------------------------------------ hello

static void cmd_hello(buf_t *out) {
    load_images();
    put_u8(out, 0);
    char exe[1024] = {0};
#ifdef __APPLE__
    uint32_t sz = sizeof exe; if (_NSGetExecutablePath(exe, &sz) != 0) exe[0] = 0;
#else
    ssize_t r = readlink("/proc/self/exe", exe, sizeof exe - 1); if (r > 0) exe[r] = 0;
#endif
    char head[128];
    snprintf(head, sizeof head, "{\"agent\":\"pitchside-agent\",\"version\":%d,\"pid\":%d,\"exe\":", AGENT_VERSION, (int)getpid());
    put_str(out, head); put_json_str(out, exe);
    put_str(out, ",\"images\":[");
    for (int i = 0; i < nimages; i++) {
        if (i) put_u8(out, ',');
        put_str(out, "{\"path\":"); put_json_str(out, images[i].path);
        put_str(out, images[i].system ? ",\"system\":true,\"segments\":[" : ",\"system\":false,\"segments\":[");
        for (int s = 0; s < images[i].nseg; s++) {
            char seg[160];
            snprintf(seg, sizeof seg, "%s[\"%s\",%llu,%llu]", s ? "," : "", images[i].seg[s].name,
                     (unsigned long long)images[i].seg[s].start, (unsigned long long)images[i].seg[s].end);
            put_str(out, seg);
        }
        put_str(out, "]}");
    }
    put_str(out, "]}");
}

// ------------------------------------------------------------------ socket server

static int read_full(int fd, void *p, size_t n) {
    uint8_t *b = p;
    while (n) { ssize_t r = read(fd, b, n); if (r <= 0) { if (r < 0 && errno == EINTR) continue; return 0; } b += r; n -= (size_t)r; }
    return 1;
}
static int write_full(int fd, const void *p, size_t n) {
    const uint8_t *b = p;
    while (n) {
#ifdef MSG_NOSIGNAL
        ssize_t r = send(fd, b, n, MSG_NOSIGNAL);
#else
        ssize_t r = write(fd, b, n);   /* SO_NOSIGPIPE is set on the socket */
#endif
        if (r <= 0) { if (r < 0 && errno == EINTR) continue; return 0; }
        b += r; n -= (size_t)r;
    }
    return 1;
}

static void serve(int fd) {
    uint8_t *req = NULL; size_t reqcap = 0;
    buf_t out = {0};
    for (;;) {
        uint32_t len;
        if (!read_full(fd, &len, 4) || len == 0 || len > MAX_FRAME) break;
        if (len > reqcap) {
            own_free(req);
            reqcap = (len + 0xFFFF) & ~(size_t)0xFFFF;
            req = own_alloc(reqcap);
            if (!req) break;
        }
        if (!read_full(fd, req, len)) break;
        out.len = 0; out.failed = 0;
        switch (req[0]) {
            case 'P': put_u8(&out, 0); put_str(&out, "pong"); break;
            case 'H': cmd_hello(&out); break;
            case 'C': cmd_census(req, len, &out); break;
            case 'F': cmd_find(req, len, &out); break;
            case 'G': cmd_gather(req, len, &out); break;
            default: put_u8(&out, 1); put_str(&out, "unknown command"); break;
        }
        if (out.failed) { out.len = 0; out.failed = 0; put_u8(&out, 1); put_str(&out, "out of memory"); }
        uint32_t olen = (uint32_t)out.len;
        if (!write_full(fd, &olen, 4) || !write_full(fd, out.p, out.len)) break;
        // Don't sit on big buffers between requests.
        if (out.cap > (64u << 20)) { own_free(out.p); out.p = NULL; out.cap = 0; }
    }
    own_free(req); own_free(out.p);
    close(fd);
}

static char sock_path[1024];

static void *server_main(void *arg) {
    (void)arg;
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return NULL;
    struct sockaddr_un a; memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    if (strlen(sock_path) >= sizeof a.sun_path) { close(s); return NULL; }
    strcpy(a.sun_path, sock_path);
    unlink(sock_path);
    mode_t old = umask(0077);
    int ok = bind(s, (struct sockaddr *)&a, sizeof a) == 0;
    umask(old);
    if (!ok || listen(s, 4) != 0) { close(s); return NULL; }
    chmod(sock_path, 0600);
    for (;;) {
        int c = accept(s, NULL, NULL);
        if (c < 0) { if (errno == EINTR) continue; break; }
#ifdef SO_NOSIGPIPE
        { int one = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one); }  /* never let a closed app kill FM */
#endif
        serve(c);
    }
    close(s);
    return NULL;
}

// Start only inside Football Manager itself: DYLD_INSERT_LIBRARIES is inherited by any helper process
// the game launches, and those mustn't take over the socket.
static int wanted_process(void) {
    if (getenv("PITCHSIDE_AGENT_ANY")) return 1;
    char exe[1024] = {0};
#ifdef __APPLE__
    uint32_t sz = sizeof exe; if (_NSGetExecutablePath(exe, &sz) != 0) return 0;
#else
    ssize_t r = readlink("/proc/self/exe", exe, sizeof exe - 1); if (r <= 0) return 0; exe[r] = 0;
#endif
    const char *base = strrchr(exe, '/');
    base = base ? base + 1 : exe;
    // the game's own binary ("Football Manager 27" in FM27's fm.app, "fm" in older builds),
    // not a crash reporter or other helper inside the bundle
    if (!strstr(exe, "Football Manager")) return 0;
    return strcmp(base, "fm") == 0 || strncmp(base, "Football Manager", 16) == 0;
}

__attribute__((constructor)) static void pitchside_agent_start(void) {
    if (!wanted_process()) return;
    const char *override = getenv("PITCHSIDE_AGENT_SOCK");
    if (override && *override) snprintf(sock_path, sizeof sock_path, "%s", override);
    else {
        const char *home = getenv("HOME");
        if (!home || !*home) return;
        char dir[900];
        snprintf(dir, sizeof dir, "%s/Library/Application Support/Pitchside", home);
        mkdir(dir, 0755);
        snprintf(sock_path, sizeof sock_path, "%s/agent.sock", dir);
    }
    pthread_t t;
    pthread_attr_t at; pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    pthread_create(&t, &at, server_main, NULL);
    pthread_attr_destroy(&at);
}
