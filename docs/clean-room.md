# Clean-room rules

spacepilot-mac is written without any 3Dconnexion code. These rules apply to every contribution.

1. **No decompiling, disassembling or patching of 3Dconnexion binaries** (driver, DEXT, helper, frameworks,
   installers): no Ghidra or IDA, no `otool -tv` or `class-dump` on them, no hex-editing. Reading their metadata
   (code signatures, `otool -L`, exported symbol names) and text resources is fine.
2. **No 3Dconnexion SDK headers, sample code or files** in this repo. The public client API
   (`3DconnexionClient.framework`) is declared from scratch, using publicly documented behaviour and open-source
   client code as the reference for names, signatures and struct layouts: Blender's `GHOST_NDOFManagerCocoa.mm`
   (GPL-2.0-or-later) and FreeCAD's `GuiNativeEventMac.*` (LGPL-2.0-or-later). spacenav-plus is not used, because it
   ships 3Dconnexion's own SDK files.
3. **Allowed sources of information:**
   - open-source projects, respecting their licences;
   - public 3Dconnexion documentation;
   - black-box observation of our own device: USB descriptors, the HID report descriptor, live HID reports, and USB
     traffic captures of the device talking to the official driver. (Under EU law, a lawful user may observe, study and
     test a program's behaviour.) The findings are written up in `docs/protocol.md` and `docs/device/reports.md`.
4. **Licence:** GPL-3.0-or-later (`LICENSE`), compatible with the GPL code used as an API reference.

The driver never requires disabling System Integrity Protection or lowering system security.
