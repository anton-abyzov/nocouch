<p align="center">
  <img src="docs/images/icon.png" alt="NoCouch icon" width="112">
</p>

<h1 align="center">NoCouch</h1>

<p align="center">
  <strong>Your PS5. Your Mac. No couch.</strong><br>
  Stream your own PlayStation to your Mac and click every button on the controller, even L3 + R3.
</p>

<p align="center">
  <img src="docs/images/controller.png" alt="The NoCouch on-screen controller over an empty test picture. L3 is locked down and Cross is pressed." width="860">
</p>

NoCouch is a native Mac remote-play app. It is a modified version of [chiaki-ng-swift](https://github.com/chiaki-ng/chiaki-ng-swift), the chiaki-ng project's own SwiftUI app, based on its commit `a1793d9` and changed in December 2026. The streaming, video, audio, pairing and controller support come from chiaki-ng. NoCouch adds the parts that make it easy to set up and drive from a Mac.

> NoCouch is independent and unofficial. It is not affiliated with, endorsed by or supported by Sony Interactive Entertainment or the chiaki-ng project. "PlayStation", "PS5" and "DualSense" are trademarks of Sony Interactive Entertainment.

> **Early release (0.1.0).** NoCouch has had one session with a real PS5 so far: the stream, clicks, stick drags and a locked button all reached the game. If you try it, please [say how it went](https://github.com/anton-abyzov/nocouch/issues). See [what has been tested](#what-has-been-tested).

## Choose how to play

- **First connection** · [Pair your PS5 or PS4](#if-this-is-your-first-remote-play-app) on the same network. Use the eight-digit code from the console.
- **No controller nearby** · Start a stream and press **⌘⇧K** to show the clickable controller.
- **Hands-free play** · A separate agent or script can send input through [local control](docs/local-control.md). Enable it in **Settings → Controls**. The agent proposes a move. The example asks you to approve each one. NoCouch streams the game and delivers the inputs. [See the supervised player, measured results and account risks](docs/ai-player.md).

## What NoCouch adds

| You want to | chiaki-ng-swift on a Mac | NoCouch |
| --- | --- | --- |
| Click a controller button with the mouse | The on-screen controller is for iPhone and iPad only | A full controller on the stream: all 18 buttons and both sticks |
| Press L3 and R3 together | Two keys at once, or a real controller | One click on **L3+R3**, or right-click one button to lock it and click the other |
| Reach PS, Create, Options or the touchpad quickly | Stream menu or keys | Quick bar at the left edge, a **Controller** menu and shortcuts |
| Play with the keyboard | Starts in "type on console" mode, with keys spread over the keyboard | Starts in controller mode with a WASD + IJKL layout, and the on-screen controller shows each key |
| Bring over consoles from chiaki-ng | Pair again | **Import from chiaki-ng**, which only reads chiaki-ng's settings |
| Let a script or voice agent press a button | Not available | Opt-in [local control](docs/local-control.md), for your macOS user only |
| Build on a clean Mac | Stops when a pinned download is missing from the mirror | Falls back to the pinned original source and checks its hash |

Two input rules sit under all of this:

- **A short tap still counts.** Key and on-screen presses last at least 60 ms, so the console sees a quick tap.
- **Nothing stays stuck.** Every held on-screen button is let go when you hide the controller, open the menu, end the stream or leave the window (unless you turned on background input).

## Requirements

- A Mac with Apple silicon and macOS 26 or newer
- A PS5 or PS4 that you own, with Remote Play turned on
- A good network. Wired Ethernet for the console is best

To build from source you also need Xcode 27 with the macOS 27 SDK, and Homebrew.

## Install

1. Download the `.dmg` from the [latest release](https://github.com/anton-abyzov/nocouch/releases/latest).
2. Open it and drag NoCouch to Applications.
3. Open NoCouch. It is signed with an Apple Developer ID (EasyChamp, Inc.) and notarized, so macOS opens it without a security workaround.

Each release lists the SHA-256 of its download.

### Build from source

```sh
git clone --recurse-submodules https://github.com/anton-abyzov/nocouch.git
cd nocouch
make deps       # Homebrew tools and Swift packages
make release    # builds .build/NoCouch.app
ditto .build/NoCouch.app /Applications/NoCouch.app
```

The first build also compiles FFmpeg, SDL and the other pinned libraries, so it takes a while. Later builds are much faster.

Without a signing certificate your own build is signed ad hoc. It runs on the Mac that built it, but macOS may ask for Keychain and privacy access again after each rebuild. To use your own certificate, set `CHIAKI_CODE_SIGN_IDENTITY` to its name.

NoCouch installs beside chiaki-ng. It has its own bundle ID, Keychain item, data folder and `nocouch://` links, so your chiaki-ng app and its pairings stay as they are.

## Set up from scratch

### If you already use chiaki-ng

1. Open NoCouch and choose **Import from chiaki-ng**.
2. Check the list. It shows what can be imported, and why anything cannot.
3. Click **Import**.

NoCouch reads chiaki-ng's default profile and changes nothing in it. Pairing keys are never written to the log.

### If this is your first remote-play app

1. **On the console,** turn on Remote Play. On PS5: Settings → System → Remote Play → Enable Remote Play. To wake the console from the Mac, also allow it to stay connected to the internet and be turned on from the network in rest mode.
2. **In NoCouch,** add your account. **PSN account** signs you in with a phone or browser, and is needed to play away from home. **Base64 PSN ID** uses only your account ID, for play on your home network.
3. **Find your console.** Keep both devices on the same network. If the console is not listed, choose **Manual entry** and type its IP address.
4. **On the PS5,** open Settings → System → Remote Play → Link Device. On a PS4: Settings → Remote Play Connection Settings → Add Device.
5. **In NoCouch,** type the eight-digit PIN and choose **Pair console**. Use the same PlayStation account on both sides.
6. Select the console to start the stream.

A console runs one Remote Play session at a time. Close chiaki-ng or the official app before you start NoCouch.

## Use the controller

Press <kbd>⌘</kbd><kbd>⇧</kbd><kbd>K</kbd> during a stream to show or hide it, or move the pointer to the quick bar at the left edge.

| Action | How |
| --- | --- |
| Press a button | Click it. Hold the mouse button to hold it |
| Lock a button down | Right-click it. Right-click again to let go |
| Tilt a stick | Drag it |
| Leave a stick tilted | Drag with the right mouse button |
| Move or resize the controller | Drag its top bar, or click the arrows |
| Let go of everything | The open-lock button, or <kbd>⌘</kbd><kbd>⇧</kbd><kbd>0</kbd> |

### Quick actions

| Action | Shortcut |
| --- | --- |
| PS | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>P</kbd> |
| Hold PS (1.2 seconds) | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>H</kbd> |
| Create | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>C</kbd> |
| Options | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>O</kbd> |
| Touchpad click | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>Y</kbd> |
| L3 + R3 | <kbd>⌘</kbd><kbd>⇧</kbd><kbd>R</kbd> |

### Mac key layout

| Control | Key | Control | Key |
| --- | --- | --- | --- |
| Left stick | W A S D | Right stick | I J K L |
| Cross | Space | Circle | C |
| Square | R | Triangle | F |
| L1 / R1 | Q / E | L2 / R2 | U / O |
| L3 / R3 | X / M | D-pad | Arrow keys |
| Options | Return | Create | Tab |
| Touchpad click | T | PS | P |

Change any key in Settings → Controls. chiaki-ng's Standard layout is there too. DualSense, DualShock 4 and other controllers work as they do in chiaki-ng-swift.

## Persi Jarvis and scripts

Turn on Settings → Controls → **Allow local control**, then:

```sh
/Applications/NoCouch.app/Contents/Helpers/nocouchctl status
/Applications/NoCouch.app/Contents/Helpers/nocouchctl press l3 r3 --hold 200
```

Presses count only while the stream has input. A command typed in a terminal puts the terminal in front, so also turn on **Keep controllers working when NoCouch is in the background**.

A voice agent such as Persi Jarvis can run the same command when you ask it to press something. It is off by default, works only for your macOS user on this Mac, and holds a control for 5 seconds at most. The helper handles one request at a time. Screen capture and decision loops run outside NoCouch. NoCouch provides the command; it does not include a voice agent. See [docs/local-control.md](docs/local-control.md).

## What has been tested

The simulated checks were made on December 23, 2026, on one Apple silicon Mac with macOS 27.3. Until 0.1.0 the app was called Farstick, and some checks were made under that name.

**Real console sessions.** On January 1, 2027, NoCouch 0.1.0 streamed a PS5 to a MacBook Pro (M5 Max, macOS 27.3) on a home network, with a pairing imported from chiaki-ng. The on-screen controller checks below come from that session. Two further [supervised runs](docs/ai-player.md) used local control during gameplay.

**Not tested yet:** pairing a console in NoCouch itself, playing away from home, a PS4 and end-to-end input delay.

**Known problem:** the first connection failed twice with `start_failed.control_failed` and worked after NoCouch was restarted. It happened right after the console was renamed, which is the suspected cause. The app also showed a packet loss warning while a game loaded, although a ping test to the console lost nothing.

| What | How it was checked | Result |
| --- | --- | --- |
| On-screen controller, L3 + R3, locks, release rules, short taps | Simulated: automated tests, with real mouse events sent to the app's own views | Pass |
| Mac key layout, chiaki-ng import, local control | Simulated: automated tests with made-up settings files, without a console | Pass |
| Swift tests, apart from the menu-focus group | 2,012 tests | All pass |
| Menu-focus tests, inherited from chiaki-ng-swift | 251 tests | 14 fail. The same 14 fail in unmodified chiaki-ng-swift on this Mac |
| Build from a clean checkout | `make release` on a Mac | Pass |
| Install beside chiaki-ng | Real app: started from Applications and quit | Pass. chiaki-ng's app and settings file were unchanged |
| Local control off by default | Real app: `nocouchctl` run while it was open | Refused, as it should be |
| Import from chiaki-ng | Real console: a real chiaki-ng pairing for a PS5 | Pass. One console imported, and chiaki-ng's settings file was unchanged |
| Stream | Real console: PS5 on the home network | Pass after a restart. See the known problem above |
| Local control during a stream | Real console: walked, steered a car and rode a motorcycle using `nocouchctl` | Pass |
| Clicking buttons | Real console: D-pad on the PS5 home screen, Cross to start a game | Pass |
| Dragging sticks | Real console: left stick walks the character, right stick moves the camera | Pass |
| Locking a button | Real console: R2 locked with a right-click while the left stick was dragged | Pass |
| Show and hide, let go of everything | Real console: <kbd>⌘</kbd><kbd>⇧</kbd><kbd>K</kbd> and the open-lock button | Pass |
| Signature of the download | `codesign --verify --deep --strict`, `spctl` and `stapler validate` | Pass. Signed with the Developer ID of EasyChamp, Inc. and notarized by Apple |

## Limitations

- chiaki-ng-swift is a young beta that changes often, and NoCouch inherits its open issues.
- With one pointer you can click one thing at a time. Lock buttons for chords, or use keys or a real controller for fast action.
- Import covers chiaki-ng's default profile, not its other profiles, login passcodes or settings. Playing away from home needs a PlayStation sign-in.
- While another app is in front, keyboard and mouse do not reach the stream.
- Some games and scenes block Remote Play. NoCouch does not work around that.
- Apple silicon only. The iPhone and iPad code from upstream is still in the repository, but NoCouch does not build or test it.

## Development

```sh
make run          # debug build with its own identity, "NoCouch Debug"
make test-swift   # Swift tests
make test-core    # native core tests
make lint         # formatting, documentation and strings
```

Swift modules keep their `Chiaki*` names, so changes from upstream merge cleanly.

## Credits and license

NoCouch stands on the work of others:

- [chiaki-ng](https://github.com/streetpea/chiaki-ng), [chiaki-ng-swift](https://github.com/chiaki-ng/chiaki-ng-swift) and [chiaki-ng-core](https://github.com/chiaki-ng/chiaki-ng-core), by Street Pea and the [chiaki-ng contributors](Assets/Licenses/Attributions/chiaki-ng-CONTRIBUTORS.txt)
- [Chiaki](https://git.sr.ht/~thestr4ng3r/chiaki), by Florian Märkl
- The projects that chiaki-ng-swift thanks: [Pylux](https://github.com/ForWard-Technologies-LLC/Pylux), [Cloudpad](https://github.com/Chazq2023/CloudPad-Android), [DS5Dongle](https://github.com/awalol/DS5Dongle), [DS5Bridge](https://github.com/SundayMoments/DS5_Bridge) and [Zacksly](https://zacksly.itch.io/ps5-button-icons-and-controls)

NoCouch is licensed under the GNU Affero General Public License, version 3 or later, with the OpenSSL permission that chiaki-ng grants. See [LICENSE](LICENSE). The app-store permission in that file belongs to the chiaki-ng maintainers and does not cover NoCouch. Other notices are in [Assets/Licenses](Assets/Licenses).

Please report NoCouch problems here, not to chiaki-ng.
