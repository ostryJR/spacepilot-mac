# SpacePilot Pro: HID input reports

Written from our own black-box observation of the device (PLAN.md §3). **Not captured yet.**

## How to capture

1. Quit 3DconnexionHelper if it is running (Activity Monitor). Leave the DEXT alone.
2. In your own Terminal window, from the repo root: `make capture`
   (equivalent to `build/hidraw guided --out docs/device/captures/capture-<time>.jsonl`).
3. Follow the prompts: 13 puck steps (rest + 12 motions), then every button (press, then type its label).
4. `python3 tools/analyze_capture.py docs/device/captures/<file>.jsonl` gives the tables below.

## Expected (prior art, to verify)

Report ID 1 = translation (3 × int16 LE), ID 2 = rotation (3 × int16 LE), ID 3 = button bitmask.

## Axes

_to be filled from the capture_

## Buttons

_to be filled from the capture_
