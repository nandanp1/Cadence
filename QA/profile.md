# Studio window profile

Cadence ran the original After Hours demo in the live studio on an Apple M1 Max, macOS 26.3.1. The Debug capture session played Fisheye Visual, switched to Native Conversation and kept four gallery styles visible. ScreenCaptureKit recorded the studio window at 1710 × 1200 with a requested interval of 1/60 second.

| Measurement | Observed |
| --- | --- |
| Process CPU, median of 11 readings | 14.2% of one CPU core |
| Resident process memory | 123.8–127.8 MiB |
| Main thread waiting in CFRunLoopServiceMachPort during sampling | 596 of 667 stack snapshots |

One-second readings used `ps -p PID -o pcpu=,rss=`. The stack sample used `sample PID 5 5` during the same run. These figures include window capture, gallery views and the Debug runtime. CPU readings are the operating system's process estimates. Resident process memory excludes some GPU allocations. The sampler records stacks at intervals, so the wait count describes sampled main-thread state.

The recording contains window pixels from the current process and the bundled original track aligned to the observed playback position. The capture helper selects the studio's specific window number. System audio and microphone capture are disabled.

For per-style GPU and CPU submission timings, see the [Metal renderer measurements](Renderer/renderer-metrics.md).

The optimized offscreen message-layout cache reuses measured line breaks for an unchanged revealed word count. Its first repeat measurement reduced conversation CPU submission p95 from 0.12 ms to 0.07 ms at 1280 × 720. Results vary between runs. The live display probe separately measures presentation intervals using Metal drawable callbacks. [Window measurements](window-frames.md)
