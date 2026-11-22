# Integration of the three widget/theme lanes — what actually runs

The three fixes were built on `2e66ad3` in parallel and each one was green on its own. They all
touch the Home Screen tile, so landing them one after another would have produced a tile that
is either geometrically stable *or* starts without opening the app *or* paints pills by role,
but not all three. This branch (`qa/integration-t_6be74bbe`) merges them and settles the three
places where their designs met.

## 1. The tile keeps one frame; the start pill runs the background intent

`fix/widget-frame-t_43482a0e` made the *whole starting card* the start affordance (a
`WidgetAction`), which was correct while starting meant "open the app". `fix/night-start-t_9a6a05b8`
made starting possible without a scene (`StartWidgetRecordingIntent`, `openAppWhenRun = false`,
`LiveActivityIntent`), and put that button on the pill.

The merged card:

| Phone / snapshot | The pill | The rest of the card |
|---|---|---|
| can start in place (iOS 18+, microphone granted, Live Activities on) | `Start` / `Start now` → `StartWidgetRecordingIntent` | `widgetURL(sleepURL)` → opens the app |
| cannot start in place, or the night is in recovery | `Open app` | `WidgetAction` → opens the app |
| night running | `Stop` → `StopRecordingIntent(sessionID:)` | the 44 pt action row is the only stop target; the open link is a sibling |

Availability is asked once, `WidgetCopy.startAvailability(supportsBackground:)`, so the tile
never promises a start it cannot keep. The five boxes are still `WidgetFrame`'s; the button only
changes *what a tap on one box does*.

## 2. One paint per pill, and the frame does not pick it

`SleepTimeWidgetView.pill(_:spec:)` now asks `PillResolver` for the paint and draws
`paint.fill` / `paint.ink` / `paint.border`. Measured on the widget's own surface:

| role | fill | ink | ratio (std / Increase Contrast) |
|---|---|---|---|
| `Start` | cream 10 % over `night.700` (`#453471`) | `#FFFAEC` | 10.17 / 10.17 |
| `Stop` | solid `#F27A6D` | `#0B0D26` | 7.07 / 7.07 |
| `Open` | none | `#C5BCC6` (cream 72 %) | 7.65 / 7.65 |

`.accented` and `.vibrant` return no custom fill or ink at all (the system owns both), and the
moon carries `.widgetAccentedRenderingMode(.accented)` so a tinted Home Screen does not collapse
it into the plate. `verify-widget-frame.swift` now also fails if the tile picks a colour itself
(`WidgetTheme.nightInk`, `WidgetTheme.cream.opacity(0.10)`), which is exactly what the pre-merge
card did.

## 3. Two scheduled moments, no reloads

`WidgetCopy.entryDates` keeps both of the lane's entries for a running night — the 30-minute
heartbeat flip (`fix/widget-frame-t_43482a0e`) and the bounded night's deadline
(`fix/night-start-t_9a6a05b8`) — and `WidgetPublish.requiresReload` still ignores
`lastHeartbeatAt` and `recordingDeadline`, because neither changes what the tile draws until the
scheduled entry arrives.

## Superseded wording

- ~~"tap target: whole card = start"~~ — the starting card's pill starts the night; the card
  around it opens the app (§1 above).
- ~~"Headless start … the widget tap still opens the app … the idle pill reads `Open & start`"~~ —
  `StartWidgetRecordingIntent` landed in `fix/night-start-t_9a6a05b8`; the pill reads `Start`.
