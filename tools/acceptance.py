#!/usr/bin/env python3
"""Run the released UDP entry point against bounded loopback test clients."""
import argparse
import hashlib
import heapq
import json
import math
from pathlib import Path
import random
import selectors
import shutil
import socket
import subprocess
import tempfile
import time

HZ = 30
COUNTERS = ("ticks", "cyan", "amber", "winner", "accepted", "malformed", "stale",
            "version", "expired", "joins", "spectators", "late_updates", "peak_update_us")


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def decode(message):
    fields = message.split("|")
    head = fields[0].split()
    if len(head) != 19 or head[:2] != ["S", "1"] or len(fields) != 6:
        raise ValueError("invalid snapshot")
    players = {}
    for row in fields[1].strip(";").split(";"):
        if row:
            record = row.split(",")
            ident = int(record[0])
            players[ident] = (int(record[2]), float(record[10]) / 100, float(record[12]) / 100)
    return head, players


class Client:
    def __init__(self, port, number, role="P"):
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.socket.connect(("127.0.0.1", port))
        self.socket.setblocking(False)
        self.number = number
        self.role = role
        self.identity = None
        self.latest = None
        self.sent = self.received = self.dropped = self.reordered = self.gaps = 0
        self.last_hello = 0.0
        self.last_ack = 0
        self.pending = []
        self.errors = set()

    def send(self, message):
        self.socket.send(message.encode("ascii"))

    def join_or_ping(self, now):
        if now - self.last_hello > 0.32:
            if self.identity is None:
                self.send(f"J 1 lab {self.role} 0 peer{self.number}")
            else:
                self.send("K")
            self.last_hello = now

    def update(self, now, elapsed, rng, plan, impairment=False):
        if self.latest is None or self.identity is None or self.identity < 0:
            return
        head, players = self.latest
        if self.identity not in players or int(head[5]) != 1:
            return
        hp, x, z = players[self.identity]
        goal_x, goal_z = plan(self, head, elapsed)
        dx, dz = goal_x - x, goal_z - z
        yaw = round(math.degrees(math.atan2(dx, -dz)) * 100)
        yaw = (yaw + 18000) % 36000 - 18000
        go = 100 if hp and math.hypot(dx, dz) > .62 else 0
        self.sent += 1
        message = f"I {self.sent + 10} {head[2]} {yaw} 0 0 {go} 0 -1"
        if impairment and rng.random() < .12:
            self.dropped += 1
            return
        if impairment:
            heapq.heappush(self.pending, (now + rng.uniform(.005, .147), self.sent, message))
        else:
            self.send(message)

    def flush(self, now):
        while self.pending and self.pending[0][0] <= now:
            _, _, message = heapq.heappop(self.pending)
            self.send(message)

    def drain(self):
        results = []
        for _ in range(64):
            try:
                raw = self.socket.recv(5000).decode("ascii")
            except BlockingIOError:
                break
            if raw.startswith("E "):
                self.errors.add(raw)
                continue
            head, players = decode(raw)
            self.received += 1
            self.identity = int(head[4])
            if self.latest is not None:
                last_tick = int(self.latest[0][2])
                if int(head[2]) <= last_tick:
                    self.reordered += 1
                    continue
                self.gaps += max(0, int(head[2]) - last_tick - 2)
            self.last_ack = max(int(head[3]), self.last_ack)
            self.latest = head, players
            results.append(head)
        return results


def toward_pad(client, head, elapsed):
    return 0, 0


def return_cell(client, head, elapsed):
    return ((-18, 0) if client.identity % 2 == 0 else (18, 0)) if int(head[15]) == client.identity else (0, 0)


def roam(client, head, elapsed):
    side = -1 if client.identity % 2 == 0 else 1
    return side * (9 if int(elapsed / 7) % 2 else 0), 0


