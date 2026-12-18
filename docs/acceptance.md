# Preview scope and open gates

The preview makes the original local and private-lobby game available while the full acceptance campaign continues.

| Gate | Coverage and remaining evidence |
| --- | --- |
| G01 | Six authored arenas pass validation and one relay drill each. Ten campaign missions are wired into the game. Native tests exercise all six gear mechanics. The Godot probe checks six distinct sound samples and animation transforms. Full mission playthroughs and controller coverage remain open. |
| G02 | Loopback clients exercise control draw, solo win, capture return, free-for-all, spectator admission and content rejection. Two Godot processes on one Mac displayed a bot-filled 3–3 draw. Two jitter runs displayed 4–3 wins. The two-physical-client demonstration and full per-mode state matrix remain open. |
| G03 | The independent evaluator derives objective and terminal outcomes from recorded poses. Full collision, hit and projectile reconstruction remains open. |
| G04 | Bounded local input fixtures exercise range, truncation, oversize and stale handling. The hour-long load recorded 16 clients, 102 completed rounds and 20 late updates. Its largest update sample was 722.57 seconds. The outlier, desktop frame targets and correction measurements remain open. |
| G05 | A masked, paired experiment compared objective and chase-only bots across all six arenas. Objective bots scored more control points and capture returns, and carriers spent more time with an escort ahead. Human matches, other skill settings and independent experimental review remain open. [Method and raw results](evidence/bot-ablation/README.md) |
| G06 | Replay viewing, map documentation and the desktop and dedicated-server package paths are present. See the release's verification records for any shipped artifacts. |

The flagship production-source and commit targets remain open. The repository includes twelve architecture decisions, twelve editable and rendered diagrams, and four walkthroughs. The loopback harness uses one host.

The hour run used [revision 05153b3](https://github.com/Aneesh495/relayfront/commit/05153b30f38424f53ede5a76744b815998983d00). [Preview 1](https://github.com/Aneesh495/relayfront/releases/tag/v0.1.0-preview.1) retains the raw counters and the desktop pair recordings.
