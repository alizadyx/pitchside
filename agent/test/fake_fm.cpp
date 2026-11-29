// A stand-in for Football Manager's heap, for testing the agent and the Swift scanner on Linux.
// The classes copy FM27's Mac layout as Pitchside's offsets.fm27-mac.json describes it:
//   db::ACTUAL_PLAYER                  player block 0x278, person sub-object at 0x278, tail at 0x388
//   db::ACTUAL_NON_PLAYER              staff block 0xF8,   person at 0xF8,  tail at 0x208
//   db::ACTUAL_PLAYER_AND_NON_PLAYER   player 0x278 + staff 0xF8, person at 0x370, tail at 0x480
//   db::TEAM, db::CLUB, db::COMP       sub-object 0
// g++ uses the same Itanium C++ ABI as clang on macOS, so vtables, offset-to-top and RTTI names match.
//
// Run: PITCHSIDE_AGENT_ANY=1 PITCHSIDE_AGENT_SOCK=/tmp/ps.sock LD_PRELOAD=libpitchside_agent.so ./fake_fm
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unistd.h>
#include <vector>

namespace db {
struct PlayerBlock { virtual ~PlayerBlock() {} uint8_t pad[0x270]; };
struct StaffBlock { virtual ~StaffBlock() {} uint8_t pad[0xF0]; };
struct PersonBlock { virtual ~PersonBlock() {} uint8_t pad[0x108]; };
struct Tail { virtual ~Tail() {} uint8_t pad[0x100]; };
struct ACTUAL_PLAYER : PlayerBlock, PersonBlock, Tail {};
struct ACTUAL_NON_PLAYER : StaffBlock, PersonBlock, Tail {};
struct ACTUAL_PLAYER_AND_NON_PLAYER : PlayerBlock, StaffBlock, PersonBlock, Tail {};
struct TEAM { virtual ~TEAM() {} uint8_t pad[0x100]; };
struct CLUB { virtual ~CLUB() {} uint8_t pad[0x100]; };
struct COMP { virtual ~COMP() {} uint8_t pad[0x100]; };
struct NATION { virtual ~NATION() {} uint8_t pad[0x80]; };
}
// One player's stats in one match. Laid out like FM27 Analyst's Windows map, but 8 bytes later, to check that
// the scanner finds the shift on its own.
struct GAME_MATCH_PLAYER_STATS { virtual ~GAME_MATCH_PLAYER_STATS() {} uint8_t pad[0x140]; };

static_assert(sizeof(db::PlayerBlock) == 0x278, "player block");
static_assert(sizeof(db::StaffBlock) == 0xF8, "staff block");
static_assert(sizeof(db::PersonBlock) == 0x110, "person block");

template <class T> static void put(void *base, int off, T v) { memcpy((uint8_t *)base + off, &v, sizeof v); }
static uint32_t fmdate(int y, int doy) { return ((uint32_t)y << 16) | (uint32_t)doy; }

// FM strings: indirect = [field] -> p, text at p+4. Nested = [field] -> outer, [outer] -> inner, text at inner+4.
static void *text(const char *s) {
    size_t n = strlen(s);
    uint8_t *p = (uint8_t *)calloc(1, n + 8);
    uint32_t len = (uint32_t)n; memcpy(p, &len, 4); memcpy(p + 4, s, n);
    return p;
}
static void *nested(const char *s) { void **outer = (void **)calloc(1, 16); outer[0] = text(s); return outer; }

static db::NATION *nation(const char *name) {
    auto *n = new db::NATION(); put(n, 0x20, text(name)); put(n, 0x30, text(name)); return n;
}
static db::COMP *comp(const char *name) { auto *c = new db::COMP(); put(c, 0x40, text(name)); return c; }
static db::CLUB *club(const char *name) { auto *c = new db::CLUB(); put(c, 0xC0, text(name)); return c; }

static db::TEAM *team(db::CLUB *c, db::COMP *cp, uint16_t rep, uint8_t age) {
    auto *t = new db::TEAM();
    put(t, 0x30, (void *)c); put(t, 0x50, (void *)cp); put<uint16_t>(t, 0xA8, rep); put<uint8_t>(t, 0x2C, age);
    void *sched = calloc(1, 0x100); put<uint32_t>(sched, 0x94, fmdate(2028, 62)); put(t, 0xA0, sched);
    return t;
}

