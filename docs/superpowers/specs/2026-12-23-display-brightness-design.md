# Brightness on displays that ignore DDC/CI

Approved 2026-12-23. Builds on `2026-09-30-external-display-keys-design.md`.

## Problem

Brow drives an external monitor over DDC/CI and falls back to software dimming
when there is no channel or when three writes in a row fail. Many docks, hubs
and monitors accept the write and do nothing, so the keys move the HUD and the
picture stays the same. Displays that are not real monitors (DisplayLink,
AirPlay, Sidecar) also ignore gamma tables, so the fallback does nothing either.
Nothing in Settings shows this or lets the user choose.

## Behaviour

- **Check that a write worked.** Until a monitor has been confirmed, Brow reads
  the brightness back 0.3 s after the last write. Not changed, or no answer: it
  writes once more and reads again. Still nothing: the display switches to
  software dimming, and the presses made so far are applied there, so the first
  key press visibly works within about a second.
- **No answer counts as ignored.** A few monitors obey but never reply. Software
  dimming still works on those, while trusting a silent monitor would leave the
  others with dead keys. Such a user can pick DDC in Settings.
- **The verdict lasts until Brow restarts**, across sleep and replugging, so the
  dimmed level is kept. Choosing a method in Settings checks again.
- **Failed writes are retried.** After three failed writes the channel is probed
  every five minutes, and hardware control returns once it answers. Volume
  keeps using DDC on a monitor that only ignores brightness.
- **Switching never jumps.** To software: the hardware level stays, dimming
  starts from full. Back to hardware: the new hardware level is what was visible.
- **Overlay where gamma has no effect.** Virtual and AirPlay displays, and any
  display that refuses a gamma table, are dimmed by a black click-through window
  above everything else.
- **Floor of 20 %**, with all steps usable: level 0 shows 20 %, level 1 shows
  100 %. Before, the bottom steps did nothing and 10 % was close to black.
- **Settings** list each display with a brightness slider, what controls it, why
  it fell back, and a method: Automatic, Monitor (DDC/CI), Software.

Software dimming can only go below the brightness set on the monitor itself.

## Two defects fixed first

- **Losing Accessibility froze the keyboard.** Brow kept its active event tap
  after the permission was switched off, and macOS then dropped every key that
  passed through it. The tap is now removed as soon as the permission goes, and
  is not re-enabled without it.
- **v2.9.0 crashes on a clean install.** Creating the default display shortcuts
  posts a change notification, and the observer read the same shortcut again
  while it was still being created.

## Not included

Contrast and input switching, brightness above the monitor's own setting, and
syncing several displays.
