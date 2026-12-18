#!/usr/bin/env python3
"""Exercise two actual Godot clients through a loopback latency proxy."""
import argparse
from contextlib import ExitStack
import heapq
import json
import math
from pathlib import Path
import random
import re
import selectors
import socket
import subprocess
import tempfile
import threading
import time

from verify import replay, sha


class Channel:
    def __init__(self, selector, authority, seed, profile):
        self.down = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.up = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.down.bind(("127.0.0.1", 0))
        self.up.connect(authority)
        self.peer = None
        self.queue = []
        self.random = random.Random(seed)
        self.profile = profile
        self.observed = self.dropped = self.serial = 0
        selector.register(self.down, selectors.EVENT_READ, (self, False))
        selector.register(self.up, selectors.EVENT_READ, (self, True))
        self.port = self.down.getsockname()[1]

    def read(self, from_server, now):
        if from_server:
            message = self.up.recv(4096)
            if self.peer is None:
                return
        else:
            message, self.peer = self.down.recvfrom(4096)
        self.observed += 1
        if self.profile == "jitter" and self.random.random() < .035:
            self.dropped += 1
            return
        self.serial += 1
        delay = self.random.uniform(.006, .058) if self.profile == "jitter" else 0
        heapq.heappush(self.queue, (now + delay, self.serial, message, from_server))

    def flush(self, now):
        while self.queue and self.queue[0][0] <= now:
            _, _, message, from_server = heapq.heappop(self.queue)
            if from_server:
                self.down.sendto(message, self.peer)
            else:
                self.up.send(message)

    def close(self):
        self.down.close()
        self.up.close()


def relay(selector, channels, stop):
    while not stop.is_set():
        for key, _ in selector.select(.004):
            channel, direction = key.data
            channel.read(direction, time.monotonic())
        now = time.monotonic()
        for channel in channels:
            channel.flush(now)


def stop_process(process):
    if process.poll() is None:
        process.terminate()
        process.wait(timeout=4)


def distribution(values):
    ordered = sorted(values)
    if not ordered:
        raise RuntimeError("no frame or correction samples")
    return {"samples": len(ordered), **{
        f"p{percentile}": round(ordered[math.ceil(len(ordered) * percentile / 100) - 1], 4)
        for percentile in (50, 95, 99)
    }, "max": round(ordered[-1], 4)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--server", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--profile", choices=["direct", "jitter"], default="jitter")
    parser.add_argument("--seconds", type=int, choices=range(5, 21), default=12, metavar="5..20")
    parser.add_argument("--render-first", action="store_true", help="Open one real graphics window")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    content = root / "client/content"
    output = args.out.resolve()
    if output.exists():
        parser.error("use a fresh output directory")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="paired-", dir=output.parent) as working:
        evidence = Path(working) / "paired"
        evidence.mkdir()
        recording = evidence / "round.rfr"
        with ExitStack() as cleanup:
            process = subprocess.Popen([
                str(args.server.resolve()), "--content", str(content), "--port", "0", "--code", "lab",
                "--bots", "2", "--seconds", str(args.seconds), "--target", "30", "--record", str(recording),
                "--exit-ticks", str((args.seconds + 6) * 30),
            ], stdout=subprocess.PIPE, text=True)
            cleanup.callback(stop_process, process)
            with selectors.DefaultSelector() as readiness:
                readiness.register(process.stdout, selectors.EVENT_READ)
                if not readiness.select(4):
                    raise RuntimeError("authority did not announce its bound port")
            ready = process.stdout.readline().strip()
            if not ready.startswith("READY "):
                raise RuntimeError("authority failed to start")
            address = ("127.0.0.1", int(ready.split()[1]))
            selector = cleanup.enter_context(selectors.DefaultSelector())
            channels = [Channel(selector, address, seed, args.profile) for seed in [501, 502]]
            for channel in channels:
                cleanup.callback(channel.close)
            stop = threading.Event()
            worker = threading.Thread(target=relay, args=(selector, channels, stop), daemon=True)
            worker.start()
            cleanup.callback(lambda: (stop.set(), worker.join(timeout=2)))
            players = []
            for index, channel in enumerate(channels, 1):
                log = cleanup.enter_context((evidence / f"client-{index}.log").open("w"))
                display = [] if args.render_first and index == 1 else ["--headless"]
                client = subprocess.Popen([
                    str(args.godot.resolve()), *display, "--max-fps", "120", "--path", str(root / "client"),
                    "--script", str(root / "tools/desktop_probe.gd"), "--", "--probe=net",
                    f"--endpoint=127.0.0.1:{channel.port}", f"--receipt={evidence / f'receipt-{index}.json'}",
                ], stdout=log, stderr=subprocess.STDOUT)
                cleanup.callback(stop_process, client)
                players.append(client)
            for player in players:
                if player.wait(timeout=35):
                    raise RuntimeError("desktop peer failed")
            summary, _ = process.communicate(timeout=8)
            if process.returncode or not recording.is_file():
                raise RuntimeError("authority did not complete the recording")
        outcome = replay(recording, content / "switchyard.arena")
        receipts = [json.loads((evidence / f"receipt-{i}.json").read_text()) for i in [1, 2]]
        scores = [tuple(map(int, re.search(r"(\d+)\s+:\s+(\d+)$", item["receipt"]).groups())) for item in receipts]
        if any(list(score) != outcome["result"][:2] for score in scores):
            raise RuntimeError("desktop receipts differ from replay")
        expected_winner = {-1: "DRAW", 0: "CYAN WINS", 1: "AMBER WINS"}[outcome["result"][2]]
        if any(item["receipt"].splitlines()[0] != expected_winner for item in receipts):
            raise RuntimeError("desktop winners differ from replay")
        server_score = next(line.split()[2:5] for line in summary.splitlines() if line.startswith("SUMMARY "))
        if list(map(int, server_score)) != outcome["result"]:
            raise RuntimeError("authority differs from replay")
        if len({item["slot"] for item in receipts}) != 2 or not all(
                item["visible"] and item["contested_frames"] > 0 for item in receipts):
            raise RuntimeError("paired clients did not observe a contested receipt")
        report = {"profile": args.profile, "seconds": args.seconds, "host_count": 1, "bot_fill": 2, "transport": [
            {"datagrams": channel.observed, "dropped": channel.dropped} for channel in channels],
            "server_sha256": sha(args.server), "recording_sha256": sha(recording), "independent": outcome}
        report["desktop_samples"] = [{
            "display": receipt["display"], "rendering_method": receipt["rendering_method"],
            "window": receipt["window"], "processor": receipt["processor"],
            "frame_ms": distribution(receipt["frame_ms"]),
            "correction_m": distribution(receipt["correction_m"]),
            "hard_corrections": receipt["hard_corrections"],
        } for receipt in receipts]
        (evidence / "authority.log").write_text(ready + "\n" + summary)
        (evidence / "metrics.json").write_text(json.dumps(report, indent=2) + "\n")
        print(json.dumps(report, indent=2))
        evidence.rename(output)


if __name__ == "__main__":
    main()
