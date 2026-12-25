# Afterglow

Afterglow samples the colors on one Mac display and streams them to a Hue entertainment area. This local prototype requires macOS 15 or later, a Hue Bridge, and an area configured in the Hue app.

## Run

With Xcode and Swift 6 installed:

```sh
make app
open .build/Afterglow.app
```

Click the sunset icon in the menu bar. `make app` uses your Apple Development certificate so macOS can recognize Afterglow across rebuilds. If you have multiple certificates, set `SIGN_IDENTITY` to the one you want. Without a certificate, use `make app SIGN_IDENTITY=-` for an ad hoc build. You may need to grant screen recording again after each ad hoc build.

1. Select a display and click **Preview**. Allow screen recording when macOS asks. If macOS requests a restart, quit and reopen Afterglow. The swatches show left, center and right until you select an area. Click **Stop** when done.
2. Click **Find** or enter the bridge’s private IPv4 address. Allow local network access. Click **Connect**.
3. On first use, check the bridge ID against the label on your bridge. Press the physical link button, then click **Pair**. Afterglow pins the certificate it saw during setup and saves the pin and credentials in the local Keychain. Pair only on a trusted network. If the certificate changes, verify the bridge again before using **Pair again**.
4. Choose an area. Stop Hue Sync or any other app using that area. **Test lights** sends red, green and blue for about one second each at up to 25% brightness. This test does not capture your screen.
5. Click **Start sync**. **Response** controls how quickly colors change. **Stop** ends capture and asks the bridge to release the area. Closing the menu leaves the session running.

Afterglow requests 256×144 SDR frames from [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit) at up to 30 FPS. It samples a 64×36 grid, averages colors in linear RGB using the horizontal and vertical positions of each channel, and sends RGB updates over DTLS at up to 25 Hz. It keeps frames in memory and sends only light colors to the bridge. Screen recording can return black pixels for protected content.

The prototype stops on sleep. It does not automatically reconnect, restore a previous scene, or support multiple bridges at once.

## Check the build

- `make test` runs the offline tests.
- `AFTERGLOW_DTLS_TEST=1 make test` also runs a loopback test using `/opt/homebrew/opt/openssl@3/bin/openssl`. The app uses Apple’s Network framework for DTLS.
- `make benchmark` times the sampler on synthetic frames. It excludes screen capture, WindowServer, networking, and the menu bar UI.
