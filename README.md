<p align="center">
  <img src="Artwork/Afterglow.png" width="132" alt="Afterglow: a golden sun behind violet hills">
</p>

# Afterglow

Afterglow is a macOS menu bar app that matches Philips Hue lights to the colors on your display. It uses each light’s position in your entertainment area, so a sunset on the left side of the screen can light up the left side of your room.

The app runs locally. It uses [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) to sample the display and streams colors to your Hue Bridge over DTLS. It keeps frames in memory, captures no audio, and stores bridge credentials in Keychain.

## Build and run

You need macOS 15 or later and Xcode with Swift 6. To control lights, you also need a Hue Bridge on your local network and an entertainment area configured in the Hue app.

```sh
git clone git@github.com:angristan/afterglow.git
cd afterglow
make app
open .build/Afterglow.app
```

`make app` uses your Apple Development certificate so macOS can recognize the app across rebuilds. If you have multiple certificates, set `SIGN_IDENTITY` to the one you want. Without a certificate, use `make app SIGN_IDENTITY=-`. With ad hoc signing, macOS may ask you to grant screen recording again after a rebuild.

## First launch

1. Select the display you want to sample. Grant Screen Recording permission when prompted. If macOS asks, quit and reopen the app.
2. Click **Find Bridges** and allow local network access. If discovery misses your bridge, enter its private IPv4 address and click **Connect**.
3. Check the bridge ID against the label on your bridge. Press the physical link button and click **Pair Bridge**. Afterglow pins the certificate it saw during setup. Pair only on a trusted network.
4. Choose an entertainment area. **Test Lights** sends red, green and blue for about one second each at up to 25% brightness. Stop any other app syncing that area before testing.

You can choose **Set Up Later** and use **Preview** without a bridge. To return to setup, click the monitor in the menu bar and choose **… → Set Up Afterglow**.

## Everyday controls

- **Preview** shows the colors without changing your lights. **Start Sync** sends them to your selected area. The menu bar monitor lights up while either is active.
- **Brightness** limits light output. Increase **Response** for faster changes or lower it for smoother transitions.
- Closing the menu leaves sync running. **Stop Sync** ends screen capture and releases the area. Some streaming services block playback during capture, even in Preview.
- Afterglow remembers your bridge, area, display, and slider settings. It reconnects on launch and waits for you to start syncing. Sleep stops the session.

## Development

The app uses SwiftUI and AppKit. It requests 256×144 SDR frames at up to 30 FPS, samples a 64×36 grid in linear RGB, and sends color updates at up to 25 Hz. The app has no third-party runtime dependencies.

| Command | What it checks |
| --- | --- |
| `make test` | Color sampling, bridge and area selection, and packet encoding |
| `AFTERGLOW_DTLS_TEST=1 make test` | Adds a loopback test using `/opt/homebrew/opt/openssl@3/bin/openssl` |
| `make benchmark` | Times color sampling on synthetic frames, excluding capture, networking, and UI |

## License

The code is available under the [MIT license](LICENSE). The [icon artwork](Artwork/README.md) has separate terms. Afterglow is an independent project with no affiliation with Philips Hue or Signify.
