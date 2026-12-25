<img src="docs/icon.png" width="96" alt="">

# Hop

Connects a Samsung phone to a Mac over your own Wi-Fi. No account, no cloud, no tracking.

- Phone notifications pop up on the Mac with the app's own icon and replies. Dismissing on one clears the other.
- Incoming calls stay on the Mac's screen while they ring, with buttons to accept or decline. You talk on the phone.
- One-time codes arrive hidden. Touch ID shows and copies them.
- Copy on the Mac, paste on the phone. One tap to go the other way.
- Control the phone's music from the Mac. Whatever the Mac plays, YouTube in a browser included, shows up in the
  phone's notification panel and lock screen, with volume buttons.
- Phone battery in the menu bar.
- Ring the phone from the Mac, even when it's on silent.

The Mac app is about 500 KB and the phone app about 65 KB. Neither uses any outside libraries.

It needs macOS 15.4 or later and Android 14 or later. It was made with a Galaxy S24 and macOS 27 in mind, and other
Android phones should work too.

## Before you use it

- **It's new.** Most features have been tested on a virtual Android 17 phone. Accepting and declining phone calls also works
  on a real Galaxy S24. The Mac's pop-ups, and installing past Play Protect, haven't been confirmed with a real Galaxy yet.
- **The security hasn't been independently reviewed.** Hop uses standard encryption, but the way it's put together is
  its own. It handles your notifications and one-time codes, so read [how it's protected](#how-its-protected) and
  decide for yourself.
- **Google Play Protect blocks the phone app if you open the APK on the phone**, because it can read notifications.
  Install it from the Mac instead, as described below, and leave Play Protect on.
- **A few features use private parts of macOS**, so a macOS update could break them. They're
  [listed below](#private-parts-of-macos).
- **Only install a copy that you built, or that comes from someone you trust.** Any app with these permissions can read
  everything in your notifications.

## Build

You need a Mac with [Homebrew](https://brew.sh) and Apple's Command Line Tools (`xcode-select --install`).

```
brew install openjdk@17
brew install --cask android-commandlinetools
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
/opt/homebrew/share/android-commandlinetools/cmdline-tools/latest/bin/sdkmanager \
    "platform-tools" "build-tools;36.0.0" "platforms;android-36"

mac/build.sh        # makes dist/Hop.app
android/build.sh    # makes dist/Hop.apk
```

If the Android tools are somewhere else, set `ANDROID_HOME` and `JAVA_HOME` first.

## Set up

**Mac**

1. Copy `dist/Hop.app` to Applications and open it. It lives in the menu bar.
2. Say yes when macOS asks about the local network and notifications.
3. Choose **Settings > Open at Login** from its menu if you want it always on.

**Phone**

1. Install Hop from the Mac, by cable:
   1. On the phone, open **Settings > About phone > Software information** and tap **Build number** seven times.
   2. In **Settings > Developer options**, turn on **USB debugging**. If it's greyed out, turn off
      **Settings > Security and privacy > Auto Blocker** first.
   3. Connect the phone to the Mac, run `android/install.sh`, and tap **Allow** on the phone.
   4. Turn USB debugging off again, and Auto Blocker back on. Some banking apps won't open while debugging is on.
2. Open Hop and allow each item it lists. If the notification switch is greyed out, tap it once and close the
   message. Then open **App info**, tap **⋮ > Allow restricted settings**, and try again.
3. Tap your Mac's name. Check that both screens show the same code, and confirm on both. The Mac asks for Touch ID or
   your password.

The same steps install updates.

Text you copy on the Mac reaches the phone by itself while they're connected. If Hop's menu shows **Turn On
Automatic Clipboard…**, macOS wants your permission first: copy some text, choose that item, then allow Hop in
**System Settings > Privacy & Security > Paste from Other Apps**.

Hop doesn't need Accessibility (called **System & App Protection Override** in macOS 27.3), so leave that off.

### Why Play Protect blocks it

Opening the APK on the phone usually ends in "App blocked to protect your device". Google stops any app from outside
the Play Store that can ask to read notifications, because scams use that to steal one-time codes. Hop can't show your
notifications without it. Installing from a computer normally avoids the block with Play Protect still on.

## Copying from phone to Mac

Android lets an app read the clipboard only while it's on screen, so this takes a tap. Use whichever suits:

- Select text and choose **Copy to Mac** (it may be under ⋮).
- Share text to **Copy to Mac**.
- Copy as usual, then tap the **Copy to Mac** button in Quick Settings.

## If codes never reach the Mac

Android 15 and later can remove one-time codes before Hop sees them. The notification then says that sensitive
content is hidden. Android has no switch for this, but you can allow it once from the Mac:

1. Turn on USB debugging, as in **Set up**.
2. Connect the phone by cable, accept the prompt on it, and run:

   ```
   /opt/homebrew/share/android-commandlinetools/platform-tools/adb shell cmd appops set dev.hop RECEIVE_SENSITIVE_NOTIFICATIONS allow
   ```

3. Restart the phone and unlock it once. The change takes effect only then.
4. Turn USB debugging off again, and Auto Blocker back on. Repeat this if you uninstall Hop and install it again.

This lets Hop read your codes, which Android hides for a good reason. Hop sends them only to your paired Mac,
encrypted.

## Good to know

- Both devices must be on the same Wi-Fi. Guest networks often block devices from seeing each other.
- The phone's own hotspot works too, on Android 16 and later. Connect the Mac to it, and Hop finds the Mac by itself.
  Hop's own messages don't use your mobile data.
- If Touch ID can't be used, such as with the lid closed, macOS asks for your password instead.
- Hop never sends text that a password manager marks as secret.
- To see and answer phone calls on the Mac, open Hop on the phone and tap **Allow** next to **Phone calls**. Android
  describes this as making and managing phone calls. Hop uses it to tell when the phone is ringing, and when you press
  Accept or Decline on the Mac. Without it, a Samsung phone's calls don't show up on the Mac at all.
- Accepting works for normal phone calls. For calls in apps such as WhatsApp, the Mac usually offers only Decline, because
  Android doesn't let Hop open another app's call screen. If an app offers no buttons, the Mac shows a plain pop-up.
- Hop draws its pop-ups itself, because macOS puts Hop's own icon on any notification it draws. So they still appear while
  a Focus is on or you're sharing your screen. **Pause Pop-Ups** in Hop's menu stops them, and calls too.
- Every notification is also listed quietly in Notification Centre, with Hop's icon on the left and the app's on the right.
- A pop-up leaves after six seconds, unless the pointer is on it or you're typing a reply. Clicking it dismisses the
  notification on the phone too.
- The sound of a call stays on the phone, or on earbuds connected to it.
- The ✕ on a call only hides it. The phone keeps ringing.
- The Mac's music leaves the phone's notification panel after ten minutes on pause.
- If Hop goes quiet after some days, open **Settings > Battery > Background usage limits** on the phone and add it
  to **Never auto sleeping apps**.

## Your data

The phone and the Mac talk directly to each other over Wi-Fi. There is no server, and Hop contains no analytics.

- **What's stored:** the pairing key, the other device's name and the Mac's address. On the Mac they're in a file only
  your user account can read, and on the phone in the app's private storage, which isn't backed up. macOS keeps
  notifications in Notification Centre, as it does for any app.
- **What others on your Wi-Fi can see:** your Mac's name and that it runs Hop, because that's how the phone finds it.
  They can't read what's sent. Most Macs already announce their name for AirPlay. To change it, open
  **System Settings > General > About** and edit **Name**.
- **Other Apple devices:** text from the phone stays on the Mac. Hop asks macOS not to share it through Universal
  Clipboard.

## How it's protected

Pairing uses a fresh key exchange (P-256), and the six-digit code shows that nobody is in the middle. After that, every
message is encrypted (AES-256-GCM) with new keys for each connection. The Mac ignores anyone without the
pairing key, and accepts pairing only while its pairing window is open and after Touch ID or your password.

This design hasn't been reviewed by an outside expert. If you find a weakness, please open an issue.

## Working on the code

`test/run.sh` runs the phone's connection code against the Mac's.

**Never publish `android/signing.keystore`.** The first Android build creates it, and Git ignores it. Android accepts an
update only if it's signed with the same key, so anyone who has yours can make a fake update to your copy of Hop. Keep a
private backup, because without it you'd have to uninstall Hop to update it. The password in `android/build.sh` is public
and protects nothing.

macOS ties permissions to the exact build, so after rebuilding the Mac app it may ask for them again.

### Private parts of macOS

Two things use private parts of macOS, because there's no public way without a very broad permission or Apple's
approval. They also rule out the Mac App Store. If a macOS update breaks one, the rest keeps working:

- The music buttons: `MacControls.swift`
- The title of what's playing: `NowPlaying.swift`

## Licence

[MIT](LICENSE). Hop is an independent project. It isn't made or endorsed by Samsung, Google or Apple, and their names
are used only to say what it works with.
