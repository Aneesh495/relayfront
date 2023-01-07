# Arena authoring

Edit files in [client/content](../client/content). A workshop run uses the same server and renderer as a normal match. Enable **Workshop markers** on the menu, select the changed arena and inspect spawn posts and links. Disable the overlay before deployment.

| Record | Fields |
| --- | --- |
| `relayfront 1` | Required first line |
| `name` | Display text |
| `palette` | amber, ocean, rust, moss, ice, violet |
| `bounds` | Half-width and half-depth in meters, measured from origin |
| `pad` | Center X Y Z and radius |
| `home` | Team 0 or 1, X Y Z |
| `spawn` | Team, X Y Z, yaw in whole degrees |
| `box` | Minimum X Y Z, maximum X Y Z, material |
| `ramp` | Box fields followed by the rising direction +x, -x, +z or -z |
| `pickup` | Zero-based gear ID, X Y Z |
| `nav` | Node X Y Z |
| `link` | Two zero-based node IDs, bidirectional |

Material IDs are steel, stone, stripe, glass and moss. The format uses UTF-8 with LF line endings and spaces between fields. The parser validates team spawn counts and distance to the pad, balanced home-to-pad distances, containment, a connected nav graph and line-of-sight along each authored nav edge. Free-for-all uses the same spawn pool and prefers clearance from occupied positions. Full competitive fairness requires play data.

```sh
make bootstrap
.build/relayfront-server --content client/content --validate
```

A byte change modifies the arena revision. Package the changed file for all participants and restart the lobby. Match and replay loading require the matching revision.

The built-in arenas are procedural meshes driven by the arena format. [Khronos glTF](https://www.khronos.org/gltf/) is a reference for future authored art interchange.
