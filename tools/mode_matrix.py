import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import math
from pathlib import Path
import selectors
import socket
import subprocess
import time

from verify import replay


def peer(port):
    wire = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    wire.connect(("127.0.0.1", port))
    wire.settimeout(.3)
    return wire


def send(wire, message):
    wire.send(message.encode("ascii"))


def packet(wire, check, limit=2, keepalive=()):
    deadline = time.monotonic() + limit
    next_ping = 0.0
    while time.monotonic() < deadline:
        if time.monotonic() >= next_ping:
            for member in keepalive:
                send(member, "K")
            next_ping = time.monotonic() + .25
        try:
            text = wire.recv(4096).decode("ascii")
        except TimeoutError:
            continue
        if check(text):
            return text
    raise RuntimeError("no expected response")


def header(response):
    return response.split("|", 1)[0].split()


def presence(response):
    return {int(row.split(",", 1)[0]) for row in response.split("|")[1].strip(";").split(";") if row}


def player(response, slot):
    return next(row.split(",") for row in response.split("|")[1].strip(";").split(";")
                if row and int(row.split(",", 1)[0]) == slot)


def feet(response, slot):
    return tuple(float(value) / 100 for value in player(response, slot)[10:13])


def snapshot_at(wire, tick, keepalive):
    return packet(wire, lambda value: value.startswith("S ") and int(header(value)[2]) >= tick,
                  limit=5, keepalive=keepalive)


def join(wire, role, nonce):
    send(wire, f"J 1 lab {role} 0 {nonce}")
    return packet(wire, lambda s: s.startswith("S "))


def simple_case(server, content, mode, directory):
    replay_path = directory / (mode + ".rfr")
    with subprocess.Popen([str(server), "--content", str(content), "--port", "0", "--code", "lab",
                           "--bots", "0", "--mode", mode, "--seconds", "14",
                           "--target", "3", "--record", str(replay_path)], text=True, stdout=subprocess.PIPE) as process:
        try:
            with selectors.DefaultSelector() as wait:
                wait.register(process.stdout, selectors.EVENT_READ)
                assert wait.select(3)
            ready = process.stdout.readline()
            port = int(ready.split()[1])
            with peer(port) as spectator, peer(port) as mismatch, peer(port) as left, peer(port) as right:
                first = join(left, "P", "left")
                left_slot = int(header(first)[4])
                assert left_slot >= 0
                if mode != "drill":
                    assert int(header(join(right, "P", "right"))[4]) >= 0
                assert int(header(join(spectator, "O", "watch"))[4]) == -1
                send(mismatch, "J 1 lab P 7 different")
                assert packet(mismatch, lambda s: s == "E version") == "E version"
                packet(spectator, lambda s: s.startswith("S ") and header(s)[5] == "1", limit=6)
                send(left, "B")
                packet(spectator, lambda s: s.startswith("S ") and left_slot not in presence(s))
                rejoined = join(left, "P", "again")
                left_slot = int(header(rejoined)[4])
                assert left_slot >= 0
                remaining = [spectator] + ([right] if mode != "drill" else [])
                initial = snapshot_at(spectator, int(header(rejoined)[2]) + 2, [*remaining, left])
                start_tick = int(header(initial)[2])
                origin = feet(initial, left_slot)
                # The outer spawn lanes are open along Z. Test input expiration
                # where a collision cannot make stale movement look neutral.
                yaw = -18000 if origin[2] < 0 else 0
                send(left, f"I 1 {start_tick} {yaw} 0 0 100 0 -1")
                moving = snapshot_at(spectator, start_tick + 12, [*remaining, left])
                assert math.dist(origin, feet(moving, left_slot)) > .5, "movement command was not applied"
                settled = snapshot_at(spectator, start_tick + 35, [*remaining, left])
                still = snapshot_at(spectator, start_tick + 54, [*remaining, left])
                keepalive_drift = math.dist(feet(settled, left_slot), feet(still, left_slot))
                assert keepalive_drift <= .05, "keepalive retained a stale movement command"
                left.close()
                expired = packet(spectator, lambda snap: snap.startswith("S ") and left_slot not in presence(snap),
                                 limit=9, keepalive=remaining)
                expiration_ticks = int(header(expired)[2]) - int(header(still)[2])
                assert 180 <= expiration_ticks <= 215, f"unexpected silent lease length: {expiration_ticks}"
                with peer(port) as replacement:
                    after_timeout = join(replacement, "P", "recovered")
                    assert int(header(after_timeout)[4]) >= 0 and header(after_timeout)[5] == "1"
                    snap = packet(spectator, lambda value: value.startswith("S ") and header(value)[5] == "2",
                                  limit=9, keepalive=[*remaining, replacement])
                    result = list(map(int, [*header(snap)[8:10], header(snap)[12]]))
                assert result == [0,0,-1], result
        finally:
            process.terminate()
            summary = process.communicate(timeout=5)[0]
        assert process.returncode == 0
        counters = summary.split()
        assert counters[0] == "SUMMARY" and int(counters[9]) == 1, summary
        return {"mode": mode, "spectator": True, "version_rejection": True,
                "voluntary_leave": True, "fresh_rejoin": True, "silent_timeout": True,
                "expiration_ticks_from_close": expiration_ticks, "stale_input_hold_m": keepalive_drift,
                "draw": result, "server_summary": summary.strip()}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path)
    opts = parser.parse_args()
    source = opts.source.resolve()
    out = opts.out.resolve()
    out.mkdir()
    values = []
    with ThreadPoolExecutor(max_workers=4) as executor:
        for mode in ["drill", "control", "capture", "free"]:
            values.append(executor.submit(simple_case, source / ".build/relayfront-server", source / "client/content", mode, out))
    report = [item.result() for item in values]
    for row in report:
        recording = out / (row["mode"] + ".rfr")
        assert replay(recording, source / "client/content/switchyard.arena")["result"] == row["draw"]
    (out/"matrix.json").write_text(json.dumps(report, indent=2)+"\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
