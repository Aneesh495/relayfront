import argparse
from concurrent.futures import ThreadPoolExecutor
import json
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


def packet(wire, check, limit=2):
    deadline = time.monotonic() + limit
    while time.monotonic() < deadline:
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


def join(wire, role, nonce):
    send(wire, f"J 1 lab {role} 0 {nonce}")
    return packet(wire, lambda s: s.startswith("S "))


def simple_case(server, content, mode, directory):
    replay_path = directory / (mode + ".rfr")
    with subprocess.Popen([str(server), "--content", str(content), "--port", "0", "--code", "lab",
                           "--bots", "0", "--mode", mode, "--seconds", "7",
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
                left_slot = int(header(join(left, "P", "again"))[4])
                assert left_slot >= 0
                result = None
                terminal = time.monotonic() + 10
                while time.monotonic() < terminal:
                    for wire in [spectator, left] + ([right] if mode != "drill" else []):
                        send(wire, "K")
                    try:
                        snap = spectator.recv(4096).decode("ascii")
                    except TimeoutError:
                        continue
                    if snap.startswith("S ") and header(snap)[5] == "2":
                        result = list(map(int, [*header(snap)[8:10], header(snap)[12]]))
                        break
                assert result == [0,0,-1], result
        finally:
            process.terminate()
            summary = process.communicate(timeout=5)[0]
        assert process.returncode == 0
        return {"mode": mode, "spectator": True, "version_rejection": True,
                "voluntary_leave": True, "fresh_rejoin": True, "draw": result, "server_summary": summary.strip()}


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
