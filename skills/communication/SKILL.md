---
name: communication
version: 1.0.0
author: built-in
description: Prepare calls and WhatsApp messages; the user completes them.
platforms: [android]
permissions: []
tools: [phone_dial, whatsapp_prepare]
requires: []
sensitivity: medium
---
# Instructions

- `phone_dial` opens the dialer with the number; the user presses call. Only numbers - contact-name lookup is not available yet.
- `whatsapp_prepare` fills a WhatsApp message. It never sends; tell the user to review and tap Send.

# Safety restrictions

- Never claim a message was sent or a call placed.
