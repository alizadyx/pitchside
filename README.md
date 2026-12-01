# Pitchside

<img src="docs/icon.png" width="96" align="right" alt="Pitchside icon">

**A free, open-source scouting tool for Football Manager on Apple Silicon Macs.** It's in the spirit of
Genie Scout on Windows. Search every player and staff member in your save, see their real attributes,
hidden attributes and potential, and plan your squad.

![Players screen](docs/screenshots/players.png)

> Pitchside is a fan project. It isn't affiliated with or endorsed by Sports Interactive or SEGA.
> Football Manager is their trademark. Use it in single-player saves only, at your own risk.

## What it does

- **Player search:** filter by name, club, nationality, division, age, current and potential ability,
  positions (picked on a pitch), value, wage, contract expiry and transfer status. You can also set any
  attribute minimum, including hidden and personality ones ("Pace ≥ 15", "Consistency ≥ 14").
- **FM27 role ratings:** every In Possession and Out of Possession role in FM27 (79 in all), using the
  key and preferable attributes the game itself highlights on the player screen. The scores rank roles
  in the same order as FM's role stars (70 of 73 test comparisons, the rest near-ties). There is also a
  **meta score** weighted towards the attributes that matter most in FM's match engine (pace and
  acceleration first, after the FM-Arena community testing), with keepers calibrated onto the same scale,
  and **Meta %**: where a player would rank among the first-team players of your division, so you can
  see at a glance whether a signing would be one of the best in your league.
- **Tactics & squad:** build your own tactic (25 shapes or a blank pitch, any position, any IP and OOP
  role, your mentality, style and team instructions), saved under a name. See your best XI in it,
  everyone at the club who could play each position, when a player would suit another role better,
  and the signings that would improve each position, or the biggest upgrades across the whole team.
  **Suggested** ranks every shape for your squad with the best roles; **FM presets** ranks all 90 tactic
  presets the game offers (10 styles, each with its In and Out of Possession shapes) for your squad: the
  best XI in each preset's own roles, where players move without the ball, and a separate **style fit**
  showing whether your players' strengths suit the style's team instructions. One click copies a preset,
  with its mentality and instructions, into your tactic; **Set pieces** picks corner,
  free-kick and penalty takers, aerial targets, who stays back and captains; **Instructions** suggests a
  mentality, style and team instructions with the attributes behind each, against your squad and your
  league. **My squad** and **Timeline** split by first team, U21 and U18 (with players on loan in and out), and show what the whole club's
  best XI would be, naming youngsters who'd start. **Depth** lays your formation out as a depth chart:
  every position lists the players in your squad who can play there, best first.
- **Compare teams:** pick a country, then a league, and see it as a sortable table (XI level, depth, CA/PA, each line, technique,
  pace, work rate, aerial threat, set pieces, age, wages) with a radar against the league average and
  the top club; any two clubs head to head; or one club against the average of up to five. Judge clubs
  on their first-team XI, the best XI at the whole club, or their top 18. Cells are coloured by rank in
  the league, can show the difference from the league average, and explain themselves on hover.
  XI level also comes as a 0–100 Rating ((level − 6) × 10) so gaps between clubs are easier to read.
- **Your own columns:** add any stat, attribute, hidden attribute or personality trait as a column to the
  player, squad, signings and growth tables, sort by it, and drag column headers to reorder them.
- **Right-click to copy** a player's name, ready to paste into FM's search.
- **Search suggestions** for clubs, nationalities and divisions as you type.
- **Red and green flags** on every profile ("Injury prone", "Model professional", "Big-match player"),
  and a **development outlook** for young players: the ability they're likely to reach, not just their potential.
- **Player profiles:** all attributes with FM-style colours, hidden attributes, personality, positions
  on a pitch, best roles and star ratings.
- **Squad planning:** where your squad is thin, old or out of contract, signings within your budget, and
  the XI over the next three seasons as contracts end and players age.
