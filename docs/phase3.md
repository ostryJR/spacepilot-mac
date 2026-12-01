# Phase 3: replacement 3DconnexionClient.framework

Started 2026-12-01 at the user's request, with Gate 2's reboot and sleep/wake check **deferred by the user**
(everything else in Gate 2 passed).

## Data path

```
SpacePilot Pro ─HID (seized)─▶ spp-daemon ─Unix socket, 32-byte "SPP1" msgs─▶ 3DconnexionClient.framework (in Fusion)
                                (LaunchAgent)  ~/Library/Application Support/spp/daemon.sock    └▶ '3dSR' → Fusion's message handler
```

- **Daemon** (`daemon/IPC.swift`): listens on the socket (mode 0600) and learns each client's pid with
  `LOCAL_PEERPID`. It tracks the frontmost app (NSWorkspace) and sends motion **only to the frontmost app's
  clients**. A client that loses focus mid-motion gets a zero frame. Buttons go to the frontmost client;
  the framework passes them on only if the app asked for them.
- **Framework** (`framework/client/client.c`): the reader thread connects (retrying every 2 s) and turns
  messages into a packed 48-byte `ConnexionDeviceState` (`version` 1, `client` = registered ID, `command` 3 =
  axis or 2 = buttons, `axis[6]` in the device frame, `buttons`, `time` = ms since boot). It delivers on the
  **main thread** for `InstallConnexionHandlers` (Fusion) with coalescing (only the latest motion is queued
  per client), or on the reader thread when `SetConnexionHandlers(…, true)`. Axes are masked per client mask
  bit (0x0100 << axis); buttons go only to clients with button bits in the mask or a button mask.
  Log: `~/Library/Logs/spp-framework.log` (`SPP_FW_TRACE=1` logs every delivery).
- The axis frame is passed through unchanged (X right, Y toward the user, Z down). Blender's and FreeCAD's code
  both treat the driver's axes this way, so they convert on their side.

## Tests (2026-12-01)

- `make fwtest`: the daemon's `replay-serve` plays the Phase 0 capture over a test socket into `fwtest`,
  registered like Fusion (`InstallConnexionHandlers`, mode 1, mask 0x3f00): **2,862 axis events, 0 off the main
  thread, 0 wrong client**, peaks tx +392 ty +509 tz +457 rx +461 ry −443 rz −422 (= the capture). No
  button events, as intended for this mask.
- `fwtest --buttons` (registered like Blender/FreeCAD): 2,902 axis events and 44 button events in order.
- The LaunchAgent was reinstalled with the IPC daemon (22:21); the socket is up.

## Open (needs the user)

1. `make install-framework` (sudo; replaces our Phase 1 stub in `/Library/Frameworks`).
2. Quit and restart Fusion (SpaceMouse driver = Legacy), open a design, move the puck.
3. Gate 3: orbit, pan and zoom work smoothly and survive app switching and replugging; Fusion doesn't crash.
   Then tune the directions and speed (`~/Library/Application Support/spp/config.json`, `invert` / `scale` / `speed`).

Unknowns that could make Fusion ignore the messages: the `version` value (1) and the units of `time` (ms).
Both are logged and easy to change.

## Live in Fusion (2026-12-01 22:31) ✅ motion works

After `make install-framework` and a Fusion restart (Legacy), the log shows `LOADED` → `InstallConnexionHandlers` →
`RegisterConnexionClient(… "Autodesk Fusion", mode 1, mask 0x3f00)` → `connected to spp-daemon`; daemon:
`client connected: Fusion`, `focus → client Fusion`. **The user confirms the view moves in Fusion.**
So `version` 1 and `time` in ms are accepted. Feedback: "a bit too fast", so `config.json` `speed` was set to 0.5
(reloaded via SIGHUP). Still to check for Gate 3: the direction of each axis, smoothness, app switching, replugging,
and that nothing crashes. Speed ± on the +/− buttons comes in Phase 4.

## Gate 3: PASSED (user, 2026-12-01)

User: "speed is good now, directions feel fine, go onto next phase". Orbit, pan and zoom work in Fusion
(Legacy) at `speed` 0.5 with no axis inversions needed. App switching, replugging and smoothness weren't explicitly
re-tested by the user. They're covered by design (frontmost-only routing with a zero frame on focus loss,
IOHIDManager hot-plug, framework reconnect) and stay on the watch list.
