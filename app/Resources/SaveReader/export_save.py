"""Pitchside save import: reads an FM26/27 save with fmsave (MIT, https://github.com/rhiever/fmsave)
and writes the season and match stats Pitchside shows as compact JSON.

    python export_save.py SAVE.fm OUT.json [--roster ROSTER.json]

With --roster it also writes every player and member of staff (attributes, contracts) so Pitchside can
work from the save alone.

Progress lines go to stderr as "progress <0..1> <message>". Read-only: the save is never written.
"""
import collections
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


def team_line(t):
    """One team's numbers in a match."""
    return [t.shots or 0, t.shots_on_target or 0, r2(t.expected_goals) or 0, t.possession_percent or 0,
            t.passes_attempted or 0, t.passes_completed or 0, t.clear_cut_chances or 0, t.corners or 0,
            t.fouls_made or 0, t.yellow_cards or 0, t.red_cards or 0, t.tackles_attempted or 0,
            t.tackles_completed or 0, t.crosses_attempted or 0, t.crosses_completed or 0, r2(t.distance_km) or 0,
            t.shots_outside_box or 0]


PLAYER_ATTRS = ["crossing", "dribbling", "finishing", "heading", "long_shots", "marking", "off_the_ball", "passing",
                "penalty_taking", "tackling", "vision", "handling", "aerial_reach", "command_of_area", "communication",
                "kicking", "throwing", "anticipation", "decisions", "one_on_ones", "positioning", "reflexes",
                "first_touch", "technique", "flair", "corners", "teamwork", "work_rate", "long_throws", "eccentricity",
                "rushing_out", "punching", "acceleration", "free_kick_taking", "strength", "stamina", "pace",
                "jumping_reach", "leadership", "dirtiness", "balance", "bravery", "consistency", "aggression", "agility",
                "important_matches", "injury_proneness", "versatility", "natural_fitness", "determination", "composure",
                "concentration"]
PERSONALITY = ["adaptability", "ambition", "loyalty", "pressure", "professionalism", "sportsmanship", "temperament",
               "controversy"]
POSITIONS = ["gk", "sw", "dl", "dc", "dr", "dm", "ml", "mc", "mr", "aml", "amc", "amr", "stc", "wbl", "wbr"]
STAFF_ATTRS = ["attacking", "defending", "fitness", "goalkeeping", "possession", "set_pieces", "tactical", "technical",
               "working_with_youngsters", "determination", "motivating", "people_management", "judging_player_ability",
               "judging_player_potential", "judging_staff_ability", "negotiating", "tactical_knowledge", "physiotherapy",
               "sports_science", "analysing_data", "authority", "adaptability"]


def iso(d):
    return d.isoformat() if d else None


def write_roster(s, players, path):
    """Every player and staff member in Pitchside's terms, with ids for nationality and league names."""
    out_players = []
    for p in players:
        if p.unique_id is None:
            continue
        a, per, pos, c = p.attributes, p.personality, p.positions, p.contract
        rep = p.reputation
        out_players.append([
            p.unique_id, p.name or "", p.last_name, iso(p.birth_date), p.nation_id, list(p.second_nation_ids or ()),
            p.club_uid, p.club_name, p.team_slot,
            p.ability.current if p.ability else 0, p.ability.potential if p.ability else 0,
            rep.current if rep else 0, rep.world if rep else 0,
            c.wage if c else None, iso(c.end) if c else None,
            [getattr(a, k) or 0 for k in PLAYER_ATTRS] if a else None,
            [getattr(per, k) or 0 for k in PERSONALITY] if per else None,
            [getattr(pos, k) or 0 for k in POSITIONS] if pos else None,
            p.height_cm, p.left_foot, p.right_foot, p.transfer_value, bool(p.on_loan), p.loan_parent_club_name,
            p.raw_condition,
        ])
    out_staff = []
    for t in s.staff():
        if t.unique_id is None or t.is_human_manager:
            continue
        a = t.attributes
        out_staff.append([
            t.unique_id, t.name or "", t.last_name, iso(t.birth_date), t.nation_id, t.club_uid, t.club_name,
            t.job.raw if t.job else 0, t.ability.current if t.ability else 0, t.ability.potential if t.ability else 0,
            t.wage, iso(t.contract_end), [getattr(a, k) or 0 for k in STAFF_ATTRS] if a else None,
        ])
    with open(path, "w", encoding="utf-8") as f:
        json.dump({"version": 1, "players": out_players, "staff": out_staff}, f, separators=(",", ":"), ensure_ascii=False)
    return len(out_players)


