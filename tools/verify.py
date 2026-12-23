#!/usr/bin/env python3
"""Independently derive objective progress and results from recorded poses."""
import argparse
from dataclasses import dataclass
import hashlib
import json
import math
from pathlib import Path
import shutil
import tempfile

HZ = 30


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def sha(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def revision(path):
    value = 2166136261
    for byte in path.read_bytes():
        value = ((value ^ byte) * 16777619) & 0xffffffff
    return str(value)


@dataclass
class Actor:
    team: int
    hp: int
    kills: int
    x: float
    y: float
    z: float

    def near(self, point, radius, height):
        return abs(self.y - point[1]) <= height and math.hypot(self.x - point[0], self.z - point[2]) <= radius


def frame(line):
    sections = line.rstrip("\n").split("|")
    require(len(sections) == 6, "snapshot sections")
    fields = sections[0].split(" ")
    require(len(fields) == 19 and fields[:2] == ["S", "1"], "snapshot header")
    actors = {}
    for segment in sections[1].strip(";").split(";"):
        if not segment:
            continue
        parts = segment.split(",")
        require(len(parts) == 13, "player row")
        identity, team, hp, gear, owned, yaw, kills, deaths, bot, crouch = map(int, parts[:10])
        x, y, z = (float(value) / 100 for value in parts[10:])
        require(identity not in actors and 0 <= identity < 16 and team == identity % 2, "player identity")
        require(0 <= hp <= 100 and 0 <= gear < 6 and owned & (1 << gear)
                and -18000 <= yaw <= 17999 and min(kills, deaths) >= 0
                and bot in (0, 1) and crouch in (0, 1), "player profile")
        require(all(math.isfinite(n) for n in (x, y, z)), "nonfinite pose")
        actors[identity] = Actor(team, hp, kills, x, y, z)
    return fields, actors


def replay(path, map_path):
    placement = {}
    for line in map_path.read_text().splitlines():
        fields = line.split()
        if not fields or fields[0].startswith("#"):
            continue
        if fields[0] in ("bounds", "pad"):
            placement[fields[0]] = tuple(map(float, fields[1:]))
        elif fields[0] == "home":
            placement[fields[0] + fields[1]] = tuple(map(float, fields[2:]))
    pad = placement["pad"]
    width, depth = placement["bounds"]
    with path.open() as source:
        prelude = source.readline().split()
        require(len(prelude) == 7 and prelude[:2] == ["RFREPLAY", "1"], "replay header")
        _, _, map_id, version, mode, seconds, target = prelude
        require(map_id == map_path.stem and revision(map_path) == version, "map revision")
        require(mode in ("drill", "control", "capture", "free"), "replay mode")
        scores = [0, 0]
        objective_ticks = [0, 0]
        stayed = 0
        previous_owner = -1
        previous_carrier = -1
        finished = False
        live_frames = 0
        for tick, line in enumerate(source, 1):
            require(not finished and tick <= 21600, "unexpected frame after end or tick budget exceeded")
            header, actors = frame(line)
            require(int(header[2]) == tick and header[6] == mode and
                    header[13] == map_id and header[14] == version and header[16] == target,
                    "noncontiguous frame or metadata drift")
            for actor in actors.values():
                require(abs(actor.x) <= width and abs(actor.z) <= depth and 0 <= actor.y <= 40, "pose outside bounds")
            phase = int(header[5])
            if tick < HZ * 3:
                require(phase == 0 and list(map(int, header[8:12])) == [0, 0, -1, 0], "invalid warmup")
                continue
            live_frames += 1
            require(phase in (1, 2), "warmup did not resolve")
            presence = 0
            for actor in actors.values():
                if actor.hp > 0 and actor.near(pad, pad[3], 1.35):
                    presence |= 1 << actor.team
            # Decimal output preserves 0.1 mm authoritative pose quantization.
            require(int(header[11]) == presence, "pad presence disagrees with recorded poses")
            if mode in ("drill", "control"):
                owner = 0 if presence == 1 else (1 if presence == 2 else -1)
                stayed = stayed if owner == previous_owner else 0
                previous_owner = owner
                if owner >= 0:
                    objective_ticks[owner] += 1
                    stayed += 1
                    if stayed == HZ:
                        scores[owner] += 1
                        stayed = 0
                require(int(header[10]) == owner and int(header[17]) == stayed, "control progress or owner mismatch")
            elif mode == "capture":
                carrier = int(header[15])
                if carrier >= 0:
                    require(carrier in actors and actors[carrier].hp > 0, "invalid active carrier")
                    point = tuple(float(value) / 100 for value in header[18].split(","))
                    if carrier == previous_carrier:
                        actor = actors[carrier]
                        require(math.dist(point, (actor.x, actor.y, actor.z)) < .001, "carried cell drift")
                if previous_carrier >= 0 and carrier < 0 and previous_carrier in actors:
                    prior = actors[previous_carrier]
                    if prior.hp > 0 and prior.near(placement[f"home{prior.team}"], 1.5, 1.39995):
                        scores[prior.team] += 1
                previous_carrier = carrier
            require(list(map(int, header[8:10])) == scores, "score disagrees with independent objective tally")
            timeout = tick - HZ * 3 >= int(seconds) * HZ
            if mode == "free":
                best = max((actor.kills for actor in actors.values()), default=-1)
                leaders = [identity for identity, actor in actors.items() if actor.kills == best]
                winner = leaders[0] if len(leaders) == 1 else -1
                ended = timeout or best >= int(target)
            else:
                winner = 0 if scores[0] > scores[1] else (1 if scores[1] > scores[0] else -1)
                ended = timeout or max(scores) >= int(target)
            require((phase == 2) == ended and int(header[12]) == (winner if ended else -2),
                    "winner or terminal tick disagrees with rules")
            finished = ended
        require(finished, "missing completed round")
    return {"result": [*scores, winner], "live_ticks": live_frames, "controlled_ticks": objective_ticks}


def verify(directory, source=None, server=None):
    manifest = json.loads((directory / "manifest.json").read_text())
    discovered = {path.relative_to(directory).as_posix() for path in directory.rglob("*")
                  if path.is_file() and path != directory / "manifest.json"}
    require(set(manifest) == discovered, "manifest contents differ")
    for name, expected in manifest.items():
        require(sha(directory / name) == expected, f"digest mismatch: {name}")
    report = json.loads((directory / "metrics.json").read_text())
    require(report["schema"] == 1, "unsupported evidence schema")
    if source is not None:
        for name, digest in report["inputs"].items():
            path = (source / name).resolve()
            require(path.is_relative_to(source) and sha(path) == digest, f"source mismatch: {name}")
    if server is not None:
        require(sha(server) == report["server_sha256"], "server digest mismatch")
    results = {}
    for row in report["scenarios"]:
        name = row["name"]
        require(name not in results and all(c.isalnum() or c == "-" for c in name), "duplicate or invalid scenario")
        require(row["version"] >= 2 and row["version_feedback"] and row["spectators"] >= 1, "connection coverage")
        require(row["peak_update_us"] >= 0 and 0 <= row["late_updates"] <= row["ticks"], "tick metrics")
        for client in row["clients"]:
            require(0 <= client["dropped"] <= client["sent"] and client["received"] > 0, "client counter bounds")
        if name == "soak":
            require(row["active_players"] == 16 and row["continuous_input_seconds"] >= 60 and
                    row["completed_rounds"] > 0 and row["stale"] > 0, "soak workload")
            results[name] = {"continuous_input_seconds": row["continuous_input_seconds"]}
            continue
        filename = directory / "content" / (row["map"] + ".arena")
        require(filename.is_relative_to(directory) and filename.is_file(), "recording map is missing")
        item = replay(directory / (name + ".rfr"), filename)
        require(item["result"] == row["observed_result"] == [row["cyan"], row["amber"], row["winner"]],
                "client, server and replay differ")
        if name == "contested":
            require(row["contested_snapshots"] > 0 and item["result"][-1] == -1 and row["stale"] > 0,
                    "contested draw evidence")
        results[name] = item
    require({"solo", "capture", "free", "contested"} <= results.keys(), "mandatory baseline scenarios")
    return results


def negative_controls(directory):
    changes = [(8, "999"), (10, "1"), (17, "29"), (12, "1")]
    for field, value in changes:
        with tempfile.TemporaryDirectory() as temporary:
            control = Path(temporary) / "case"
            shutil.copytree(directory, control)
            path = control / "solo.rfr"
            lines = path.read_text().splitlines()
            index = len(lines) - (1 if field in (8, 12) else 3)
            parts = lines[index].split("|")
            fields = parts[0].split(" ")
            require(fields[field] != value, "negative control must change data")
            fields[field] = value
            parts[0] = " ".join(fields)
            lines[index] = "|".join(parts)
            path.write_text("\n".join(lines) + "\n")
            manifest_path = control / "manifest.json"
            manifest = json.loads(manifest_path.read_text())
            manifest["solo.rfr"] = sha(path)
            manifest_path.write_text(json.dumps(manifest))
            try:
                verify(control)
            except ValueError as error:
                require("digest" not in str(error), "negative control must reach semantic verifier")
                print(f"rejected semantic change {field}: {error}")
            else:
                raise ValueError(f"semantic change {field} was accepted")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--server", type=Path)
    parser.add_argument("--negative-controls", action="store_true")
    opts = parser.parse_args()
    directory = opts.evidence.resolve()
    print(json.dumps(verify(directory, opts.source.resolve() if opts.source else None, opts.server), indent=2))
    if opts.negative_controls:
        negative_controls(directory)


if __name__ == "__main__":
    main()
