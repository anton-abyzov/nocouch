# How an agent played through NoCouch

The buggy sank. A moment later, the game displayed **Heat cleared**. The agent had escaped a pursuit and lost its vehicle. That distinction matters when you tell an agent what counts as success.

NoCouch streamed Grand Theft Auto VI from a PS5 to a Mac. A separate player looked at the window and sent short controller movements through [local control](local-control.md). A person supervised the session and helped choose objectives and interpret ambiguous screens.

> **Account risk.** To play you need your own PS5 and your own copy of the game. This project is independent and is not affiliated with Sony or Rockstar. [PlayStation Terms of Service, US, section 10.7](https://www.playstation.com/en-us/legal/terms-of-service/) (last revised April 2026) bars “automated methods, such as bots or scripts to interact with Content”. Anyone running automation does so at their own account’s risk. Single-player use and supervision do not remove that restriction. The offline check below never connects to a console.

## Try the loop offline

From the repository root, with Python 3.9 or newer, run

```sh
python3 examples/ai-player/player.py
```

Expected output is `Offline check passed. Walk blocked, try leftStep next time.` The check uses fake observations, a scripted decision and a fake controller. It verifies the exact stick command and reads the correction back from a temporary file. It also checks unavailable input, existing holds and invalid stick values. It needs no game, model, credentials or capture permission.

## From a picture to a move

1. Capture the stream window. The session player used smaller frames for routine checks and cropped the compass, map and altitude display for steering.
2. Classify the situation. A left-stick movement can mean walking, steering or drifting under a parachute. The supervisor checked transitions such as getting into a vehicle. An uncertain screen calls for a stop.
3. Pick a named move. We opened the game’s pause menu, went to **Settings → Controls**, read the diagrams for walking, aiming, melee, vehicles and aircraft, then tried short inputs. The diagrams supplied the bindings. Watching the next picture supplied the timing and corrections.
4. Send the move. For example, `walk` became `nocouchctl stick left 0 0.64 --hold 850`. Positive Y pushes up. A successful command only tells you the helper finished its hold.
5. Compare the next picture with the goal. Did the character move past the obstacle? A moving camera alone can fool a pixel comparison. During driving we also checked whether the route moved on the minimap.
6. Save the mistake and a different next move. At a pickup truck, Triangle opened the tailgate. Approaching the front door worked. On the next attempt the player could read that lesson before acting.

The recording setup could hold throttle while making steering corrections. The [small example](../examples/ai-player/player.py) deliberately handles one stick movement per invocation. Its [moves](../examples/ai-player/controls.json) and [starting lessons](../examples/ai-player/lessons.json) are excerpts from the runs. Some lessons describe actions outside the example’s move list.

## Connect your own agent

Use a trusted local executable that reads one JSON request from standard input and writes one JSON object to standard output. The script starts it separately for each phase. Keep diagnostics on standard error. The executable gets temporary PNG paths and can read anything visible in that window. Keep private screens out of view and check your agent’s data handling before use.

| Phase | What your agent receives | Example reply |
| --- | --- | --- |
| `choose` | `before` path, `controls` grouped by context, `lessons` and recent `history` | `{"context":"foot","move":"walk"}` |
| `compare` | `before` and `after` paths, `context` and `move` | `{"outcome":"blocked","next":"leftStep"}` |

For `choose`, inspect the image and select a move from `foot`, `vehicle` or `parachute`. Return `{"context":"stop"}` on menus, prompts, cutscenes, uncertain states or any screen outside single-player gameplay. For `compare`, return `{"outcome":"success"}` only if the intended movement happened. Otherwise use `blocked`, `unexpected` or `uncertain` and a `next` move in the same context or `stop`. The agent must read the paths during each call. The example removes its temporary images on normal exit and keeps up to 20 corrections in `~/.nocouch-example/history.json`. Move that file aside before switching games.

### Live mode on a Mac

Review the account risk above. Use only supervised single-player gameplay. Stay out of online play, purchases, messaging and save dialogs. The example has no independent menu detector. Never approve an input if the scene has changed or another person is playing.

1. Start your paired stream in NoCouch. In **Settings → Controls**, enable **Allow local control** and **Keep controllers working when NoCouch is in the background**. Check `/Applications/NoCouch.app/Contents/Helpers/nocouchctl status`. The session used NoCouch 0.1.0.
2. Window capture needs macOS Screen Recording permission for the terminal. Live mode needs the Swift command-line tools to check the NoCouch bundle identifier before capture and again after approval. List its visible windows by number, width and height. Match the stream window, especially if Settings is open.

```sh
python3 examples/ai-player/player.py --windows
```

3. Substitute that number and your executable’s path in this command.

```sh
python3 examples/ai-player/player.py --live WINDOW_ID --agent /path/to/your-agent
```

4. Check the proposed context and movement against the live picture. Type `yes` in an interactive terminal to authorize one push. The decision expires 15 seconds after capture, including the time your agent spends choosing. The script checks input availability and existing local holds, sends the stick command, waits for the hold to finish and allows 250 ms for the picture to settle. That wait is a setting, not a latency measurement. A refusal ends the step without retrying. Reassess before invoking again. Disable local control when finished.

## Results and limits

On January 1, 2027, we used one M5 Max MacBook Pro and one PS5 on a home network. These medians come from the supervised session player’s local action logs. They do not benchmark the example above or measure console input delay.

| Median | Run 1, 534 timed samples | Run 2, 557 timed samples |
| --- | ---: | ---: |
| Gap between consecutive action dispatches, including supervision and planning | 3.84 s | 2.08 s |
| Completed frame to local command launch | 187 ms | 216 ms |
| Completed frame to feedback log, including hold, settling and comparison | 1.71 s | 1.22 s |

Allow roughly **2 to 4 seconds per decision** as a description of the observed overall cadence. Some gaps were much longer. Run 2 included 160 automatic flight adjustments with a median spacing of 0.67 s. Excluding those adjustments, the gap was **4.21 s**. Collapsing consecutive identical controls in the same context instead gave **3.51 s** across 425 decisions. The overall improvement does not establish faster ground navigation.

- **Run 1** included walking, driving and losing a wanted level on foot. The airport approach ended in arrest. The player failed to find a motorcycle.
- **Run 2** included renting and riding a Sanchez, flying a seaplane, opening a parachute and steering it. The delivery mission failed three times. The bailout ended the mission before landing. The player reached the stunt venue but never started the timed challenge. Three ride requests failed before the planned robbery. The river escape was a separate event.

The agent misread the altitude unit as a digit. We added a check for abrupt jumps in the reading. Other checks used the same scenes they were tuned on. A successful replay does not establish reliable obstacle detection in a new location.

## Others have done this

Earlier demonstrations reported to us include Chiaki with Claude playing FIFA on October 30, 2026, and GTA VI on PS5 on November 19, 2026. We could not independently verify those dates. For related public implementations, see [PS5 Agent Remote](https://github.com/Jeff-Kazzee/ps5-agent-remote) and [GTA Player](https://github.com/FTPAiYT/gta-player).
