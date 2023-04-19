# Wire and replay format

The private-lobby protocol sends ASCII UDP messages. Lengths are bounded before parsing. Reliable ordered features are avoided on the round input path.

| Client sends | Purpose |
| --- | --- |
| `J 1 code P revision nonce` | Join as player |
| `J 1 code O revision nonce` | Join as spectator |
| `I seq seen yaw pitch across ahead buttons gear` | Latest input |
| `K` | Keepalive |
| `B` | Leave |

Revision zero requests the server's arena identity. The client checks the returned arena revision before rendering it. Without a match, the server may reply `E code`, `E full`, `E version` or `E ended`. The lobby checks source address and UDP port after join. Use private networks. The code travels in plaintext, and snapshots expose gameplay state to joined clients.

Yaw and pitch are centidegrees. The axes range from -100 through +100. The button bits are jump 1, crouch 2, fire 4 and use 8. Gear -1 preserves selection. A stale command leaves the accepted input unchanged. Movement axes and action buttons become neutral after half a second without a new input sequence. A keepalive preserves the peer lease while that input timer continues. Seven seconds of peer silence frees the slot. A new connection joins through ordinary admission.

Snapshots begin with the schema, tick, acknowledgement, recipient slot, phase, mode, time remaining, scores, owner, presence mask, winner, map identity, revision, carrier, target, hold progress and cell position. Pipe-delimited sections contain players, foam boxes, recent events, available pickups and projectiles. In live transport positions use whole centimeters. A recording keeps hundredths of a centimeter for pose reconstruction.

Recordings start with `RFREPLAY 1 map revision mode seconds target` and contain one snapshot per server tick. The dedicated server closes and renames the recording when the round resolves. The viewer has a 48 MiB input bound and a 21,600-frame cap.