- **Staff recommendations:** every FM27 backroom role (assistant manager, director of football, technical director, loan manager, head of youth development, coaches, scouts, data analysts, physios, sports scientists), each scored on the attributes FM27 marks as key for it. "Yours" is whoever holds that job at your club; suggestions are affordable upgrades
  from people in that role who'd plausibly join (board members and unpaid roles left out).
- **Player interest estimate:** how keen each player is likely to be to join your club, graded
  Interested, Persuadable, Doubtful or Unlikely. An **FM interest** filter (Transfer only / Transfer or loan)
  mimics FM's own Player's interest filter instead, using rules learned from it: ability next to your starters
  and where the player plays decide it, and young players at bigger clubs come on loan. Signings can also be limited to leagues weaker than yours,
  worldwide or in your own country, with or without free agents. Your own players show Meta and Meta % on
  the pitch, to compare with the signings.
- **Growth & regens:** compare scans over time to find the biggest risers and newly generated players.
- **Compare:** up to three players on a radar chart, attribute by attribute.
- **Staff search, shortlist** (with CSV copy), **saved searches**, and a **men's/women's/both** switch.

## Requirements

- A Mac with **Apple Silicon** (M1 or newer), **macOS 14.4 Sonoma** or later
- **Football Manager 27** on **Steam**. FM26 works too, but FM27 is what's tested.
- Apple's free **Command Line Tools**, to build the reader and the app. If you don't have them, run `xcode-select --install` once.

## Is it safe? What does it change?

- **The game's own files are never changed.** Pitchside builds a small reader library on your Mac, puts it
  next to the game, and Steam starts FM through a short launcher script that loads it. Clearing one Steam
  setting turns it all off.
- **It only reads.** The reader answers the Pitchside app over a private socket that only your user can
  open. It never writes anything to the game or your save, and all the logic lives in the app.
- **The older BepInEx route is still installed as a fallback** (skip it with `bash install.sh --no-bepinex`).
  That route runs a re-signed copy of the game binary in `~/pitchside_bep/` and downloads Microsoft's
  official .NET 6 runtime for arm64. The native reader needs neither. Nothing is sent anywhere.
- **Everything is open source.** The scripts are plain shell, so please read them before you run them.

## Install

1. **Download** this repository (green **Code** button → **Download ZIP**) and unzip it, for example into Downloads.
2. **Quit Football Manager**, then open Terminal and run:
   ```bash
   cd ~/Downloads/pitchside-main
   bash install.sh
   ```
   If your game isn't in the default Steam folder, give its folder at the end:
   `bash install.sh "/path/to/Football Manager 27"`. To find it, right-click the game in Steam →
   **Manage → Browse local files**.
3. **Set the Steam launch option.** At the end, the installer prints a line like the one below and copies
   it to your clipboard. In Steam, right-click the game → **Properties → General → Launch Options** and
   paste it:
   ```
   "/Users/YOUR-NAME/Library/Application Support/Steam/steamapps/common/Football Manager 27/pitchside_launch.sh" %command%
   ```
   Use the line the installer printed. It already has your real username in it. Typing `/Users/you/…`
   by hand gives Steam's *OS Error 260*.
4. **Build the app:**
   ```bash
   cd app && bash make-app.sh && open Pitchside.app
   ```
   Drag `Pitchside.app` into Applications if you like.

**Check it worked:** start FM from Steam as usual and open Pitchside. The status bar shows a green
**FM connected** dot once the game is running with the reader. An amber *FM running (plugin mode)* means
the game was started without the new launch option; scans then go through the BepInEx plugin if you use
its launch option (`run_bepinex_arm64.sh`, which loads the native reader too).

## Use

Load your save → open Pitchside → press **Scan** (⌘R). A scan takes a few seconds. Scan again whenever
you want fresh data, for example after a transfer window or youth intake. Each scan is kept, which is
what powers the Growth & regens screen.

To plan your squad and tactics, open **Tactics & squad** and type your club's name. The interest estimate in the
player profile and the Players list also uses this club.

## Updating

Download the new version, run `bash install.sh` again (with the game closed), and rebuild the app with
`cd app && bash make-app.sh`. Your shortlist, saved searches, tactics and scan history are kept.