def scenario(server, content, directory, name, mode, seconds, target, clients, bots,
             plan, impaired=False, options=(), map_id="switchyard", workload=None):
    seed = random.Random(20261218)
    record = directory / (name + ".rfr")
    flags = ["--record", str(record)] if workload is None else ["--rotate"]
    args = [
        str(server), "--content", str(content), "--map", map_id, "--port", "0",
        "--code", "lab", "--mode", mode, "--seconds", str(seconds), "--target", str(target),
        "--bots", str(bots), *flags, *options,
    ]
    with subprocess.Popen(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
        with selectors.DefaultSelector() as wait:
            wait.register(proc.stdout, selectors.EVENT_READ)
            if not wait.select(3):
                proc.terminate()
                raise RuntimeError("authority never announced its port")
        ready = proc.stdout.readline().split()
        if len(ready) != 4 or ready[0] != "READY":
            raise RuntimeError(f"authority failed to initialize: {proc.stderr.read()}")
        peers = [Client(int(ready[1]), i) for i in range(clients)]
        spectator = Client(int(ready[1]), clients, "O")
        mismatch = Client(int(ready[1]), clients + 1)
        mismatch.send("J 9 lab P 0 incompatible")
        mismatch.send("J 1 lab P 123 incompatible")
        tracked = [*peers, spectator]
        started = time.monotonic()
        next_input = started
        result = None
        results = set()
        contested = 0
        sent_fixture = False
        flags_checked = False
        rejoined = None
        live_players = 0
        last_result_tick = -1
        start_load = None
        try:
            while proc.poll() is None:
                now = time.monotonic()
                elapsed = now - started
                if workload is None and elapsed > seconds + 9:
                    break
                if workload is not None and elapsed > workload + 12:
                    break
                for client in tracked:
                    client.join_or_ping(now)
                    client.flush(now)
                    frames = client.drain()
                    if client is spectator:
                        for head in frames:
                            if int(head[11]) == 3:
                                contested += 1
                            if int(head[5]) == 2:
                                result = [int(head[8]), int(head[9]), int(head[12])]
                                if last_result_tick < 0:
                                    results.add(int(head[2]))
                                last_result_tick = int(head[2])
                            else:
                                last_result_tick = -1
                                if int(head[5]) == 1:
                                    live_players = max(live_players, len(spectator.latest[1]))
                    if now >= next_input:
                        client.update(now, elapsed, seed, plan, impaired)
                if now >= next_input:
                    next_input = now + (1 / HZ)
                if peers and peers[0].identity is not None and not sent_fixture:
                    anchor = peers[0]
                    anchor.send("I 8 0 0 0 101 0 0 -1")
                    anchor.send("I 8 0 0 0 0 0 0")
                    anchor.send("I " + "1" * 240)
                    anchor.send("I 9 0 0 0 0 0 0 -1")
                    anchor.send("I 8 0 0 0 0 0 0 -1")
                    sent_fixture = True
                mismatch.drain()
                flags_checked = flags_checked or "E version" in mismatch.errors
                if workload is None and result is not None:
                    if name == "contested" and rejoined is None:
                        spectator.send("B")
                        spectator.send(f"J 1 lab O 0 peer{clients}")
                        rejoined = now
                        continue
                    if rejoined is None or now - rejoined >= .32:
                        break
                if workload is not None and all(client.last_ack > 10 for client in peers):
                    if start_load is None:
                        start_load = now
                    if now - start_load >= workload:
                        break
                time.sleep(.003)
        finally:
            for client in [*tracked, mismatch]:
                client.socket.close()
            if proc.poll() is None:
                proc.terminate()
            stdout, stderr = proc.communicate(timeout=5)
        summary = next((row for row in stdout.splitlines() if row.startswith("SUMMARY ")), "")
        if proc.returncode != 0 or not summary:
            raise RuntimeError(f"authority exited {proc.returncode}: {stderr} {stdout}")
        report = dict(zip(COUNTERS, map(int, summary.split()[1:]), strict=True))
        clients_report = [
            {"id": peer.identity, "sent": peer.sent, "dropped": peer.dropped,
             "received": peer.received, "ack": peer.last_ack, "snapshot_gaps": peer.gaps}
            for peer in peers
        ]
        report.update(name=name, map=map_id, mode=mode, seconds=seconds, target=target, bots=bots,
                      contested_snapshots=contested, observed_result=result, version_feedback=flags_checked,
                      clients=clients_report, impairment=impaired, active_players=live_players,
                      completed_rounds=len(results), workload_seconds=round(time.monotonic() - started, 3))
        if workload is not None:
            report["continuous_input_seconds"] = round(time.monotonic() - start_load, 3) if start_load else 0
        if (result is None or spectator.identity != -1 or not flags_checked or report["version"] < 2 or
                any(peer.identity is None for peer in peers)):
            raise RuntimeError(f"incomplete socket scenario: {report}")
        if peers and (report["malformed"] < 3 or report["stale"] < 1):
            raise RuntimeError(f"defensive fixtures did not reach authority: {report}")
        if name == "contested" and (contested == 0 or result[2] != -1 or report["spectators"] < 2):
            raise RuntimeError(f"expected contested draw and spectator rejoin: {report}")
        if name == "solo" and result != [1, 0, 0]:
            raise RuntimeError(f"expected solo drill win: {report}")
        if name == "capture" and result[2] != 0:
            raise RuntimeError(f"expected successful cell return: {report}")
        if workload is None and not record.is_file():
            raise RuntimeError(f"recording did not finalize: {stderr}")
        if workload is not None and (live_players < 16 or report["continuous_input_seconds"] < workload):
            raise RuntimeError(f"workload missed connection or duration targets: {report}")
        print(f"{name}: {result}, {report['ticks']} ticks, {report['accepted']} accepted", flush=True)
        return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server", type=Path, required=True)
    parser.add_argument("--content", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--campaign", action="store_true")
    parser.add_argument("--soak-seconds", type=int, choices=range(60, 3601), metavar="60..3600")
    args = parser.parse_args()
    server, content, out = (p.resolve() for p in (args.server, args.content, args.out))
    if out.exists():
        parser.error(f"output already exists: {out}. Use a fresh directory.")
    out.parent.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().parents[1]
    inputs = sorted([*(source / "server").glob("*.*"), *(source / "client").glob("*.gd"),
                     *content.glob("*.arena"), content / "campaign.json", Path(__file__).resolve(),
                     source / "tools" / "verify.py"])
    source_hashes = {path.relative_to(source).as_posix(): digest(path) for path in inputs}
    with tempfile.TemporaryDirectory(prefix="relayfront-", dir=out.parent) as temporary:
        stage = Path(temporary) / "evidence"
        stage.mkdir()
        results = [
            scenario(server, content, stage, "contested", "control", 10, 24, 2, 0, toward_pad, True),
            scenario(server, content, stage, "solo", "drill", 16, 1, 1, 0, toward_pad),
            scenario(server, content, stage, "capture", "capture", 18, 1, 1, 0, return_cell),
            scenario(server, content, stage, "free", "free", 9, 3, 0, 6, roam),
        ]
        if args.campaign:
            for map_path in sorted(content.glob("*.arena")):
                if map_path.stem == "switchyard":
                    continue
                results.append(scenario(server, content, stage, "drill-" + map_path.stem,
                                        "drill", 18, 1, 1, 0, toward_pad, map_id=map_path.stem))
        if args.soak_seconds:
            results.append(scenario(server, content, stage, "soak", "control", 30, 35, 16, 0,
                                    roam, True, workload=args.soak_seconds))
        shutil.copytree(content, stage / "content")
        report = {"schema": 1, "server_sha256": digest(server), "inputs": source_hashes,
                  "scenarios": results}
        (stage / "metrics.json").write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
        files = {path.relative_to(stage).as_posix(): digest(path)
                 for path in sorted(stage.rglob("*")) if path.is_file()}
        (stage / "manifest.json").write_text(json.dumps(files, sort_keys=True, indent=2) + "\n")
        stage.rename(out)


if __name__ == "__main__":
    main()
