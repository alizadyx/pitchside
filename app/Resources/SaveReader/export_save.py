"""Pitchside save import: reads an FM26/27 save with fmsave (MIT, https://github.com/rhiever/fmsave)
and writes the season and match stats Pitchside shows as compact JSON.

    python export_save.py SAVE.fm OUT.json [CLUB_UID]

Progress lines go to stderr as "progress <0..1> <message>". Read-only: the save is never written.
"""
import datetime as dt
import json
import sys
import time
import warnings

import fmsave

COMPETITIVE = {"league", "cup", "continental"}


def progress(p, msg):
    print(f"progress {p:.2f} {msg}", file=sys.stderr, flush=True)


def r2(v):
    return None if v is None else round(float(v), 2)


def line(h):
    """The numbers Pitchside keeps for one block of stats (season, club, competition kind)."""
    return [h.starts or 0, h.substitute_appearances or 0, h.minutes or 0, h.goals or 0, h.assists or 0,
            r2(h.expected_goals) or 0, r2(h.expected_assists) or 0, h.rated_appearances or 0,
            r2(h.average_rating) or 0, h.player_of_the_match or 0, h.shots or 0, h.shots_on_target or 0,
            h.passes_attempted or 0, h.passes_completed or 0, h.tackles_attempted or 0, h.tackles_completed or 0,
            h.interceptions or 0, r2(h.distance_km) or 0, h.yellow_cards or 0, h.red_cards or 0,
            h.clean_sheets or 0,
            # version 3
            h.key_passes or 0, h.clear_cut_chances_created or 0, h.crosses_attempted or 0, h.crosses_completed or 0,
            h.dribbles or 0, h.progressive_passes or 0, h.aerial_challenges_attempted or 0, h.headers_won or 0,
            h.clearances or 0, h.blocks or 0, h.possession_won or 0, h.possession_lost or 0, h.fouls_made or 0,
            h.mistakes_leading_to_goal or 0, h.goals_allowed or 0, h.saves_held or 0, h.saves_parried or 0,
            h.saves_tipped or 0, h.shots_on_target_faced or 0, r2(h.expected_goals_prevented) or 0,
            r2(h.non_penalty_expected_goals) or 0]


def merge(a, b):
    """Adds two stat lines; the average rating is weighted by rated appearances."""
    out = [round(x + y, 2) if isinstance(x, float) or isinstance(y, float) else x + y for x, y in zip(a, b)]
    rated = a[7] + b[7]
    out[8] = round((a[8] * a[7] + b[8] * b[7]) / rated, 2) if rated else 0
    return out


def main():
    warnings.simplefilter("ignore")
    path, out_path = sys.argv[1], sys.argv[2]
    started = time.time()
    progress(0.02, "Opening save…")
    s = fmsave.open(path)
    info = s.info

    # Stats are keyed by fmsave's own player uid; Pitchside (and the game's memory) use the person's
    # unique id, which fmsave reads separately. Map one to the other.
    progress(0.05, "Reading players…")
    uid_map = {p.uid: p.unique_id for p in s.players() if p.unique_id is not None}

    def pid_of(uid):
        return uid_map.get(uid)

    # Career: one line per player, season and club for competitive club football, plus friendlies
    # and internationals kept apart.
    progress(0.1, "Reading career history…")
    career = {}
    for h in s.player_season_history():
        kind = h.kind.value
        if kind not in COMPETITIVE and kind not in ("international", "non_competitive"):
            continue
        if not (h.starts or h.substitute_appearances):
            continue
        group = "club" if kind in COMPETITIVE else ("intl" if kind == "international" else "friendly")
        key = (h.season_year, h.club_name or "", group)
        pid = pid_of(h.player_uid)
        if pid is None:
            continue
        rows = career.setdefault(pid, {})
        rows[key] = merge(rows[key], line(h)) if key in rows else line(h)

    progress(0.7, "Reading this season…")
    current = {}
    for h in s.player_season_stats():
        if h.kind.value != "overall" or not (h.starts or h.substitute_appearances):
            continue
        pid = pid_of(h.player_uid)
        if pid is not None:
            current[pid] = [h.club_name or ""] + line(h)

    progress(0.85, "Reading recent matches…")
    matches = {}
    for m in s.player_match_stats():
        if not m.has_stats or m.minutes is None:
            continue
        pid = pid_of(m.player_uid)
        if pid is None:
            continue
        matches.setdefault(pid, []).append(
            [m.date.isoformat() if m.date else None, m.opponent_club_name or "", m.minutes or 0, m.goals or 0,
             m.assists or 0, r2(m.rating) or 0, m.passes_attempted or 0, m.passes_completed or 0])

    # Your club's first-team fixtures, with results where played.
    progress(0.9, "Reading fixtures…")
    managed = list(s.managed_clubs())
    club_uid = managed[0].club_uid if managed else None
    stage_names = {}
    for c in s.competitions():
        for sid in (c.stage_ids or []):
            if c.name:
                stage_names[sid] = c.name
    fixtures = []
    if club_uid is not None:
        for f in s.fixtures():
            home = f.home_club_uid == club_uid and f.home_team_slot == 0
            away = f.away_club_uid == club_uid and f.away_team_slot == 0
            if not (home or away) or f.date is None:
                continue
            gf, ga = (f.home_goals, f.away_goals) if home else (f.away_goals, f.home_goals)
            fixtures.append([f.date.isoformat(), f.kick_off_time.strftime("%H:%M") if f.kick_off_time else None,
                             "H" if home else "A", (f.away_club_name if home else f.home_club_name) or "",
                             f.competition_name or stage_names.get(f.stage_id) or "", gf, ga, bool(f.played)])
        fixtures.sort(key=lambda x: (x[0], x[1] or ""))

    out = {
        "version": 3,
        "club": managed[0].club_name if managed else None,
        "fixtures": fixtures,
        "idKind": "unique_id",
        "file": info.file_name,
        "build": info.build,
        "gameDate": info.game_date.isoformat() if info.game_date else None,
        "exportedAt": dt.datetime.now().isoformat(timespec="seconds"),
        "fmsave": getattr(fmsave, "__version__", ""),
        "fields": ["starts", "subs", "minutes", "goals", "assists", "xg", "xa", "rated", "rating", "pom", "shots",
                   "onTarget", "passes", "passesCompleted", "tackles", "tacklesWon", "interceptions", "km",
                   "yellow", "red", "cleanSheets", "keyPasses", "cccCreated", "crosses", "crossesCompleted",
                   "dribbles", "progressivePasses", "aerials", "headersWon", "clearances", "blocks", "possessionWon",
                   "possessionLost", "fouls", "mistakes", "goalsAllowed", "savesHeld", "savesParried", "savesTipped",
                   "shotsOnTargetFaced", "xgPrevented", "npxg"],
        "career": {str(uid): [[y, club, g] + v for (y, club, g), v in sorted(rows.items())]
                   for uid, rows in career.items()},
        "current": {str(uid): v for uid, v in current.items()},
        "matches": {str(uid): v for uid, v in matches.items()},
    }
    progress(0.95, "Writing…")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(out, f, separators=(",", ":"), ensure_ascii=False)
    progress(1, f"Done in {time.time() - started:.0f} s")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # reported to the app as one line
        print(f"error {type(e).__name__}: {e}", file=sys.stderr, flush=True)
        sys.exit(1)
