# A scene behind the Dock

Approved 2027-01-01, after a trial app on the user's own Dock.

## Why

The user wants a Dock that fits their taste and their wallpaper: a green and a pink
T-Rex, a race car, mountains. It has to live in Brow and be easy to turn off.

## Behaviour

**The Dock itself is never changed.** Brow draws in a window behind it that lets
every click through. Turning the scene off, or quitting Brow, removes it.

**The picture.** A road surrounds the Dock. Its top edge has gums and teeth and
carries mountains, a hill with a winding road, firs, a green dinosaur on the left
and a pink one on the right.

**Magnified icons.** The ground and the teeth rise over the icons under the
pointer, so an icon never covers them. Trees and dinosaurs rise with the ground.

**The dinosaurs**
- They walk with planted feet, look at the car, each other and the pointer, and
  stand still while the pointer moves.
- They step aside when the name of an app covers them for half a second.
- Four scenes take turns: rubbing noses, a roaring contest, tag, copying jumps.
- A click on the Dock makes the nearest one jump, unless a scene is playing.

**The car** passes every 16 seconds. The first time the Dock comes up the car goes
first, the next time the dinosaurs do, and so on.

**When it moves.** A Dock that hides itself: whenever it is up, also when Mission
Control brings it up without the pointer. A Dock that is always visible: while the
pointer is on it, and until a scene that has begun is over. After that it is a
still picture, or Brow would be drawing all day.

**Still picture only** with Reduce Motion or in Low Power Mode.

**Not shown** when the Dock is on the left or right, or when Brow may not use
Accessibility, which it needs to see where the Dock and its icons are.

**Settings > Appearance**, new section "Dock": "Show a scene behind the Dock", off
by default. Without the permission there is a button that asks for it. With a Dock
on the side, a line says that the scene needs the Dock at the bottom.

"Hide from screen recording" also hides the scene.

## Cost

| | Trial, measured | Goal in Brow |
|---|---|---|
| Dock up, scene moving | 34 % of one core | at most 15 % |
| Dock hidden, or still picture | 0 to 1 % | no more than Brow uses today |

One frame takes 2.6 ms, of which the two dinosaurs take 2.3. They will be drawn 30
times a second instead of 60, taking turns. The road and teeth are only redrawn
when the Dock changes.

## Approaches

**Where the scene lives**

1. **A window behind the real Dock.** Chosen by the user. Badges, menus, drag and
   drop and magnification stay as they are. It depends on reading the Dock through
   Accessibility, which a macOS update may change; then the scene does not show.
2. A Dock of our own, as Dock Studio has. Freer to draw, but the real Dock has to be
   hidden and everything it does rebuilt.

**How the characters are drawn**

1. **Drawn in code, with joints.** Chosen by the user, who preferred it to four more
   realistic samples. Sharp at any size and every part can move.
2. Cut out of the wallpaper images. They looked worse, cannot move, and are not ours
   to publish.

## Names and rights

Brow is public. All drawing code is new; nothing comes from Dock Studio, which has no
license. No names, logos or pictures of real teams, cars or mascots. The car
loses the number 77 it has in the trial.

## Parts

In `Brow/Managers/DockScene/`:

- `DockTracker`: frames of the Dock and its icons. Read only.
- `DockSceneController`: the window, the setting, the permission, and when to move.
- `DockGround`: how far the ground rises over the icons.
- `Walk`, `Dino`, `DinoPair`: footholds, one dinosaur, the scenes for two.
- `DockSceneView` and the art.

The trial's code is the starting point. It is dense and gets rewritten to be read.

Unit tests, without a window or a Dock: the ground clears every icon; a planted foot
does not move; a walk ends where it should; legs never stretch; over 40 simulated
visits no scene gets stuck; when to move, stand still or hide.

## Not included

Other characters or themes, a Dock on the side, sound, matching the wallpaper, and
changing how often things happen.

## To check while building

- A signed Brow can read the Dock with the permission it already has.
- The second display, full-screen apps, Mission Control and Stage Manager.
- The goals under Cost, on the user's Mac.
- Development builds run under their own bundle ID, never the real one.
