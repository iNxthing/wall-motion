# Wallpaper Motion

A bar switch for the animated wallpaper Omarchy's wallpaper engine (`owe`)
plays from a theme's `backgrounds/loops/` directory.

![Wallpaper Motion preview](preview.png)

Some themes ship a loop video next to every still, and a machine without
hardware video decode spends most of a core drawing it. This widget holds the
current frame instead of switching theme or wallpaper: the picture stays, the
motion and the CPU cost stop.

## Use

- **Left click** pauses the animation, or resumes it.
- **`omarchy toggle static-wallpaper on|off|toggle`** does the same from a
  terminal. Both routes write `~/.local/state/omarchy/toggles/static-wallpaper`,
  so the choice survives a logout and is re-applied when the engine restarts.

`owe pause` holds the frame rather than removing the video, so switching themes
or wallpapers keeps working normally.

## Install

```bash
omarchy plugin add https://github.com/iNxthing/wall-motion.git --enable
```

`omarchy bar move nothing.wallpaper-motion --after omarchy.audio` moves it once
it is on the bar.

## Remove

```bash
omarchy plugin remove nothing.wallpaper-motion
```
