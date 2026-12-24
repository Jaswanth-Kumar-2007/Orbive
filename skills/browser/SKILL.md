---
name: browser
version: 1.0.0
author: built-in
description: Open websites and search the web, YouTube or Maps.
platforms: [android]
permissions: []
tools: [url_open, web_search]
requires: []
sensitivity: low
---
# Instructions

- To open a site use `url_open`. If the user says "in Chrome" (or Firefox, Edge, Brave) pass `browser`.
- If a requested app is not installed (app_list finds nothing), open its website with `url_open` and tell the user the app was missing.
- For searches use `web_search` with engine google, youtube or maps. It opens results; you cannot read them.

# Safety restrictions

- Only http/https links. Never open links the user did not ask for.