def main():
    warnings.simplefilter("ignore")
    path, out_path = sys.argv[1], sys.argv[2]
    roster_path = sys.argv[sys.argv.index("--roster") + 1] if "--roster" in sys.argv else None
    started = time.time()
    progress(0.02, "Opening save…")
    s = fmsave.open(path)
    info = s.info

    # Stats are keyed by fmsave's own player uid; Pitchside (and the game's memory) use the person's
    # unique id, which fmsave reads separately. Map one to the other.
    progress(0.05, "Reading players…")
    players = list(s.players())
    uid_map = {p.uid: p.unique_id for p in players if p.unique_id is not None}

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
    all_fixtures = list(s.fixtures())
    stage_names = {}
    for c in s.competitions():
        for sid in (c.stage_ids or []):
            if c.name:
                stage_names[sid] = c.name
    fixtures = []
    if club_uid is not None:
        for f in all_fixtures:
            home = f.home_club_uid == club_uid and f.home_team_slot == 0
            away = f.away_club_uid == club_uid and f.away_team_slot == 0
            if not (home or away) or f.date is None:
                continue
            gf, ga = (f.home_goals, f.away_goals) if home else (f.away_goals, f.home_goals)
            fixtures.append([f.date.isoformat(), f.kick_off_time.strftime("%H:%M") if f.kick_off_time else None,
                             "H" if home else "A", (f.away_club_name if home else f.home_club_name) or "",
                             f.competition_name or stage_names.get(f.stage_id) or "", gf, ga, bool(f.played)])
        fixtures.sort(key=lambda x: (x[0], x[1] or ""))

    # Clubs: name, country, first team's league (competition id) and reputation.
    progress(0.92, "Reading clubs and tables…")
    team_club = {}
    club_first_team = {}
    club_rows = {}
    for c in s.clubs():
        for t in (c.teams or []):
            team_club[t.team_id] = c.uid
            if t.slot == 0:
                club_first_team[c.uid] = t.team_id
        club_rows[c.uid] = [c.name or "", c.nation_id, None, c.reputation or 0]
    # Every club's first-team fixtures: their league (the competition they play most often in a season)
    # and recent results, for opponents' form.
    team_fixtures = {}
    for f in all_fixtures:
        for tid in (f.home_team_id, f.away_team_id):
            team_fixtures.setdefault(tid, []).append(f)
    for cu, tid in club_first_team.items():
        fx = team_fixtures.get(tid, [])
        seasons = [f.season_start_year for f in fx if f.season_start_year is not None]
        latest = max(seasons) if seasons else None
        comps = collections.Counter(f.competition_id for f in fx if f.season_start_year == latest)
        if comps:
            club_rows[cu][2] = comps.most_common(1)[0][0]
    opponents = {f[3] for f in fixtures if not f[7]}
    form = {}
    for cu, row in club_rows.items():
        if row[0] not in opponents and cu != club_uid:
            continue
        tid = club_first_team.get(cu)
        played = sorted((f for f in team_fixtures.get(tid, []) if f.played and f.home_goals is not None),
                        key=lambda f: f.date)[-5:]
        res = []
        for f in played:
            home = f.home_team_id == tid
            gf, ga = (f.home_goals, f.away_goals) if home else (f.away_goals, f.home_goals)
            opp = f.away_club_name if home else f.home_club_name
            res.append([f.date.isoformat(), "H" if home else "A", opp or "", gf, ga])
        form[row[0]] = res

    # People: nationality ids (first, then second nationalities) and club, for every player.
    people = {}
    clauses = {}
    for p in players:
        if p.unique_id is None:
            continue
        people[str(p.unique_id)] = [p.nation_id, list(p.second_nation_ids or ()), p.club_uid]
        c = p.contract
        rel = []
        for cl in (c.clauses if c else ()) or ():
            kind = getattr(cl.kind.label, "name", "")
            if kind.startswith("MINIMUM_FEE_RELEASE") and cl.value:
                rel.append([kind, cl.value])
        if rel:
            clauses[str(p.unique_id)] = rel

    # Match reports: both teams' numbers for your first team's matches.
    by_match_all = {}
    for t in s.team_match_stats():
        if t.date is not None:
            by_match_all.setdefault((t.date, t.home_team_id, t.away_team_id), []).append(t)
    reports = []
    my_team = club_first_team.get(club_uid)
    if my_team is not None:
        by_match = by_match_all
        for t in []:
            if t.date is None:
                continue
            by_match.setdefault((t.date, t.home_team_id, t.away_team_id), []).append(t)
        for (date, home, away), rows in by_match.items():
            if my_team not in (home, away):
                continue
            us = next((r for r in rows if r.team_id == my_team), None)
            them = next((r for r in rows if r.team_id != my_team), None)
            if us is None:
                continue
            opp_team = away if home == my_team else home
            opp = club_rows.get(team_club.get(opp_team), [""])[0]
            reports.append([date.isoformat(), home == my_team, opp, team_line(us), team_line(them) if them else None])
        reports.sort(key=lambda r: r[0])

    # Every club's matches with both teams' numbers and the score, for league tables on expected goals,
    # team profiles and style. Goals come from the fixtures (team stats don't carry them).
    progress(0.93, "Reading every club's matches…")
    score = {}
    for f in all_fixtures:
        if f.played and f.home_goals is not None and f.date is not None:
            score[(f.date, f.home_team_id, f.away_team_id)] = (f.home_goals, f.away_goals, f.competition_id)
    league_matches = []
    for (date, home, away), rows in by_match_all.items():
        sc = score.get((date, home, away))
        if sc is None:
            continue
        hg, ag, comp = sc
        for t in rows:
            is_home = t.team_id == home
            cu = team_club.get(t.team_id)
            ou = team_club.get(away if is_home else home)
            # first teams only: a club's reserve and youth teams share its uid
            if cu is None or ou is None or club_first_team.get(cu) != t.team_id:
                continue
            league_matches.append([date.isoformat(), comp, cu, ou, is_home, hg if is_home else ag, ag if is_home else hg,
                                   team_line(t)])
    league_matches.sort(key=lambda r: r[0])

    # Every first-team result (complete, unlike the team stats, which the save keeps for most matches only).
    first_teams = set(club_first_team.values())
    results = []
    for f in all_fixtures:
        if not (f.played and f.home_goals is not None and f.date is not None):
            continue
        if f.home_team_id not in first_teams or f.away_team_id not in first_teams:
            continue
        hc, ac = team_club.get(f.home_team_id), team_club.get(f.away_team_id)
        if hc is None or ac is None:
            continue
        results.append([f.date.isoformat(), f.competition_id, hc, ac, f.home_goals, f.away_goals])
    results.sort(key=lambda r: r[0])

    roster = None
    if roster_path:
        progress(0.94, "Reading every player and staff member…")
        roster = write_roster(s, players, roster_path)

    out = {
        "version": 5,
        "leagueMatches": league_matches,
        "results": results,
        "people": people,
        "clubs": {str(k): v for k, v in club_rows.items()},
        "form": form,
        "clauses": clauses,
        "reports": reports,
        "clubUid": club_uid,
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
