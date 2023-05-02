# Operations and verification

Start the authority with `--port 0` to request a free port. The `READY` line gives the chosen port, map and arena revision. Bind an address reachable from the client only inside your private network. Use Ctrl+C or send TERM for a clean shutdown. The `SUMMARY` line includes accepted, stale and malformed command counts, version errors and the maximum observed update duration.

A stale `.partial` recording can be retained for diagnosis. Choose a fresh recording destination before restarting. Reconnect with the same lobby code using the menu. The server may assign a new slot after a disconnect.

Run the bounded loopback campaign with `make acceptance OUT=.build/arena-evidence`. The verifier checks source and artifact hashes when given `--source` and `--server`. Four controls alter the score, objective owner, objective progress and winner, then rewrite the checksum. Each must reach semantic rejection.

Use `python3 tools/mode_matrix.py . .build/mode-matrix` after building the authority to check spectator admission, content rejection, voluntary leave, silent lease expiration, fresh rejoin and a replay-verified draw in each mode. The test also sends keepalives without input and checks that movement stops.

A longer stress run uses repeating rounds and sends inputs through sixteen UDP clients. The command runs in real time.

```sh
python3 tools/acceptance.py --server .build/relayfront-server --content client/content \
  --out .build/hour-evidence --campaign --soak-seconds 3600
python3 tools/verify.py .build/hour-evidence --source . --server .build/relayfront-server --negative-controls
```

The load tool measures server update duration, snapshot gaps and accepted inputs. The paired desktop probe records frame intervals and correction magnitudes for each client. Use `--render-first` and the [desktop timing workload](desktop-performance.md) for graphical measurements.

Run the bot-filled desktop pair on one host with the following command. Its output includes both visible receipts, the server counters and an independently checked recording. Keep the output from every trial when comparing profiles.

```sh
python3 tools/paired.py --godot /path/to/godot --server .build/relayfront-server \
  --profile jitter --out .build/paired-evidence
```

Use the **Preview artifacts** workflow to build from a verified commit or tag. Each builder unpacks the desktop and server artifacts outside the checkout and runs their real entry points.

Use **Publish verified preview** with a prepared draft tag and the completed build run ID. It checks the tag against the run, verifies each builder's manifest and compares the staged GitHub asset digests before publishing.
