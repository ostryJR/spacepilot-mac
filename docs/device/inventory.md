# Device inventory 046d:c629
captured 2026-12-01T00:00:29 by tools/inventory.py

- system_profiler (SPUSBHostDataType): 1 matching entry → `system_profiler.json`
  - path: SPUSBHostDataType › USB 3.1 Bus › SpacePilot PRO
- IORegistry: 1 IOUSBHostDevice node(s) → `ioreg-service-subtree.txt`
  - objects under the device (interfaces / drivers / HID services):
    - AppleUSBHostCompositeDevice <AppleUSBHostCompositeDevice>
    - Google Chrome <AppleUSBHostDeviceUserClient>
    - Spotify <AppleUSBHostDeviceUserClient>
    - SpacePilot PRO LCM  <IOUSBHostInterface>
    - SpacePilot PRO 3Dmouse  <IOUSBHostInterface>
    - AppleUserUSBHostHIDDevice <AppleUserHIDDevice>
    - IOHIDInterface <IOHIDInterface>
    - AppleUserHIDEventDriver <AppleUserHIDEventService>
    - IOHIDEventServiceUserClient <IOHIDEventServiceUserClient>
    - IOHIDLibUserClient <IOHIDLibUserClient>
- HID report descriptor 0: 226 bytes, AppleUserUSBHostHIDDevice <AppleUserHIDDevice> usage 0x1:0x8 → `report-descriptor-0.txt`
- usbdesc: → `usb-descriptors.txt`

```
Device 046d:c629  "3Dconnexion " / "SpacePilot PRO "
speed: high-speed (480 Mb/s)
bus power available: 500 mA
device qualifier (other speed): bcdUSB=2.00 class 0x00 maxPacket0=64 configurations=1
other-speed configuration (57 bytes), endpoints as they would be at full speed:
INTERFACE 0 class 0xff, 2 endpoint(s)
ENDPOINT 0x81 IN  type 3 maxPacket=2 interval=8
ENDPOINT 0x02 OUT type 2 maxPacket=64 interval=1
INTERFACE 1 class 0x03, 1 endpoint(s)
ENDPOINT 0x83 IN  type 3 maxPacket=7 interval=8
parent 1: AppleT8122USBXHCI <AppleT8122USBXHCI>
parent 2: Root <IORegistryEntry>
CONFIG value=1 interfaces=2 attributes=0x80 (bus-powered) maxPower=300 mA "SpacePilot PRO Mar  5 2009 16:16:11"
INTERFACE 0 alt 0: 2 endpoint(s), class 0xff (Vendor-specific) subclass 0x00 protocol 0x00 "SpacePilot PRO LCM "
ENDPOINT 0x81 IN  interrupt maxPacket=2 interval=7
ENDPOINT 0x02 OUT bulk      maxPacket=512 interval=1
INTERFACE 1 alt 0: 1 endpoint(s), class 0x03 (HID) subclass 0x00 protocol 0x00 "SpacePilot PRO 3Dmouse "
HID bcdHID=1.11 country=0 descriptors=1: type 0x22 (report) 226 bytes;
ENDPOINT 0x83 IN  interrupt maxPacket=7 interval=7
```

- hidraw: → `hid-devices.txt`
