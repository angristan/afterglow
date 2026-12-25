# Measuring screen sync on macOS

During 30 seconds of screen sync, [Philips Hue Sync](https://www.philips-hue.com/en-us/explore-hue/propositions/entertainment/sync-with-pc) used **2.28× as much CPU time** as Afterglow. Its median memory footprint was **7.96× as large**.

| Main process | Afterglow | Hue Sync | Hue Sync ÷ Afterglow | Afterglow reduction |
| --- | ---: | ---: | ---: | ---: |
| Mean CPU (% of one core) | 2.79% | 6.37% | 2.28× | 56% |
| Median memory footprint | 42.5 MiB | 338.4 MiB | 7.96× | 87% |

The multipliers use Afterglow as the baseline. The percentages in the last column show the reduction relative to Hue Sync. For example, the difference in memory was 295.9 MiB, or 87% of Hue Sync’s footprint.

## Test conditions

Each app ran once on an Apple M2 Mac with 16 GB of memory, macOS 27.3.1, and AC power. Both apps sampled the same external display (2560 × 1440 points at 2× scale) and streamed to the same Hue Bridge and eight-channel entertainment area. Afterglow’s menu and main window were closed. The gradient covered the Hue Sync window.

- **Afterglow:** local release build, 70% brightness, 10% transition speed, 75% saturation, 20% minimum brightness. The run preceded the refactor that shared color transitions between sync and the layout editor.
- **Hue Sync:** 1.13.1fc83 (137), Video mode, Subtle intensity.

[Compare.swift](Compare.swift) displays a moving gradient for 35 seconds. It gives the app five seconds to settle, then measures three consecutive 10-second loops. The gradient runs in a separate process. The script reads process counters and never captures the display.

| CPU (% of one core) | Loop 1 | Loop 2 | Loop 3 |
| --- | ---: | ---: | ---: |
| Afterglow | 2.63% | 2.75% | 2.99% |
| Hue Sync | 6.33% | 6.47% | 6.33% |

CPU is the change in user and system CPU time divided by elapsed time, where 100% is one logical core. Memory is the median of 30 physical footprint samples taken one second apart. Both come from `proc_pid_rusage`. The numbers exclude helper processes, WindowServer, and the gradient generator. They don’t measure GPU use or battery life.

The apps choose their own capture and output rates. Afterglow requests 256 × 144 SDR frames at up to 30 FPS and sends up to 25 updates per second. It limits capture to 20 FPS on battery or in Low Power Mode. After two seconds of nearly unchanged colors, capture drops to 8 FPS on AC power or 5 FPS on battery. Different screen content, settings, and visible previews can change the results.

## Repeat the comparison

Run these commands from the repository root. The gradient covers the selected display and changes the lights if sync is active.

1. Run `swift Benchmarks/Compare.swift` to list display IDs.
2. Start sync in one app. Choose the display and area, then close the menu and hide any open windows. Let the stream settle.
3. Run the matching command below, replacing `2` with the display ID. Wait for the gradient to disappear.
4. Stop sync before switching apps. Use the same display and area for the second run.

```sh
swift Benchmarks/Compare.swift "$(pgrep -x Afterglow)" 2
swift Benchmarks/Compare.swift "$(pgrep -x HueSync)" 2
```

For the cost of color sampling alone, `make benchmark` runs [the sampler](main.swift) on 3,000 synthetic frames with three and ten channels. It excludes screen capture, networking, and rendering.
