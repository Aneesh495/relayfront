# Source walkthroughs

## Win a local relay drill

Run `make demo GODOT=/path/to/godot` and deploy the Switchyard drill. Follow the pad marker and hold until the receipt appears. [The desktop](../client/main.gd) launches the authority with the drill rules and waits for the first matching snapshot. [The match](../server/match.cpp) counts consecutive occupancy and emits a terminal result. The receipt uses the server's score and winner.

## Check private transport and replay

Run `make acceptance OUT=.build/walkthrough-evidence`. [The harness](../tools/acceptance.py) launches the server's normal CLI, directs two loopback clients to contest the Switchyard pad, and collects frames through a spectator. [The verifier](../tools/verify.py) reads the recaptured poses and computes the verdict. Open the resulting `contested.rfr` in the desktop viewer to seek to the end.

## Trace a spread emitter shot

In [gear resolution](../server/match.cpp), each ray intersects the current solids and the eligible target poses. The authority sums pellet damage by slot before applying it and sends a shot and representative impact cue. Run `make gear-test` to check the emitter's expected close-range damage, grenade bounce and fuse, foam collision and expiration, and the team patch. [Gear test source](../tests/gear.cpp)

## Validate an arena change

Open [Switchyard's arena document](../client/content/switchyard.arena) to see the pad, perimeter bounds, cover and authored nav links. Run `.build/relayfront-server --content client/content --validate` after editing. [The loader](../server/world.cpp) reports malformed markers, obstructed links and fairness-profile violations. Enable workshop markers in the menu to examine the same spawns and links in the Godot scene.
