#!/usr/bin/env python3
"""Service health for plugins/health.sh, from a Grafana health dashboard.

    health.py <dashboard-uid> <environment> <out-file>

The dashboard is the source of truth: this runs the queries of its
"Firing rules" panel (one series per service and rule, value 1 = WARN,
2 = DOWN, -1 = exchange closed, absent = OK) over the last hour, through
`gcx api` (gcx handles the login). As on the dashboard, a rule only counts
once it has held for two consecutive minutes.

Writes <out-file> (tab-separated), replacing it in one step:
    status   ok|error  <last ok, epoch>  <error message>
    firing   WARN|DOWN <service> <rule> <since, epoch>
    resolved WARN|DOWN <service> <rule> <from, epoch> <to, epoch>
"resolved" lists rules that fired and stopped within the last hour, with
the worst level they reached. The file is written on every run, failed or
not, so its age says when this last ran.
"""

import json
import os
import subprocess
import sys
import tempfile
import time

PANEL = "Firing rules"
STEP = 60  # seconds between samples
WINDOW = 3600  # how far back resolved alerts are kept
HOLD = 2  # samples a rule must hold before it counts
LEVELS = {1: "WARN", 2: "DOWN"}
DASHBOARD_TTL = 3600  # re-read the dashboard's queries this often


class Fail(Exception):
    pass


def gcx(path, body=None):
    # -o json: always inline (in agent mode gcx spills large answers to a file)
    cmd = ["gcx", "api", path, "-o", "json"]
    if body is not None:
        cmd += ["-d", json.dumps(body)]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    except FileNotFoundError:
        raise Fail("gcx not found")
    except subprocess.TimeoutExpired:
        raise Fail("Grafana timed out")
    if r.returncode != 0:
        # gcx also prints JSON usage hints on stderr; keep the real message.
        lines = [l for l in r.stderr.splitlines() if l.strip() and '"class":"hint"' not in l]
        raise Fail(lines[-1].strip() if lines else f"gcx exited {r.returncode}")
    try:
        return json.loads(r.stdout)
    except ValueError:
        raise Fail("unreadable answer from Grafana")


def dashboard(uid, cache_dir):
    """The dashboard JSON, re-read at most once an hour; a stale copy if Grafana fails."""
    path = os.path.join(cache_dir, f"health-dashboard-{uid}.json")
    try:
        fresh = time.time() - os.path.getmtime(path) < DASHBOARD_TTL
    except OSError:
        fresh = False
    if not fresh:
        try:
            dash = gcx(f"/api/dashboards/uid/{uid}")["dashboard"]
            write(path, json.dumps(dash))
            return dash
        except (Fail, KeyError):
            if not os.path.exists(path):
                raise
    with open(path) as f:
        return json.load(f)


def panels(ps):
    for p in ps:
        yield p
        yield from panels(p.get("panels", []))


def queries(dash, env):
    panel = next((p for p in panels(dash.get("panels", [])) if p.get("title") == PANEL), None)
    if panel is None:
        raise Fail(f'no "{PANEL}" panel on the dashboard')
    qs = []
    for t in panel.get("targets", []):
        if t.get("hide"):
            continue
        q = {k: v for k, v in t.items() if k not in ("format", "instant", "range", "queryType", "interval")}
        q["expr"] = t["expr"].replace("${environment}", env).replace("$environment", env)
        q["intervalMs"] = STEP * 1000
        q["maxDataPoints"] = (WINDOW + HOLD * STEP) // STEP + 1
        if (t.get("datasource") or {}).get("type") == "loki":
            q["queryType"] = "range"
            q["step"] = f"{STEP}s"
        else:
            q["range"] = True
            q["instant"] = False
        qs.append(q)
    return qs


def series(resp):
    """(labels, [(epoch, value)]) per series, firing samples only (value > 0)."""
    for ref, res in resp.get("results", {}).items():
        if res.get("error"):
            raise Fail(f"query {ref}: {res['error']}")
        for frame in res.get("frames", []):
            fields = frame["schema"]["fields"]
            values = frame["data"]["values"]
            ti = next((i for i, f in enumerate(fields) if f.get("type") == "time"), None)
            if ti is None:
                continue
            for i, f in enumerate(fields):
                if i == ti or f.get("type") != "number":
                    continue
                pts = [(t // 1000, v) for t, v in zip(values[ti], values[i]) if v is not None and v > 0]
                if pts:
                    yield f.get("labels") or {}, pts


def runs(pts):
    """Split samples into runs of consecutive steps."""
    run = [pts[0]]
    for p in pts[1:]:
        if p[0] - run[-1][0] > STEP * 1.5:
            yield run
            run = []
        run.append(p)
    yield run


def evaluate(resp, now):
    # Samples sit on multiples of STEP; the newest one says what fires now.
    newest = now // STEP * STEP
    firing, resolved = [], []
    for labels, pts in series(resp):
        service = labels.get("service", "?")
        rule = labels.get("rule", "?")
        for run in runs(pts):
            if len(run) < HOLD:
                continue
            level = LEVELS.get(int(max(v for _, v in run)), "DOWN")
            if run[-1][0] >= newest - STEP // 2:
                firing.append((LEVELS.get(int(run[-1][1]), "DOWN"), service, rule, run[0][0]))
            elif run[-1][0] + STEP >= now - WINDOW:
                resolved.append((level, service, rule, run[0][0], run[-1][0] + STEP))
    firing.sort(key=lambda r: (r[0] != "DOWN", r[1], r[2]))
    resolved.sort(key=lambda r: -r[4])
    return firing, resolved


def write(path, text):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.replace(tmp, path)


def last_ok(path):
    try:
        with open(path) as f:
            return f.readline().rstrip("\n").split("\t")[2]
    except (OSError, IndexError):
        return "0"


def main():
    uid, env, out = sys.argv[1:4]
    cache_dir = os.path.dirname(os.path.abspath(out))
    os.makedirs(cache_dir, exist_ok=True)
    now = int(time.time())
    try:
        qs = queries(dashboard(uid, cache_dir), env)
        body = {"from": str((now - WINDOW - HOLD * STEP) * 1000), "to": str(now * 1000), "queries": qs}
        firing, resolved = evaluate(gcx("/api/ds/query", body), now)
    except Fail as e:
        write(out, f"status\terror\t{last_ok(out)}\t{e}\n")
        return
    except Exception as e:  # never leave the bar on stale data silently
        write(out, f"status\terror\t{last_ok(out)}\t{type(e).__name__}: {e}\n")
        return
    lines = [f"status\tok\t{now}\t"]
    lines += ["firing\t" + "\t".join(map(str, r)) for r in firing]
    lines += ["resolved\t" + "\t".join(map(str, r)) for r in resolved]
    write(out, "\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
