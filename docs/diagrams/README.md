# Architecture diagrams

Each diagram has an editable Graphviz source and a rendered SVG.

| Diagram | Editable | Rendered |
| --- | --- | --- |
| Shared match authority | [DOT](authority.dot) | [SVG](authority.svg) |
| UDP command admission | [DOT](command-admission.dot) | [SVG](command-admission.svg) |
| Authoritative tick order | [DOT](tick-order.dot) | [SVG](tick-order.svg) |
| Movement contact and correction | [DOT](movement.dot) | [SVG](movement.svg) |
| Client correction and rendering | [DOT](client-correction.dot) | [SVG](client-correction.svg) |
| Control pad scoring | [DOT](control-score.dot) | [SVG](control-score.svg) |
| Capture cell lifecycle | [DOT](cell-return.dot) | [SVG](cell-return.svg) |
| Bot routing and aim | [DOT](bot-route.dot) | [SVG](bot-route.svg) |
| Shared arena content | [DOT](arena-pipeline.dot) | [SVG](arena-pipeline.svg) |
| Recording and independent verdict | [DOT](recording.dot) | [SVG](recording.svg) |
| Peer lifetime and recovery | [DOT](peer-lifetime.dot) | [SVG](peer-lifetime.svg) |
| Preview artifact verification | [DOT](release.dot) | [SVG](release.svg) |

Run this command from the repository root to refresh the SVGs.

```sh
for path in docs/diagrams/*.dot; do
  dot -Tsvg "$path" -o "${path%.dot}.svg"
done
```