## After a Football Manager patch

Patches can move data around in memory. If a scan finds very few players, or values look wrong:

1. Check for a newer Pitchside release first, since it may already include the fix.
2. Otherwise use **Calibration** in the app. Enter two outfield players and one staff member from your
   own club (where you can see exact attributes), press **Run calibration**, and if the report says
   *player attributes found*, press **Apply suggested offsets** and scan again.
3. If it still doesn't work, open an issue and attach the calibration report and `diagnostics.txt`.
   **Open data folder** in the app shows you where they are.

## Uninstall

1. In Steam, clear the game's **Launch Options**. FM is back to normal from this point on.
2. To remove everything, delete these from the game folder: `pitchside_launch.sh`, `pitchside_agent.dylib`,
   `BepInEx/`, `dotnet_arm64`, `libdoorstop.dylib`, `run_bepinex_arm64.sh`. Then delete `~/pitchside_bep/`,
   `~/Library/Application Support/Pitchside/` and `Pitchside.app`.

## Troubleshooting

| Problem | What to do |
|---|---|
| Steam says *OS Error 260* | The launch option path is wrong. Re-run `install.sh` and paste the exact line it prints. |
| Status bar never shows *FM connected* | FM wasn't started through `pitchside_launch.sh`. Check the launch option, then `~/Library/Application Support/Pitchside/launch.log`. |
| App says the plugin hasn't picked up the request | You're on the BepInEx fallback and it didn't load. Check `BepInEx/LogOutput.log` in the game folder and `/tmp/pitchside_launch.log`. |
| Game quits before the main menu | Normal once on the very first start. If it keeps happening, clear the launch option to play normally and open an issue with the two logs above. |
| Scan finds very few players, or values are wrong | See *After a Football Manager patch*. |
| Ages are a year off | Check the in-game date in the status bar; if it's wrong, set the season in Settings (⌘,). |
| *"Pitchside.app can't be opened"* | Right-click it → **Open** → **Open**. Apps you build yourself aren't notarised by Apple. |
| Something feels slow | `~/Library/Application Support/Pitchside/perf.log` times every scan, save import, table rebuild and league build (last 400 lines). Attach it to an issue. |
| Save import didn't run | An unchanged save is skipped. Use **Import ▾ → Re-import anyway…** to force it. |

## Known limitations

- **Player interest is an estimate.** FM works out a player's interest when you search and doesn't store
  it, so Pitchside approximates it from club and league size, the player's reputation, ambition, loyalty,
  age, contract and transfer status. Treat it as a guide.
- The in-game date is worked out from the most recent contract signing in the database, so it can be
  a day or two behind. It's shown in the status bar; the season can be set by hand in Settings.
- Players are placed by the squad lists FM keeps on each team (plugin 0.7.0 or newer): first team,
  U21, U18, and loanees at the club they're playing for, marked "on loan from". Players missing from
  every list keep the team their contract names; with scans older than 0.4.1 the first team is
  estimated as the best 30 and youth teams go by age.
- A club's league is the league of its highest-reputation team.
- **Condition, sharpness and injuries** come from the native reader only (not the BepInEx fallback), and are
  as of the last scan. Morale isn't read yet.
