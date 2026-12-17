# SDL3 DualSense extension

This is a project-local modification of SDL 3.4.16, not an upstream SDL feature. SDL retains its original zlib licence and copyright notices. SDL.cmake pins the release archive and hash; ApplySDL.cmake applies the reviewed patch or verifies that it is already present. A changed upstream integration point fails configuration.

The PS5 HIDAPI driver recognizes an application-specific eight-byte CNH1 command. Operation zero probes without writing to hardware, one enables experimental waveform output, and two disables it and expires pending waveform requests. Only PlayStation controllers 054c:0ce6 and 054c:0df2 over Bluetooth pass this gate. Regular applications and controllers retain the ordinary effect path unless explicitly enabled.

Operation one is idempotent: enabling an already enabled controller succeeds without another write, so a stream that regains focus keeps its Bluetooth route. The neutral effect that enters waveform mode is queued before the mode is set, so it is not subject to the waveform queue limit.

The extension accepts 78-byte report 0x31 carrying two sub-packets: 0x11 (header 0x91, length 6, flags 0x7e, four start-threshold bytes and a counter) and 0x12 (header 0x92, length in bytes, at most 62 bytes, 31 stereo frames). The driver owns the shared four-bit sequence, the counter and the CRC. While enabled, ordinary state effects preserve native haptic selection and zero motor amplitudes. Both packet types use SDL's existing HID worker and device lifetime lock; no second raw-HID writer opens the controller.

Waveform submissions are paced by the controller's own input reports. Each Bluetooth 0x31 input report grants one send credit, capped at two, and each accepted waveform report spends one. Byte 65 of that input report is the controller's buffered haptic audio in milliseconds; submissions are refused while it exceeds 40. They are also refused when two device requests are outstanding, expire after 40 ms in the worker, are never coalesced as motor state and skip the worker's 10 ms fairness delay. Ordinary native-mode effects are capped at four. Already executing writes cannot be revoked.

No other library or service dependency is linked. The bridge converts little-endian signed 16-bit feedback at 3 kHz with bounded gain into signed eight-bit stereo frames, keeps at most 96 frames and discards a remainder older than 30 ms, so a slow link drops audio rather than accumulating latency. Adaptive trigger effects use SDL's existing 47-byte PS5 effect format.

Chiaki's PS5 session negotiation enables DualSense when an extended-feedback preference is enabled. Its haptic sink accumulates at most 512 bytes, drops malformed or stale data, and exposes 256-byte blocks plus latest trigger state to the bounded input poll. There is no per-packet dispatch to TCA or an unbounded main-queue callback chain. Console intensity settings and controller preferences scale feedback. Stop, focus loss and switching devices disable waveform mode and neutralize effects. Preferences remain off by default; unsupported waveform activation leaves standard rumble active.

Controls configuration remains payload version 1. These are additive optional fields: nativeHapticsEnabled, hapticStrength and adaptiveTriggersEnabled. Legacy documents decode them as false, 0.7 and false without rewriting saved mappings. Numeric validation still runs before persistence and stream activation.

## Verification boundary

Native tests cover PCM signs and gain, packet offsets, trigger ordering, unsupported-device rejection, fragmented input, bounded overflow, expiry, cancellation and intensity routing. Swift tests cover preference decoding and round trips. Building and static analysis validate integration with the pinned SDL driver. Queue acceptance is not a HID-write acknowledgement, and neither proves actuator response. SDL's inherited worker does not return individual HID-write results to the app. Probe measurements on one Bluetooth DualSense with the controller resting and macOS outside Game Mode showed that the link carried about one 78-byte output report per 15 ms input interval, so this format reaches about 0.69 of real time there. With Chiaki-ng full screen in Game Mode the interval drops to 7.5 ms and the same reports reach about 1.36 times real time; on that link the user judged the feel close to the wired route. Simultaneous effects and physical latency remain unverified; the GUI labels native output experimental.

To validate on hardware, select the intended DualSense, connect it over Bluetooth, enable native haptics under Controls / Controllers / Haptics, save and start a new PS5 stream. Check waveform feedback, intensity/off settings, triggers, focus loss, disconnection and reconnection. Over USB the app does not use this patch for haptics: it plays the waveform through the controller's USB audio channels (`lib/bridge/haptic_audio.c`), and this patch only carries adaptive triggers and standard effects there.

# SDL3 rumble restart on iOS

