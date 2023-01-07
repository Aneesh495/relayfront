# Authority and evidence

```mermaid
flowchart LR
    P[Player input] --> U[Sequenced UDP command]
    U --> L[Private lobby]
    L --> M[30 Hz match authority]
    A[Arena document] --> M
    A --> G[Godot arena renderer]
    M --> S[Snapshot and input acknowledgement]
    S --> C[Local correction and remote pose interpolation]
    C --> G
    M --> R[Full-tick pose recording]
    R --> V[Independent Python objective evaluator]
    R --> G
```

## Input through receipt

[client/main.gd](../client/main.gd) quantizes local controls and sends the latest command at 30 Hz. [server/main.cpp](../server/main.cpp) checks the profile and sequence before replacing an input. [server/match.cpp](../server/match.cpp) advances movement, history, gear, objectives and end conditions in that order. The server sends an outcome with an authoritative tick. The desktop renders the score and the winner from that outcome.

## Arena through collision

[server/world.cpp](../server/world.cpp) validates marker values, spawn balance and nav edges. Static boxes, ramps and arena boundaries participate in movement and ray tests. [client/arena_view.gd](../client/arena_view.gd) renders those same markers and adds decorative perimeter and background geometry. Decorative geometry sits outside ordinary movement paths.

## Snapshot through remote motion

The desktop advances a bounded queue of unacknowledged horizontal motion, reconciles toward the authoritative feet and eases remote avatars toward fresh snapshots. Camera yaw remains locally controlled. Vertical motion comes from the server. UDP input and snapshot sequences reject older messages. A six-tick pose window bounds target rewind, with current-time world geometry and spawn protection.

## Recording through independent verdict

A completed round publishes a closed recording through an atomic rename in its destination directory. [tools/verify.py](../tools/verify.py) reads the versioned arena and reconstructs control ownership, hold ticks, score and terminal verdict from recorded poses and match rules. It also checks capture returns and derives the free-for-all winner from recorded kill totals. Reproducing all projectile and collision decisions requires additional inputs and evidence.

## Implementation decisions

1. Use C++ for the authority and Godot for presentation. Both local and multiplayer matches go through UDP and the same binary.
2. Use absolute yaw and latest movement state. Reordering cannot undo a newer accepted command.
3. Keep arena files textual to support side-by-side review of layout changes.
4. Bind server startup to loopback by default. Private interface selection is explicit.
5. Limit admission and per-tick traffic processing. A noisy lobby has a finite parsing budget.
6. Advance simulation at 30 Hz and send periodic snapshots. Presentation follows a separate rendering clock.
7. Record events with server ticks and short event history. UI playback deduplicates event serials.
8. Keep lag rewind at six ticks and sample current geometry where authority may have changed.
9. Expire silent peers and refill with bots while the match remains active.
10. Keep bot routes on an authored graph and use line-of-sight for current combat decisions.
11. Separate package identity from gameplay version. Source SHA and SHA-256 live with the packaged builds.
12. Preserve completed recording state through close and rename. A partial file indicates an unfinished recording.

[Godot multiplayer documentation](https://docs.godotengine.org/en/stable/tutorials/networking/high_level_multiplayer.html)
