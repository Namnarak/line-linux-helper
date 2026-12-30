---
title: Lock the LINE sign-in window size in the shadow helper so KWin cannot tile it
author: Namnarak
date: 2026-12-30
branch: main
cost: { minutes: 30, tokens: 91777 }
id: l-757ca9a7
scope: repo
status: active
src: agent
---

## Decided
The shadow helper sets min=max size hints (604x416) on the window named "LINE" at that size. LINE's sign-in window arrives without them, so KWin offers resize, maximize and edge tiling.

## Tried and ruled out
A KWin window rule: it can only match class and title, which the main window is likely to share.

## Watch out
The size is matched at 100% Wine DPI only. `line-linux launch` does not run ensure_runner, so changing LINE_HELPER_RUNNER_DIR alone does not switch the Wine runtime; the link under runners/ decides.
