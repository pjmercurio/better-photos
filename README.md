# Better Photos

A SwiftUI photo library app for iPhone, built around the Dynamic Island. It reads the same library as Apple Photos. Everything it learns about your photos (subjects, trips, places) is worked out on the device.

<p align="center">
  <img src="docs/screenshots/framed/grid.png" width="260" alt="Photo grid, with the date of the photos in view in the island">
  <img src="docs/screenshots/framed/collections.png" width="260" alt="Collections page">
  <img src="docs/screenshots/framed/info.png" width="260" alt="Photo with the loupe and info panel">
</p>

<p align="center">
  <img src="docs/videos/framed/loupe.webp" width="260" alt="Closely inspect images with loupe tool">
  <img src="docs/videos/framed/details.webp" width="260" alt="Rich detail view with photography details and tips">
  <img src="docs/videos/framed/calendar.webp" width="260" alt="Jump to photos from any date">
</p>

## Features

### The island is the toolbar
- A black capsule stretches out from the Dynamic Island. Its left side shows the page name, or the date of the photos in view while you scroll. Its right side holds the page's control.
- Tap the page name to switch between **All**, **Collections**, **Shared** and **Calendar**, or swipe between them.
- A couple of screens up from your newest photos, a down arrow appears in the island to jump back.
- Search drops a Liquid Glass bar out of the island. It understands dates ("march 2024", "july 4", "last month") and subjects ("beach", "dogs", "sunset"). It also searches album names, and both can be combined ("beach 2023").
- In the viewer, the island shows when the photo was taken. While editing, it turns into the edit pill.

### Photo grid
- Edge to edge, newest at the bottom. Pinch to change how many photos fit across. Portrait and landscape each remember their own setting: 3 across upright and 5 sideways by default.
- GIFs and other animated images play right in the grid.
- Drag sideways across a video to scrub through it.
- Long-press a photo for a quick look: camera, size, place and exposure settings, with Copy, Edit and Delete.

<p align="center">
  <img src="docs/screenshots/framed/quick-look.png" width="260" alt="Quick look after a long press">
  <img src="docs/screenshots/framed/search.png" width="260" alt="Search results for dog">
  <img src="docs/screenshots/framed/calendar.png" width="260" alt="Calendar page">
</p>

### Collections
- Favorites, Map, Videos, smart collections and your albums, shown as large tiles. Swipe across a tile to flip through it. Hold while scrubbing to make the photo under your finger the tile's cover.
- **Smart collections** come from what Vision sees in each photo: Animals, Sunsets, Nature, Underwater, Drone Shots, Food, Night Sky and more. Turn them on or off with the eye button.
- **The Map tile** is a flipbook that goes country by country. It keeps the same frame for each country while its pins pop up one at a time, each with its photo count.
- **Shared** lists your iCloud Shared Albums, laid out the same way.

### Calendar
- A year view from your first photo to today. Days with photos are bright, and tapping one jumps the grid to that day.

### Viewer
- Opening, a photo flies out of its grid cell. Swipe between photos, and pinch or double-tap to zoom. Press and hold for a loupe that magnifies the spot under your finger.
- Swipe up for the info panel: date, camera, the five exposure settings as gauges, a map of where it was taken, and the file details.
- Tap the camera for a card about it, with a picture and a short summary from Wikipedia.
- Tap a setting gauge to learn what it does. Three small copies of the photo show how it would look at other values, with tips for using the setting.

### Editing
- **Adjust**, **Filters**, **Crop** and **Annotate** tools, picked from the island.
- Filters each have a strength slider. Annotate has a pen, lines, arrows, boxes, circles and an eraser, in any color, size and softness.
- Edits are saved back to Photos, so they can always be reverted there.

<p align="center">
  <img src="docs/screenshots/framed/setting.png" width="260" alt="Shutter speed explained, with three copies of the photo">
  <img src="docs/screenshots/framed/filters.png" width="260" alt="Filters in the editor">
  <img src="docs/screenshots/framed/annotate.png" width="260" alt="Annotating a photo">
</p>

### Landscape
- The island becomes a vertical pill: the page's control on top and the page menu below. A matching pill on the other side scrolls the page. Collections show 3 tiles per row.

## Building

- Xcode 26 or later. The app targets iOS 18, and uses Liquid Glass on iOS 26.
- Open `PaulPhotos.xcodeproj`, select the `PaulPhotos` scheme, and run it on an iPhone or a simulator.
- The app asks for full access to Photos on first launch.

**Simulator tip:** launch with the `-SeedTestAlbums` argument (in the scheme's Arguments) to split the simulator's photos into a few test albums. It does nothing if any album already exists.

## Project layout

```
PaulPhotos/
  PaulPhotosApp.swift   App entry point
  Library/              Photos access, search, smart collections, trips, animated images
  Views/                Every screen, plus the island, gestures and the editor
  Assets.xcassets/      App icon, accent color, world map
docs/screenshots/       Screenshots from the app; framed/ holds them inside an iPhone
docs/videos/framed/     Screen recordings, framed the same way, as animated WebP
scripts/                frame-screenshots.swift draws that iPhone
```

To add a screenshot, put it in `docs/screenshots/` and run:

```bash
swift scripts/frame-screenshots.swift docs/screenshots/*.webp
```

A screen recording works the same way and becomes a looping animated WebP, since GitHub won't play a video stored in the repo. It needs `img2webp` (`brew install webp`). The recordings themselves are large, so they stay out of git:

```bash
swift scripts/frame-screenshots.swift docs/videos/loupe.mov --caption "Closely inspect images with loupe tool"
```

`--caption` draws the text under the phone in a muted gray. GitHub removes colors from README text, so drawing it into the image is the only way to dim it. Busy recordings, like a scrolling grid of photos, can come out large; `VIDEO_FPS=10 WEBP_QUALITY=55` before the command shrinks them. `--trim-end 1` after a recording cuts its last second.