- **Season and career stats** come from importing your save (Performance → Import save…), read with
  [fmsave](https://github.com/rhiever/fmsave). It needs Python 3.12 or newer (`brew install python`); the
  first import installs fmsave into a private environment. Save in FM first so the file is current.
- **Live match stats** (Performance → Recent) cover only matches played since the save was loaded. Native reader only.
- **League comparisons** (player profile, Performance → vs League, Last season stats filters and columns) rank
  players among those now in the same division and position group with 900+ minutes (fewer early in a season).
  Leagues are compared only with themselves; a similar profile in a weaker league is not the same level.
- **Next match** suggests an XI and bench from ability in your formation × condition × sharpness × recent form,
  and shows the opponent's last results. **Matches** has a report for each played match (team numbers, xG verdict,
  your players' ratings); the save keeps each player's last ~20 matches.
- **Bid signals** (column, filter, profile card) flag free agents, contracts ending, transfer listings, asking prices,
  release clauses and players who barely played. At a British club, foreign under-18s are blocked and a British or
  Irish second nationality (from the save) counts as no work permit needed.
- **Load everything from a save** (Import save menu) replaces the scan with the save's players and staff when the
  game isn't running. Nationality and league names are learned from a normal scan, so scan once first.
- **League analysis** (from the save): the league table on expected points (who's lucky), your team's per-match
  numbers against the league, rolling xG form, home/away, a style map, how your chances come, position-by-position
  gaps, reliance on one player, age and ability of each club's regulars, fixture difficulty with a rotation tip,
  an upgrade finder for your weakest position and a breakout watch. Results are complete; xG uses the matches
  the save kept team stats for.
- **Preset effectiveness** (Tactics & squad → Presets): a 0–100 rating per FM27 preset from role fit (45%), style
  fit (20%), depth (15%) and, with an imported save, whether your matches show the style's traits (20%); what holds
  each preset back, the signing that would lift it most (with a jump to the Upgrade finder) and your top three side
  by side. The existing Roles / Style / Both rankings are unchanged; Effective is an extra sort.
- **Home** shows your next match and recent results (from the imported save), squad fitness (from the last scan),
  standouts and shortlist alerts. Fixtures are as fresh as your last import.
- **Tactics advice comes from attributes only.** It doesn't know your opponents, your players' morale or
  how they've been playing, so treat it as a starting point and adjust in-game.
- Out of Possession roles are scored on their key attributes only (FM's role cards list up to eight and
  don't show preferable ones).
- Only the Steam version on Apple Silicon is supported. Intel Macs, Game Pass and Epic aren't.

## How it works

FM's database lives in its native C++ engine. Each player and staff member is a C++ object whose class
can be recognised from its run-time type information. A tiny C library loaded into the game
(`agent/pitchside_agent.c`, a few hundred lines) offers four primitives over a Unix socket: list the loaded
images, count C++ classes on the heap, find objects of given classes, and read batches of bytes. Every read
uses `mach_vm_read_overwrite`, which can't crash the game on freed memory. The app does the rest: it picks out
players, staff and teams, reads each field at the positions listed in `offsets.json`, and writes
`export.json`. The older BepInEx plugin does the same from C# and is kept as a fallback. Calibration finds the field positions again after a
patch, using values you can see in the game.

| Folder | What's in it |
|---|---|
| `app/` | The Mac app (SwiftUI). `PitchsideCore` holds the logic, the native scanner and their tests. |
| `agent/` | The native reader (C) and a fake FM heap used to test it on Linux. |
| `plugin/` | The BepInEx plugin (C#) and the FM27 memory map. `dist/Pitchside.dll` is prebuilt. |
| `macos-compat/` | The Apple Silicon BepInEx setup: launcher, injector and core files. |
| `licenses/` | Licence texts for the third-party parts. |

To build the plugin yourself: `dotnet build plugin/Pitchside.csproj -c Release` (.NET 6 SDK or newer).

## Credits

- **Apple Silicon BepInEx layer:** [DadMych / TFP FM contributors](https://github.com/DadMych/fm26-player-export-macos)
  (MIT). Without their work none of this would run on Apple Silicon.
- **BepInEx**, **Il2CppInterop**, **UnityDoorstop**, **Dobby** and the other libraries listed in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- The FM26 Windows field map published by [FMSuperScout](https://github.com/mavarobli/FMSuperScout)
  (and the Cheat Engine tables it credits) was the starting point for the memory layout. No code was copied.
- The design of the native reader (a small library loaded with `DYLD_INSERT_LIBRARIES`, logic in the app)
  follows the FM27 Editor for macOS. FM27 Analyst's published field map (GPL-3.0) was used as a reference
  for upcoming fields; no code was copied from either.
- Built with a lot of help from Claude (Anthropic's AI assistant).

## Licence

Pitchside's own code is under the [MIT licence](LICENSE). Bundled third-party components keep their own
licences. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
