# Metal renderer verification

Device: Apple M1 Max. Offscreen BGRA8 render target, 1280 × 720. Times in milliseconds. The warm run includes phrase changes. CPU measures encoding and submission. GPU times come from completed Metal command buffers.

| Style | Frames | CPU median | CPU p95 | GPU median | GPU p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fisheye Visual | 180 | 0.02 | 0.03 | 0.19 | 0.29 |
| Native Conversation | 180 | 0.05 | 0.09 | 0.15 | 0.24 |
| Constellation | 180 | 0.04 | 0.07 | 0.09 | 0.10 |

23 styles rendered. 22 distinct single-time images among the authored styles at the chosen fixture times. The two Fisheye variants coincide when no semantic illustration is visible. Repeated seek produced identical pixels. Portrait and ultrawide draws completed. Edge-only center alpha: 0/255.

Style sheet in reading order: Fisheye Visual, Native Conversation, Constellation, Codestyle, Fisheye, Visual, Ship, Codestyle Visual, Branches, Web, Transactions, Maps, Notifications, Editorial, Liquid Chrome, Elastic Type, Minimal Cinema, Glass, Comic Motion, Tunnel, Collage, Orbital, Auto Director.
