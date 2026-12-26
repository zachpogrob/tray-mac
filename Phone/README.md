# iPhone Screenshots

Tray can receive a screenshot saved to Photos over a direct encrypted Wi-Fi connection. Setup is optional. When you choose Set Up iPhone, Tray downloads the receiver from GitHub and verifies it against a SHA-256 digest pinned in Tray’s source. Go is only needed to rebuild the receiver.

## Build

Use the regular Tray build instructions for the Mac app. To reproduce the Apple silicon receiver from the source root, use the Go version in Receiver/go.mod.

```sh
export TRAY_BUILD_DIR="$(mktemp -d)"
bash Phone/build.sh test
bash Phone/build.sh
```

Compare the printed hash with Sources/PhoneReceiver.swift. The build does not install or enable the receiver.

## Pair a phone

1. Turn on iCloud Drive for Shortcuts on both devices using the same Apple Account. Open Shortcuts once. Join the same private Wi-Fi.
2. In Tray’s menu, open **iPhone Screenshots…** and click **Set Up iPhone**. On iOS 27, enable **Allow Running Scripts** in Settings → Apps → Shortcuts → Advanced. This affects all shortcuts. Only run shortcuts you trust.
3. In Files, search iCloud Drive for **Send to Tray**. If multiple matches appear, use the exact folder in **Can’t find it?**. Tap the shortcut and add it. Leave the private Pair.txt file in place.
4. In Shortcuts, edit **Send to Tray**. Add a Screenshot automation for saves to **Photos** only. Choose **Run Immediately** if offered and tap **Done**. Keep only one automation enabled.
5. Click **Test the connection**. Take a non-sensitive screenshot and let the preview disappear. Check the address and server fingerprint in **What should I allow?** before trusting a new connection. Never enter a Mac login password. If the details differ, cancel.
6. Tray confirms the first image it receives. Auto-Copy is optional and applies to Mac screenshots, AirDrop and iPhone. Each new arrival can replace your clipboard. All saved screenshots, including private ones, are eligible.

To stop, turn off the automation on your phone and choose **Disconnect iPhone** on the Mac. Tray revokes the local pairing and attempts to remove only matching setup files. If iCloud was offline, check the old setup folder manually. Existing downloads stay in place. For earlier beta pairings, **Pause iPhone** retains those files for **Resume**.

## Privacy and limits

The Mac signs a shortcut via Apple before generating a random password. The shortcut contains the receiving address and a relative file path. The host key and password digest stay in Application Support/Tray/Phone. The shortcut and secret sync in a dedicated Shortcuts/Tray-XXXXXXXX folder. Keep Pair.txt private. Anyone with it on the same subnet could submit images. No Mac Remote Login, shell, forwarding, or sender-specified filenames.

Screenshots travel directly via SSH. Tray saves the received bytes unchanged in Downloads. New shortcuts use binary input (tray-image-v2). Earlier Base64 shortcuts still work. The receiver accepts one PNG, JPEG, HEIC or HEIF up to 24 MiB and 24 megapixels per call. The Mac must be awake, with Tray open and port 52397 available on a private IPv4 network on en0. The shortcut uses the Mac’s address at setup. If the address changes, reconnect on the original network or pair again. There is no offline queue.

## Integration test

On an isolated Mac with a free receiver port, after building, run `bash Phone/check-setup.sh --test-icloud`. This explicitly signs and uploads a disposable test shortcut and pairing file to the signed-in user’s iCloud Drive. It uses a separate test bundle, preferences, Downloads folder and pasteboard, then disconnects. Only the test app’s own guide is captured. The phone-side taps and trigger are not automated. The test sender runs on the Mac using SSH with the generated host key pinned. Verify the permission prompts, automation and timing separately on an iPhone.
