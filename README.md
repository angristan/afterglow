<p align="center">
  <img src="Artwork/Afterglow.png" width="100" alt="Afterglow">
</p>

# Afterglow

Afterglow syncs Philips Hue lights with your Mac’s display. Each lamp or strip segment follows the colors near its position in the room. You can start sync from the menu bar, adjust individual lights, and edit your Hue entertainment areas in 3D.

<img src="Docs/Screenshots/main.png" width="864" alt="Afterglow syncing a sample studio with two gradient strips and three lamps">

Afterglow runs locally. It samples the display with [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit), keeps frames in memory, and sends colors to your Hue Bridge over DTLS. It captures no audio. Bridge credentials stay in Keychain.

## Performance

In this test, Afterglow used **56% less CPU time** and **87% less memory** than [Philips Hue Sync](https://www.philips-hue.com/en-us/explore-hue/propositions/entertainment/sync-with-pc).

| Main process | Afterglow | Hue Sync 1.13.1fc83 | Hue Sync ÷ Afterglow |
| --- | ---: | ---: | ---: |
| Mean CPU (% of one core) | 2.79% | 6.37% | **2.28×** |
| Median memory footprint | 42.5 MiB | 338.4 MiB | **7.96×** |

Each app ran once for 30 seconds on the same M2 Mac, syncing a moving gradient to the same eight-channel Hue area. Each used its own update rate. The test didn’t measure color accuracy or latency. [See the settings and repeat the benchmark](Benchmarks/README.md).

## Build and run

You need macOS 15 or later and Xcode with Swift 6. Afterglow has no third-party runtime dependencies.

```sh
git clone git@github.com:angristan/afterglow.git
cd afterglow
make app
open .build/Afterglow.app
```

`make app` signs with your Apple Development certificate so macOS can recognize Afterglow across rebuilds. Set `SIGN_IDENTITY` to choose a specific certificate. If you have none, use `make app SIGN_IDENTITY=-`. With ad hoc signing, macOS may ask for Screen Recording permission again after a rebuild.

## Start syncing

<img align="right" src="Docs/Screenshots/menu.png" width="290" alt="Menu bar panel showing live strip colors, the Movies preset, brightness, and transition speed">

1. Choose a display and allow Screen Recording. If macOS asks, quit and reopen Afterglow.
2. Click **Find Bridges** and allow local network access. You can also enter the bridge’s private IPv4 address.
3. Check the bridge ID against its label. Press the physical link button, then click **Pair Bridge**. Pair on a trusted network: Afterglow pins the certificate it sees during setup.
4. Choose an entertainment area or create one with **New Area**. **Test Lights** cycles through red, green, and blue at up to 25% brightness.
5. Click **Start Sync**. Closing the menu or window leaves sync running. **Stop Sync** releases the area. Sleep stops the session.

To try Afterglow without a bridge, choose **Set Up Later** and **Preview Only**. The map shows eight sample zones. Some streaming services block playback while screen capture is active, including during preview.

<br clear="right">

## Lights and layouts

Choose **Open Afterglow…** (⌘O) in the menu bar. Click a light or strip to see which parts of the screen it samples. Drag empty space to rotate the room.

<p>
  <img src="Docs/Screenshots/manual.png" width="49%" alt="Manual power, brightness, color, and calibration controls for a monitor strip">
  <img src="Docs/Screenshots/layout.png" width="49%" alt="Editing the endpoints and height of a shelf strip in the 3D room">
</p>

- **Manual control:** Stop sync or preview. Click a light or choose **All lights**. Changes take effect immediately. Adjusting brightness or color turns the lights on. Choosing a color sets the entire strip to that color.
- **Sync calibration:** Dim a light or shift its colors warmer or cooler, even while syncing. These settings follow the light across areas on this Mac. When lights share a Hue channel, Afterglow averages their calibration settings.
- **Edit Layout:** Check the lights to include. Drag a light across the floor plan and use **↕** for height. Drag a strip by either end or choose **Reverse**. Hue controls the shape of strips with a single anchor.
- **Preview** shows estimated colors until Hue assigns channels on save. **Identify** flashes the physical light once, even before you save.

To sync just one light, leave it checked and clear the others. **Save as New Area** turns on when membership changes. Give the copy a name and click **Create Area**. If you turn that option off, **Save** changes the original area for every app that uses the bridge.

## Sync settings

**Movies**, **Gaming**, and **Ambient** set brightness, transition speed, saturation, and minimum brightness. You can adjust brightness and speed from the menu bar during sync. Open **Settings → Sync** for the other controls.

- **Minimum brightness** is relative to sync brightness. A 20% minimum at 50% brightness keeps the brightest channel at or above 10%. Black frames use neutral white at that level.
- **Ignore black bars** crops matching dark borders before sampling. It’s on by default. **Prioritize screen edges** gives more weight to colors near the frame edges. Both apply on the next capture.
- **Restore light settings** saves power, brightness, and color, gradient, or effect in memory before sync. Afterglow checks the area before restoring those settings on stop. It can’t resume a dynamic scene or restore settings after a crash.

## Automation

In **Settings → Automation**, enable launch at login, register **⌃⌥⌘S** to toggle sync, or choose apps that start sync when they fill the selected display. Automatic sync stops when the app loses focus or leaves fullscreen. If you stop manually, Afterglow waits until you switch apps or leave fullscreen.

In [Shortcuts](https://support.apple.com/guide/shortcuts-mac/welcome/mac), search for **Afterglow** to start, stop, or toggle sync. To start sync when launching from Terminal, run `open .build/Afterglow.app --args --start-sync` with Afterglow closed. This requires a previously paired bridge and a saved area.

## Development

Run `make test` for the offline tests. `AFTERGLOW_DTLS_TEST=1 make test` also runs a local DTLS exchange using `/opt/homebrew/opt/openssl@3/bin/openssl`. See [Benchmarks](Benchmarks/README.md) for profiling commands.

## License

[MIT](LICENSE) for the code. The [icon artwork](Artwork/README.md) has separate terms. Afterglow is independent of Philips Hue and Signify.
