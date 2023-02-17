# Relayfront

Relayfront is a low-poly arena FPS set in industrial relay stations. Hold a live relay, run a signal cell back to base, or play a free-for-all. The Godot desktop client uses the same C++ match authority in local drills and private UDP lobbies.

![Relayfront menu and Switchyard](docs/screens/menu.png)

## Play

The [prerelease page](https://github.com/Aneesh495/relayfront/releases) lists packaged builds. Extract the desktop bundle and open a terminal in the extracted directory.

```sh
./play
```

Choose an arena and deploy locally. The first campaign mission teaches the relay pad. Later missions add opponents, capture returns and more demanding bot settings. Use WASD to move, Space to jump, C or Ctrl to slide, mouse to aim and fire, and 1 through 6 to select acquired gear. The controller uses the sticks, A, B, Y and the right trigger. Escape or Start returns to the menu.

Reduced motion turns off camera bob, kick and contact particles. The display menu also includes a higher-contrast reticle, shadow reduction, mute and workshop markers.

## Build from source

Install Godot 4.8, Python 3.11 or later, Make and a C++20 compiler. Apple Silicon macOS and x86-64 Linux are the preview targets.

```sh
make bootstrap
make demo GODOT=/path/to/godot
make test OUT=.build/test-evidence
make acceptance OUT=.build/arena-evidence
make verify OUT=.build/arena-evidence
```

Use a fresh evidence directory for each capture. Launch the desktop through Make so the game can start the local native authority. The launcher in a packaged build supplies the matching paths.

## Private lobby

Run from an extracted dedicated-server bundle. Use a private IPv4 interface and share the address, port and code with your group. The example binds to loopback.

```sh
./relayfront-server --content content --map switchyard --mode control \
  --bind 127.0.0.1 --port 28711 --code relay --bots 7 --record round.rfr
```

Enter the same address and code in the desktop lobby panel. Select **Join** or **Spectate**. Completed recordings can be opened from the menu. Spectators can join a finished round while the process is running. For an uninterrupted series of private rounds, replace recording with `--rotate`.

## Arenas and gear

| Arena | Layout |
| --- | --- |
| Switchyard | Central service lane, cargo covers and an inspection ramp |
| Spillway | Wide dam floor, raised strips and long lateral cover |
| Siltworks | Tight quarry approaches with staggered stone pillars |
| Glasshouse | Planter corridors and tall sightline breaks |
| Cold Vault | Compressed center and cold-store loading lanes |
| Night Grid | Broad control pad with two raised service terraces |

| Gear | Play effect |
| --- | --- |
| Pulse carbine | Rapid single pulse |
| Ion sidearm | Slower, stronger pulse |
| Spread emitter | Five rays across a short arc |
| Bounce cell | Timed bouncing projectile with local splash |
| Foam wall | Short-lived solid cover |
| Field patch | Line-of-sight health pulse for nearby allies |

## Engineering notes

- [Authority and evidence](docs/architecture.md)
- [Architecture decisions](docs/decisions.md)
- [Editable and rendered diagrams](docs/diagrams/README.md)
- [Source walkthroughs](docs/walkthroughs.md)
- [Arena authoring](docs/maps.md)
- [Wire and replay format](docs/protocol.md)
- [Operations and verification](docs/runbook.md)
- [Acceptance status](docs/acceptance.md)
