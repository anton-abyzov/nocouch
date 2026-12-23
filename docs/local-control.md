# Local control

Local control lets a program on your Mac press controller buttons in the stream that Farstick is playing. It is made for your own use: a script in your shell, or an assistant such as Persi Jarvis that hears "press L3 and R3" and does it once.

It does not automate gameplay. One request is one short press or one short stick push. There are no loops, macros, recordings, timing tricks or screen reading, and there is no way to queue presses for later.

## Turn it on

1. Open Settings > Controls in Farstick.
2. Turn on **Allow local control**. It is off by default.

Turning it off closes the socket and lets go of everything local control was holding.

The command is inside the app. To call it by its short name, link it into a folder on your `PATH`:

```sh
ln -s /Applications/Farstick.app/Contents/Helpers/farstickctl ~/bin/farstickctl
```

## Commands

```sh
farstickctl status                     # is a stream playing, and does it take input now
farstickctl press cross                # one press
farstickctl press l3 r3 --hold 200     # both sticks clicked together for 200 ms
farstickctl stick left 0 1 --hold 300  # left stick up for 300 ms
farstickctl release                    # let go of everything local control holds
farstickctl --help
```

Controls: `cross circle square triangle up down left right l1 l2 l3 r1 r2 r3 options create ps touchpad`.

Stick axes go from -1 to 1. X 1 is right and Y 1 is up. A push past the stick's round edge, such as `1 1`, is shortened to the edge.

The command returns when the hold is over, so two commands in a row are two presses. If you stop the command, the controls are let go at once.

Add `--json` to get the answer as one line of JSON. Use `--socket PATH` when the app was started with its own data folder.

| Exit code | Meaning |
| --- | --- |
| 0 | Done |
| 1 | Refused, or let go before the hold ended |
| 2 | Wrong usage, including a value outside its limits |
| 3 | Farstick could not be reached: it is not running, local control is off, or another copy of the app has the socket |

## Limits

| Limit | Value |
| --- | --- |
| Hold | 40 to 5000 ms, 120 ms when not given |
| Controls in one press | 6 |
| Connections at once | 4 |
| Requests at once on one connection | 1 |
| Time to send a request | 5 seconds, then the connection is closed |
| Line length | 4096 bytes |

## When a press is refused

Presses are never saved for later. They are refused, with a reason, when:

- local control is off;
- no stream is playing;
- the stream is reconnecting to the console;
- the stream is not taking input, because its menu or a panel is open or because Farstick is not the app in front.

The last case matters in a terminal: typing the command puts the terminal in front. To use local control while another app is in front, also turn on **Keep controllers working when Farstick is in the background** in Settings > Controls.

A press that is already held is let go, and its command exits with 1, when the stream loses input, loses its connection or ends, when another client sends `release`, or when the setting is turned off.

## Safety

- Only processes that run as your macOS user can connect. The socket is a file only you can open (mode 0600, in a folder of mode 0700), and Farstick checks the user of every connection.
- Local control does not listen on the network.
- Any program that runs as your user can press buttons while the setting is on. This includes buttons that buy, delete or send something on the console. Turn it off when you do not use it.
- While a client is pressing something, the stream shows a badge that names the controls.
- The protocol cannot read the picture, the sound, your account or your pairing.

## Calling it from an agent

An agent such as Persi Jarvis should call the command once for each thing the person asks for:

```sh
farstickctl status --json
farstickctl press l3 r3 --json
```

```json
{"ok":true,"status":{"acceptsInput":true,"held":[],"streaming":true},"version":1}
{"ok":true,"version":1}
```

A refusal has a stable code and a sentence the agent can say aloud:

```json
{"error":{"code":"no_stream","reason":"No stream is playing."},"ok":false,"version":1}
```

The codes are `malformed`, `unsupported_version`, `invalid_request`, `turned_off`, `no_stream`, `input_paused`, `interrupted` and `busy`. The command adds `not_reachable` and `usage`.

Do not retry in a loop when a press is refused. Tell the person the reason.

## Protocol

`farstickctl` is a thin client. A program can also talk to the socket itself, at `~/Library/Application Support/io.github.anton-abyzov.farstick/control/socket`. Requests and answers are single lines of JSON that end with a newline:

```json
{"version":1,"type":"status"}
{"version":1,"type":"press","controls":["l3","r3"],"holdMilliseconds":200}
{"version":1,"type":"stick","side":"left","x":0,"y":1,"holdMilliseconds":300}
{"version":1,"type":"release"}
```

`holdMilliseconds` may be left out. The answer comes when the action is over. Keep the connection open until then, in both directions: closing it lets go of the controls. Sending a second request before the answer also ends the connection.

macOS limits a socket's path to 103 bytes. If your home folder's path is so long that the socket does not fit, local control does not start and the app's log says so.
