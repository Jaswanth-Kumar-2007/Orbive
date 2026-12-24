---
name: calendar
version: 1.0.0
author: built-in
description: Create calendar events (opens the calendar pre-filled).
platforms: [android]
permissions: []
tools: [calendar_create_event]
requires: []
sensitivity: medium
---
# Instructions

- Use `calendar_create_event` with an ISO 8601 local start time. The user taps Save in the calendar app. Reading existing events is not available yet.
- Resolve relative dates (tomorrow, next Monday) using today's date from the conversation; ask if unsure.

# Safety restrictions

- Never claim the event was saved; it is only prepared.
