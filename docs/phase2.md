# Phase 2: spp-daemon MVP

`daemon/` → `make daemon` → `build/spp-daemon` (Swift, IOHIDManager, no dependencies).

| file | contents |
|---|---|
| `Model.swift` | `ReportParser` (ID1/ID2 → one 6-axis frame per pair, ID3 → button events), `Config` (JSON, every key optional), `process()` (deadzone with rescale, locks, dominant axis, invert, per-axis scale, speed), button names |
| `Device.swift` | `SpaceDevice`: matches 046d:c629, **seizes** it through `IOHIDManagerOpen` (which covers current and future devices, so hot-plug works), retries every 5 s if the open fails, keeps the manager alive for the process lifetime |
| `main.swift` | `run [--debug] [--no-seize] [--config F] [--duration S]`, `replay CAPTURE.jsonl`, `selftest`, `print-config`; SIGHUP reloads the config, SIGINT/SIGTERM exit |

- Config: `~/Library/Application Support/spp/config.json` (`speed`, `deadzone`, `scale[6]`, `invert[6]`,
  `lockTranslation`, `lockRotation`, `dominant`). Axis order is tx ty tz rx ry rz in the **device frame**
  (X right, Y toward the user, Z down). Converting to the app frame is Phase 3.
- Buttons: logged as down/up with names. Mapping them to keystrokes or functions is Phase 4. Fusion registers
  for axes only (mask 0x3f00), so in Legacy mode the driver has to turn buttons into actions itself, as
  3DxWare did.
- LaunchAgent: `make install-agent` / `uninstall-agent` / `agent-log`. Label `io.github.ostryjr.spp-daemon`;
  the binary is copied to `~/Library/Application Support/spp/bin/` (ad-hoc signed), with KeepAlive,
  ProcessType Interactive, and the log at `~/Library/Logs/spp-daemon.log`.

## Results so far (2026-12-01)

- `make daemon-test`: **selftest 11/11 ok**. **Replaying the Phase 0 guided capture** through the parser and
  processing gives the right dominant axis and sign for all 12 motions (identical to `docs/device/reports.md`),
  and all 23 button presses decode to the right names.
- Live, idle, run from a CLI process: seize OK, attach OK, **0.0 % CPU, 10 MB RSS, 0.01 s CPU time in 12 s**.

## Gate 2 checklist

- [x] live motion and buttons are correct (`captures/daemon-live-20261201.log`, 923 frames; holding 5 gave "10", which confirms 1–5 held → 6–10)
- [x] the pointer doesn't move while the daemon runs (seize), confirmed by the user 2026-12-01
- [x] unplug and replug → removed/attached (a flicker while plugging in), motion flows again
- [x] runs as a LaunchAgent (installed 2026-12-01 22:12): seize OK, **no Input Monitoring prompt needed**
- [ ] after a reboot the agent starts and streams; sleep and wake survive
- [x] idle CPU 0.0 %, 10 MB RSS (both CLI and agent)
