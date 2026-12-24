# Musyca on an iPhone

Apple only lets an iPhone run apps that are signed. Musyca isn't in the App Store, so you sign it with
your own Apple ID. It takes a computer and about ten minutes the first time.

You need an iPhone with iOS 26.1 or later, and a Mac or a Windows computer.

## With a sideloading app

[AltStore](https://altstore.io) and [Sideloadly](https://sideloadly.io) sign an app with your Apple ID and
put it on your phone. Both are made by other people, and both ask for your Apple ID, so read what they do
with it first. Many people make a second Apple ID for this.

1. Download `Musyca-iphone.ipa` from the [releases](https://github.com/lucaperullo/musyca/releases).
2. Open it with the app you chose, with your iPhone connected, and follow its steps.
3. On the iPhone, open **Settings → General → VPN & Device Management**, choose your Apple ID and trust it.
4. If iOS asks for Developer Mode, turn it on in **Settings → Privacy & Security**.

### New versions

With AltStore or [SideStore](https://sidestore.io) on your iPhone, open Musyca's **Settings → About** and tap
**Add** beside "Updates through AltStore". From then on AltStore tells you about every new version, and one tap
installs it. You can also add this address under **Sources** yourself:

    https://lucaperullo.github.io/musyca/altstore.json

Without them, Musyca still tells you about a new version. Install its file the way you did the first time. Your
library stays.

## With Xcode

1. Follow "Build it" in the [README](../README.md) for the `iphone` folder and open `Musyca.xcodeproj`.
2. In **Signing & Capabilities**, choose your own team and change the bundle identifier to one of yours.
3. Choose your iPhone at the top and press Run.

## How long it lasts

With a free Apple ID the signature ends after seven days. Musyca then stays on the phone but won't open
until you install it again the same way. Your library stays. With a paid developer account it lasts a year.
