# Objective bots compared with chase-only bots

This pilot ran 48 matched pairs with eight bots per match. It used four seeds for each arena and mode, with the same map, seed, bot skill and match budget on both sides of a pair. The chase-only arm uses the same map, player state, route search and aim code. Its movement priority chases visible enemies or roams.

The driver writes the seed and arm commitment before running both arms. The CSV records each arm as A or B. The plan reveals the mapping and the summary decodes it after collection. This is a single-operator masked experiment. The seed generator and arm assignment are reproducible.

| Measured outcome | Objective | Chase-only |
| --- | ---: | ---: |
| Control points, total | 397 | 89 |
| Typical contested control ticks, median | 47.5 | 5 |
| Capture returns, total | 183 | 7 |
| Carrier ticks with a live teammate ahead within 5 m | 64.7% | 33.3% |
| Stalled movement intent in capture | 0.10% | 0.45% |
| Aim angle to nearest visible opponent in capture, mean | 1.11° | 1.69° |

In capture, the chase-only arm occupied the pad longer. Median pad occupancy was 369.5 ticks for chase-only and 238.5 for objective. The objective arm spent more time carrying and returning the cell. Aim angle is an observational proxy sampled after the tick. The policies share aim code, and the different angles may reflect where each policy moved.

The production simulation and maps match [Preview 2's source](https://github.com/Aneesh495/relayfront/commit/7d465753997cc71f1c91e2e7317734ae227a0b36). This run used Apple Clang 21 on Apple Silicon. Driver SHA-256 `0f4a79fc58481e5347754db477037919bce5fded943c8e668c1b6b5ae37d3d90`.

```sh
make bot-eval BOT_OUT=.build/bot-eval-reproduction
diff docs/evidence/bot-ablation/blinded.csv .build/bot-eval-reproduction/blinded.csv
```

[Seed commitment](plan.sha256), [decoded plan](plan.json), [raw masked observations](blinded.csv), and [summary](result.json).

The follow-up reused the same 48 matched seeds for each of the three skill settings, for 288 matches. Preview 3 includes the full results for all three settings.

| Skill | Control points, objective | Control points, chase | Capture returns, objective | Capture returns, chase |
| --- | ---: | ---: | ---: | ---: |
| 0 | 466 | 77 | 189 | 4 |
| 1 | 397 | 89 | 183 | 7 |
| 2 | 424 | 80 | 228 | 0 |
