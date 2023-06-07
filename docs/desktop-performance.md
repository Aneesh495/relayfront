# Desktop timing workload

Run three 12-second Switchyard control rounds on Apple Silicon macOS with the Godot 4.8 Compatibility renderer. One Godot client has a graphical window at the default 1152 × 720 size. Another Godot client renders headlessly. Run the native authority and two fill bots on the same host. The proxy uses the default seeded 6–58 ms delay and 3.5% loss profile. Both clients steer for the pad.

Use the same default shadow settings and cap both clients at 120 FPS. Measure consecutive wall-clock intervals between rendered client callbacks during the live phase. Record correction distance from the current predicted pose to the recomputed pose for each live snapshot. A hard correction exceeds 1.7 m. Report p50, p95, p99 and maximum using nearest-rank percentiles. Keep every run and the raw samples. Each run needs a scored receipt agreed by both clients, the authority and the independent replay before its timing is interpreted.

This workload's floors are a p95 frame interval at most 33.34 ms and a p95 correction at most 0.75 m. Require at least 200 graphical frame samples and 80 correction samples per trial. This measures one scene and hardware profile. Larger lobbies, longer rounds, and other GPU and compositor profiles need separate runs.

All three Apple M2 trials passed. All receipts and independent replays agreed on 4–3. The longest frame was 37.76 ms, and the largest correction was 1.3343 m. Neither quantity was omitted from the samples.

| Trial | Frame samples | Frame p95 | Correction samples | Correction p95 |
| --- | ---: | ---: | ---: | ---: |
| 1 | 1,436 | 11.26 ms | 172 | 0.4974 m |
| 2 | 1,438 | 10.17 ms | 173 | 0.6374 m |
| 3 | 1,438 | 12.90 ms | 171 | 0.4950 m |

[Machine-readable summary](evidence/desktop-timing-v3.json) and [raw client samples and recordings](evidence/desktop-timing-v3.tar.gz).

## Short server follow-up

A separate loopback check held 16 scripted UDP clients under the load harness's seeded delay and loss profile for 90.039 seconds. The authority completed two rounds, accepted 21,955 inputs, ran 2,794 ticks, and recorded zero late updates. Its largest update was 7.523 ms. Monotonic and wall elapsed times agreed within one millisecond. The host used `caffeinate -i` for the test process. [Raw short-run counters](evidence/soak90-preview3.json)

The short run leaves the earlier hour-run timing outlier open. To repeat with the same workload length and also verify the baseline recordings, run the acceptance harness with a fresh output path.

```sh
make bootstrap
python3 tools/acceptance.py --server .build/relayfront-server --content client/content \
  --out .build/short-soak --soak-seconds 90
python3 tools/verify.py .build/short-soak --source . --server .build/relayfront-server --negative-controls
```

```sh
make bootstrap
for trial in 1 2 3; do
  python3 tools/paired.py --godot /path/to/godot --server .build/relayfront-server \
    --render-first --out ".build/desktop-timing-${trial}"
done
```
