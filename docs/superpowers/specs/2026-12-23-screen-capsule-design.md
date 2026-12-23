# Capsule for displays without a notch, two lanes for every display

Approved 2026-12-23.

## Problem

On a display without a notch Brow draws a fake one: 185 pt wide whatever is in
it, usually a single glyph. When the menu bar is hidden or lives on another
display, "Match menubar height" gives a height of 0 and nothing shows at all.
The opened panel keeps an empty 185 pt gap for a camera that is not there.

On every display the closed pill shows one thing. A running session hides the
song for as long as it runs, and a session counts as running from the moment it
is opened, before anything was asked.

## Behaviour

**Style is chosen per screen.** Notch: hugs the cutout, as before. No notch: a
capsule that floats just below the screen edge and is as wide as its content.
Moving a window between screens or using both at once needs no setting.

**What the capsule shows**

| State | Content |
|---|---|
| Nothing going on | three small grey bars |
| Music | cover, title, artist, spectrum |
| One session running | bars, project name |
| Several running | bars, "2 running" |
| Music and sessions | cover, title, artist, divider, bars, number running |
| Approval or question | bars in the status colour, **project**, "wants to run git push", "1/2" when several wait |
| Volume, brightness, mic | icon, display name (brightness of an external display), bar, value |
| Power connected or low | status text, battery |

Long text is cut with an ellipsis; the capsule never grows past the text limits
below.

**Two lanes.** Music on the left, AI on the right, on both styles. Only a
request that needs the user takes the whole pill. On a notch the cover and title
sit left of the cutout, and the bars with the number of running sessions sit
right of it, replacing the spectrum.

**Session state.** A session that was just opened, resumed or cleared is idle
until the first prompt. Compacting in the middle of a turn keeps it running.
Idle sessions are listed under "Idle" and never raise a completion card.

**Opened panel on a display without a notch.** Rounded on all four corners, the
same small gap to the screen edge, header without the reserved gap.

**Pointer.** The strip between the capsule and the screen edge belongs to the
capsule, so pushing the pointer to the top edge above it opens the panel.

**Height** follows the existing setting. "Match menubar height" falls back to
32 pt when that display has no menu bar. A custom height of 0 still hides it.
Full screen hides it as before; volume and brightness still appear.

## Sizes

| | Value |
|---|---|
| Gap to the screen edge | 3 pt (2 pt when the strip is under 28 pt), 6 pt opened |
| Capsule height | strip height minus the gap above and below, at least 18 pt |
| Text | 12 pt; song at most 240 pt wide, request at most 320 pt |
| HUD bar | 110 × 5 pt |
| Corner radius | half the height closed, 24 pt opened |

## Not included

Sessions that stay "running" after Esc or a crash (Claude Code sends no event),
choosing the style by hand, and moving the capsule away from the center.
