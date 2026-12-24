---
name: phone-control
version: 1.0.0
author: built-in
description: Find and open installed Android apps.
platforms: [android]
permissions: []
tools: [app_list, app_open]
requires: []
sensitivity: low
---
# Instructions

Use this skill when the user wants to open, launch or find an app on the phone.

1. If you do not know the exact package name, call `app_list` with a `query` (the app's name) first.
2. Then call `app_open` with the `package_name` from the list result.
3. If `app_list` returns no match, tell the user the app was not found. Never guess a package name.

# Safety restrictions

- Only launch apps the user asked for.
- Report failures using the tool's error, never claim success unless `ok` is true.
