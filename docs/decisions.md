# Architecture decisions

## ADR 01 | Use the native authority for solo and private matches

The desktop starts the same C++ executable that operators run on a private host. Godot owns rendering and controls. The server owns hit results, equipment, scores and round phases. That keeps solo drills and remote matches on one rules path. The extra local process makes package layout and child cleanup part of the desktop contract. [Entrypoints](../Makefile) and [desktop launcher code](../client/main.gd)

## ADR 02 | Send the latest command over UDP

Movement carries an absolute aim, requested axes, gear and buttons with a sequence number. A disconnected client fades into neutral input. A lost command can skip a one-tick action, while older arrivals leave current movement intact. Reliable actions would need an explicit queue and acknowledgement contract. [Command processing](../server/main.cpp)

## ADR 03 | Keep match and visual clocks separate

The server advances at 30 Hz and periodically publishes the authoritative pose. The desktop renders at its own rate and smooths remote targets. This bounds replay and match work while keeping input display responsive. Remote action may visibly lag behind the authority under prolonged loss. [Authority loop](../server/main.cpp) and [presentation loop](../client/main.gd)

## ADR 04 | Predict horizontal movement at the client

The client rebuilds horizontal prediction from the last acknowledged pose and bounded pending commands. Its collision approximation uses visible solids. Vertical motion follows authoritative frames, keeping stairs and ramps on the same rules path as recorded play. Hard corrections can still be visible when inputs are late. [Correction path](../client/main.gd)

## ADR 05 | Bound hit rewind to six ticks

The authority retains a small pose history. A shot can use an earlier target pose when the slot, spawn epoch and history tick still match. Shots query current world geometry, including current foam walls. This bounds memory and keeps newly created cover authoritative during the compensation window. [Hit resolution](../server/match.cpp)

## ADR 06 | Share compact arena markers

One text document supplies bounds, cover, ramps, pickups, positions and graph edges to the renderer and authority. Stable field names make diffs and workshop experiments straightforward. Each reader implements its own role-specific interpretation and compares the content fingerprint when joining or playing a recording. [Arena format](maps.md)

## ADR 07 | Reject invalid maps before running a lobby

The server checks marker limits, balanced spawn and return distances, graph connectivity and visibility along edges before reporting readiness. These checks catch authoring errors that otherwise look like network failure. Straight-line distance and ray clearance are mechanical checks. Competitive fairness still needs actual play data. [Validation](../server/world.cpp)

## ADR 08 | Use audited occupancy for control scoring

Control awards points after 30 uninterrupted ticks of single-team occupancy. Contest and owner changes reset the hold counter. The raw recording emits enough pose precision for a separate implementation to derive the same score. A momentary lead below one full second correctly resolves without a score event. [Scoring](../server/match.cpp) and [independent evaluator](../tools/verify.py)

## ADR 09 | Route bots on authored edges with shared match rules

Bots select objectives, escort targets and combat aim from match state, then emit the same bounded movement inputs as a player. When direct travel is blocked, they search the arena graph. This gives authors control over useful lanes. An invalid or incomplete authored graph can still constrain strategic diversity. [Bot behavior](../server/match.cpp)

## ADR 10 | Keep a playable recording and independent score check

The authority writes full-tick frames to a bounded partial file and renames it when the result is known. The same frame format feeds the Godot viewer and a separate Python scorer. This tests result integrity and makes abandoned recordings recognizable. Frame evidence alone leaves some past input and collision decisions unobserved. [Wire format](protocol.md) and [verifier](../tools/verify.py)

## ADR 11 | Admit peers on private networks

The lobby uses endpoint-bound admission with a shared code. The default listener is loopback. Timed expiration makes room for bot fill or a fresh join. The design assumes a trusted private transport and operator-controlled roster. [Lobby operations](runbook.md)

## ADR 12 | Bind packaged evidence to an explicit Git tag

Build from a clean checked-out commit. Exercise unpacked desktop and server artifacts on their target operating systems, preserve the engine license notices and compare uploaded asset digests before publishing. The macOS bundle retains the upstream engine app structure so its signing layout survives packaging. [Build workflow](../.github/workflows/preview.yml) and [publish workflow](../.github/workflows/publish.yml)