`sdl3-mfi-rumble-restart.patch` is a project-local change to SDL 3.4.16's Apple controller driver, applied the same way as the DualSense extension. SDL plays rumble on iOS through a Core Haptics engine per handle, made the first time a controller rumbles. iOS stops those engines when the app leaves the foreground or its audio session changes, and SDL's stopped handler dropped the engine, so every later rumble failed until the controller reconnected. Opening a controller already silences it, so the engines are made before a stream starts and the stream's audio session could stop them, leaving an Xbox controller with no rumble for the whole stream.

With the patch the stopped handler keeps the engine and marks it stopped, and the next non-zero rumble starts it again before playing. Starting blocks the input thread and fails while the app is in the background, so after a failed start the motor waits a second before trying again. A reset clears the player and restarts the engine, as before. Rumble to zero on a stopped engine succeeds without starting it.

# WebRTC dependency patches

Party voice connects to a voice bridge and to other members through libdatachannel 0.24.6, which uses libjuice 1.7.4 for ICE. Two project-local patches change these libraries; neither is an upstream feature, and both libraries keep their Mozilla Public License 2.0 and copyright notices. `Tools/Dependencies/build.py` applies them to the pinned release archives right after extracting them. It skips a patch that is already present and stops with an error when one no longer applies, so a changed upstream integration point fails the dependency build instead of producing an unpatched library. Each patch's SHA-256 is part of the dependency cache key, so changing a patch rebuilds the cache; the build records the patch digests in the library's `share/licenses/<name>/SOURCE.txt` and in `build-manifest.json`.

## libjuice-goog-network-info.patch

`stun_write` adds a GOOG-NETWORK-INFO attribute (type 0xC057) to every STUN binding request that carries a PRIORITY attribute, which means every ICE connectivity check. Its four-byte value is network id 1 and network cost 0. The attribute is written before MESSAGE-INTEGRITY and FINGERPRINT, so both cover it.

The voice bridge ignores connectivity checks without GOOG-NETWORK-INFO, so without the patch ICE with the bridge never succeeds and party voice cannot connect. The attribute is in the comprehension-optional range, so ICE agents that do not know it ignore it; members connected directly accept checks with it.

Scope: every ICE agent libjuice runs in the process. Responses, indications and TURN requests carry no PRIORITY and are unchanged. libjuice is linked only through libdatachannel, whose only user is the core's WebRTC provider (`lib/libchiaki/src/platform/webrtc/libdatachannel.cpp`), so in chiaki-ng only party voice and its loopback tests send it.

## libdatachannel-sha1-dtls-signatures.patch

The patch adds an opt-in `rtc::Configuration::allowSha1DtlsSignatures`, off by default. When a connection sets it, its DTLS transport makes two changes to that connection's OpenSSL session before the handshake starts, and logs "Accepting SHA-1 DTLS signatures" at debug level:
- It installs a security callback that allows SHA-1 in signature-algorithm checks and passes every other check to the callback the session had before.
- It sets the signature algorithms it offers and accepts to ECDSA with SHA-256, SHA-384 and SHA-512, RSA-PSS with SHA-256 and SHA-384, RSA PKCS#1 with SHA-256, SHA-384 and SHA-512, and last RSA PKCS#1 with SHA-1.

The security level, protocol versions, cipher list and key-size checks stay as libdatachannel and OpenSSL set them. Connections that leave the field off are unchanged. The field exists only with the OpenSSL backend, which chiaki-ng builds.

The voice bridge signs its DTLS 1.2 key exchange with RSA and SHA-1 whatever the client offers. OpenSSL 3 rejects SHA-1 signatures at its default security level, so without the setting the DTLS handshake with the bridge fails and party voice has no audio or data channels. The modern algorithms stay first, so a peer that can sign with SHA-256 or better still does. The peer's certificate is still checked against the fingerprint in its session description.

Scope: one connection at a time. The core exposes the setting as `PeerConnectionProfile::accept_sha1_signatures`, and the party voice visit sets it only for its connection to the voice bridge. Direct connections to other members, and every other connection, leave it off. The core checks at configure time that libdatachannel has the field. Without it, the core builds without peer connections, and so without party voice.

The core's WebRTC tests cover it:
- two of our connections still connect when only one of them sets it, and only that one changes its DTLS setup;
- a DTLS peer with an RSA certificate that signs only with SHA-1 fails the handshake without the setting and completes it with it.