static void *contract(db::TEAM *t, uint32_t wage, int expYear, uint8_t job, uint8_t flags) {
    void *c = calloc(1, 0x80);
    put(c, 0x10, (void *)t); put<uint32_t>(c, 0x20, wage); put<uint8_t>(c, 0x26, job);
    put<uint32_t>(c, 0x44, fmdate(2028, 61)); put<uint32_t>(c, 0x48, fmdate(expYear, 181)); put<uint8_t>(c, 0x57, flags);
    return c;
}

// Person sub-object fields (relative to the person sub-object).
static void person(uint8_t *p, uint32_t uid, const char *first, const char *second, const char *common,
                   db::NATION *nat, void *con, bool female) {
    put(p, 0x20, nested(first)); put(p, 0x28, nested(second));
    put(p, 0x30, common ? nested(common) : (void *)nullptr);
    put(p, 0x38, (void *)nat);
    for (int i = 0; i < 8; i++) put<uint8_t>(p, 0x40 + i, (uint8_t)(10 + i));
    put<uint32_t>(p, 0x58, fmdate(2001, 100));
    put(p, 0x78, con);
    put<uint32_t>(p, 0x11C, uid);
    put<uint32_t>(p, 0xE0, uid + 50000);             // database index (match records point at it; not at +0x8 as on Windows)
    put<uint8_t>(p, 0x129, female ? 0x10 : 0);
}

// Player block fields (relative to the start of the whole object).
static void player_block(uint8_t *o, uint16_t ca, uint16_t pa, uint8_t attr) {
    put<uint16_t>(o, 0x25C, ca); put<uint16_t>(o, 0x25E, pa);
    put<uint16_t>(o, 0x258, 3000); put<uint16_t>(o, 0x25A, 2000); put<uint16_t>(o, 0x226, 183);
    put<uint32_t>(o, 0x22C, 250000); put<uint32_t>(o, 0x230, 0xFFFFFFFFu);
    for (int i = 0; i < 0x36; i++) put<uint8_t>(o, 0x157 + i, (uint8_t)(attr * 5));
    put<uint8_t>(o, 0x157 + 0x18, 15 * 5); put<uint8_t>(o, 0x157 + 0x19, 8 * 5);   // left 15, right 8
    for (int i = 0; i < 15; i++) put<uint8_t>(o, 0x148 + i, 1);
    put<uint8_t>(o, 0x148 + 12, 20);                                              // ST natural
    put<int16_t>(o, 0x254, 9300); put<int16_t>(o, 0x250, 8100); put<int16_t>(o, 0x252, 150);  // fitness
    // injury list holder -> vector<injury*>; empty for most players
    void **vec = (void **)calloc(1, 24); put(o, 0xF0, (void *)vec);
}

// Adds an injury that started on day `doy` of 2028 and lasts min..max days.
static void injure(uint8_t *o, int doy, uint16_t minDays, uint16_t maxDays) {
    void **vec = *(void ***)(o + 0xF0);
    void *inj = calloc(1, 0x40);
    put<uint32_t>(inj, 0x20, fmdate(2028, doy)); put<uint16_t>(inj, 0x28, maxDays); put<uint16_t>(inj, 0x2A, minDays);
    void **arr = (void **)calloc(2, 8); arr[0] = inj;
    vec[0] = arr; vec[1] = arr + 1; vec[2] = arr + 1;
}

