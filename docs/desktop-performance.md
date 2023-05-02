# Desktop timing workload

Run three 12-second Switchyard control rounds on Apple Silicon macOS with the Godot 4.8 Compatibility renderer. One Godot client has a graphical window at the default 1152 × 720 size. Another Godot client renders headlessly. Run the native authority and two fill bots on the same host. The proxy uses the default seeded 6–58 ms delay and 3.5% loss profile. Both clients steer for the pad.

Use the same default shadow settings and cap both clients at 120 FPS. Measure consecutive wall-clock intervals between rendered client callbacks during the live phase. Record correction distance from the current predicted pose to the recomputed pose for each live snapshot. A hard correction exceeds 1.7 m. Report p50, p95, p99 and maximum using nearest-rank percentiles. Keep every run and the raw samples. Each run needs a scored receipt agreed by both clients, the authority and the independent replay before its timing is interpreted.

This workload's floors are a p95 frame interval at most 33.34 ms and a p95 correction at most 0.75 m. Require at least 200 graphical frame samples and 80 correction samples per trial. This measures one scene and hardware profile. Larger lobbies, longer rounds, and other GPU and compositor profiles need separate runs.

```sh
make bootstrap
for trial in 1 2 3; do
  python3 tools/paired.py --godot /path/to/godot --server .build/relayfront-server \
    --render-first --out ".build/desktop-timing-${trial}"
done
```
