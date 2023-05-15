import argparse
import csv
import hashlib
import json
from pathlib import Path
import random
from statistics import median
import subprocess
import time


FIELDS = ("pad_ticks", "contested_ticks", "max_contest_streak", "carrier_ticks", "escort_ticks",
          "steer_samples", "stall_samples", "gear_events", "aim_samples", "aim_degrees_sum",
          "kills", "score_a", "score_b")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("driver", type=Path)
    parser.add_argument("maps", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--skill", type=int, choices=range(3), default=1)
    args = parser.parse_args()
    args.destination.mkdir(parents=True)
    randomize = random.Random(646364033)
    trials = []
    for mapfile in sorted(args.maps.glob("*.arena")):
        for mode in ("control", "capture"):
            for replicate in range(4):
                trials.append({"map": mapfile.stem, "mode": mode, "replicate": replicate,
                               "seed": randomize.randrange(1, 2**31), "arms": randomize.sample([0, 1], 2)})
    plan = json.dumps(trials, indent=2)
    commitment = hashlib.sha256(plan.encode()).hexdigest()
    (args.destination / "plan.sha256").write_text(commitment + "\n")
    print("PLAN_SHA", commitment, "paired trials", len(trials), flush=True)
    outputs = []
    started = time.monotonic()
    for trial_id, test in enumerate(trials):
        for arm, implementation in zip("AB", test["arms"], strict=True):
            argv = [str(args.driver.resolve()), str(args.maps / (test["map"] + ".arena")),
                    test["mode"], str(test["seed"]), str(implementation), str(args.skill)]
            data = subprocess.check_output(argv, text=True, timeout=15).strip().split(",")
            values = [float(v) if "." in v else int(v) for v in data]
            outputs.append({"trial": trial_id, "arm": arm, "map": test["map"], "mode": test["mode"],
                            **dict(zip(FIELDS, values, strict=True))})
    with (args.destination / "blinded.csv").open("w", newline="") as file:
        writer = csv.DictWriter(file, outputs[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(outputs)
    (args.destination / "plan.json").write_text(plan)
    grouped = {}
    for mode in ("control", "capture"):
        grouped[mode] = {}
        for strategy, identifier in (("objective", 0), ("chase", 1)):
            rows = [row for row in outputs if row["mode"] == mode
                    and trials[row["trial"]]["arms"]["AB".index(row["arm"])] == identifier]
            keys = ("pad_ticks", "contested_ticks", "carrier_ticks", "escort_ticks", "kills", "score_a", "score_b")
            sums = {k: sum(row[k] for row in rows) for k in FIELDS}
            grouped[mode][strategy] = {
                "rounds": len(rows),
                "median": {key: median(row[key] for row in rows) for key in keys},
                "goals": sums["score_a"] + sums["score_b"],
                "stall_share": sums["stall_samples"] / max(1, sums["steer_samples"]),
                "aim_degrees": sums["aim_degrees_sum"] / max(1, sums["aim_samples"]),
                "escort_share": sums["escort_ticks"] / max(1, sums["carrier_ticks"]),
            }
    result = {"runtime_seconds": round(time.monotonic() - started, 3), "plan_sha256": commitment,
              "skill": args.skill, "matches": len(outputs), "results": grouped}
    (args.destination / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
