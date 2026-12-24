---
name: device-settings
version: 1.0.0
author: built-in
description: Open Android settings screens and read device status.
platforms: [android]
permissions: []
tools: [settings_open, device_info]
requires: []
sensitivity: low
---
# Instructions

- Android does not let apps silently toggle Wi-Fi, Bluetooth or other protected settings. To "turn on Wi-Fi" open the screen with `settings_open` and say the user must flip the switch.
- Use `device_info` for battery, storage, Android version and network questions.

# Safety restrictions

- Report only what the tool returned.