int main() {
    auto *eng = nation("England");
    auto *nl = comp("Enterprise National League");
    auto *hc = club("Horsham");
    auto *first = team(hc, nl, 2954, 100), *u18 = team(hc, comp("National U18 League"), 502, 18);
    auto *other = team(club("Dartford"), nl, 2800, 100);
    std::vector<void *> squad1, squad18;

    // 200 players at Horsham's first team, 20 at the U18s, 50 elsewhere, 5 women.
    std::vector<db::ACTUAL_PLAYER *> keep;
    for (int i = 0; i < 275; i++) {
        auto *pl = new db::ACTUAL_PLAYER();
        uint8_t *o = (uint8_t *)pl, *pers = o + 0x278;
        db::TEAM *t = i < 200 ? first : i < 220 ? u18 : other;
        char fn[32], sn[32]; snprintf(fn, sizeof fn, "First%d", i); snprintf(sn, sizeof sn, "Last%d", i);
        player_block(o, (uint16_t)(60 + i % 40), (uint16_t)(80 + i % 60), (uint8_t)(5 + i % 15));
        person(pers, 1000 + i, fn, sn, i == 7 ? "Common Seven" : nullptr, eng,
               contract(t, 400 + i, 2029, 1, i == 3 ? 1 : 0), i >= 270);
        (i < 200 ? squad1 : squad18).push_back(i < 220 ? (void *)o : nullptr);
        if (i == 10) injure(o, 50, 14, 21);   // back 2028-03-11/12: still out on 2028-03-01
        if (i == 11) injure(o, 10, 5, 7);     // healed long ago
        if (i == 12) put<int16_t>(o, 0x254, 6400);
        keep.push_back(pl);
    }
    // A player-coach: person sub-object at 0x370.
    auto *pc = new db::ACTUAL_PLAYER_AND_NON_PLAYER();
    player_block((uint8_t *)pc, 77, 88, 12);
    person((uint8_t *)pc + 0x370, 5000, "Ashley", "Nadesan", nullptr, eng, contract(first, 700, 2030, 3, 0), false);
    squad1.push_back(pc);
    // 30 staff.
    for (int i = 0; i < 30; i++) {
        auto *st = new db::ACTUAL_NON_PLAYER();
        uint8_t *o = (uint8_t *)st;
        put<uint16_t>(o, 0xDA, 90); put<uint16_t>(o, 0xDC, 110); put<uint16_t>(o, 0xD6, 2500); put<uint16_t>(o, 0xD8, 900);
        for (int k = 0; k < 0x40; k++) put<uint8_t>(o, 0x10 + k, 12 * 5);
        put<uint8_t>(o, 0x10 + 0xC, 14);                     // WorkingWithYoungsters stored raw
        char fn[32]; snprintf(fn, sizeof fn, "Coach%d", i);
        person(o + 0xF8, 9000 + i, fn, "Staffer", nullptr, eng, contract(i < 5 ? first : other, 300, 2029, 2, 0), false);
    }
    // Match records: players 1000..1014 played 3 matches; one record exists twice (a copy).
    std::vector<GAME_MATCH_PLAYER_STATS *> stats;
    for (int i = 0; i < 25; i++) for (int k = 0; k < 3; k++) {
        auto *m = new GAME_MATCH_PLAYER_STATS(); uint8_t *o = (uint8_t *)m; const int sh = 8;
        put<uint32_t>(o, 0x18 + sh, 1000 + i + 50000);
        put<float>(o, 0x1C + sh, 0.25f); put<float>(o, 0x24 + sh, 0.1f); put<float>(o, 0x68 + sh, 10500.0f + k);
        put<int16_t>(o, 0x86 + sh, (int16_t)(650 + 10 * k)); put<uint8_t>(o, 0x8A + sh, (uint8_t)(i + 1));
        put<uint8_t>(o, 0x8F + sh, k == 0 ? 1 : 0); put<uint8_t>(o, 0xA3 + sh, k == 1 ? 1 : 0);
        put<uint8_t>(o, 0x94 + sh, 3); put<uint8_t>(o, 0x95 + sh, 1); put<uint8_t>(o, 0xBE + sh, 40); put<uint8_t>(o, 0xBF + sh, 32);
        stats.push_back(m);
        if (i == 0 && k == 0) { auto *c = new GAME_MATCH_PLAYER_STATS(*m); stats.push_back(c); }
    }
    // Squad lists: vector<person*> begin/end at team+0x38.
    auto list = [](db::TEAM *t, std::vector<void *> &v) {
        std::vector<void *> clean; for (auto *p : v) if (p) clean.push_back(p);
        void **arr = (void **)calloc(clean.size() + 1, 8);
        for (size_t i = 0; i < clean.size(); i++) arr[i] = clean[i];
        put(t, 0x38, (void *)arr); put(t, 0x40, (void *)(arr + clean.size()));
    };
    list(first, squad1); list(u18, squad18);

    printf("fake FM ready (pid %d)\n", getpid());
    fflush(stdout);
    for (;;) pause();
}
