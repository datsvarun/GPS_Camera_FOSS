# GPS Camera — Map Fix and Overlay Customization

**Date:** 2026-08-17
**Status:** Approved

## Problem

Three gaps in the shipped app, plus one bug:

1. **Bug:** The map tiles render blank everywhere — both the mini-map inside the
   watermark card and the full map on the detail screen. Only the marker pin
   appears, over a grey background.
2. Photos are saved only into the app's private documents directory, so they
   never appear in the device gallery and are lost if the app is uninstalled.
3. The watermark card shows address and coordinates but no date or time.
4. The card's appearance and content are hardcoded — no way to change the
   basemap, formats, colours, or which fields appear.

## Root Cause of the Blank Map

`android/app/src/main/AndroidManifest.xml` never declared
`android.permission.INTERNET`. Android silently blocks all network requests
from apps that don't hold it, with no exception thrown and no visible error, so
tile HTTP requests failed quietly. The marker still drew because it is a local
Flutter icon widget requiring no network.

This also explains a second, subtler symptom: reverse-geocoded addresses come
from the platform's native geocoder (which runs in a system process, not the
app), so addresses resolved correctly while tiles did not. That asymmetry made
the bug look like a map configuration problem rather than a permissions one.

## Phase 1 — Map Fix

Add to the manifest:

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

Shipped and verified on-device independently, before any Phase 2 work, so the
fix is confirmed in isolation.

Removed in the same pass, as unused:

- `RECORD_AUDIO` — the camera is constructed with `enableAudio: false`, so this
  permission is never exercised but still appears to users as an audio-capable
  app.
- `READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE` — legacy permissions. The
  app reads its own images from its private documents directory (no permission
  required), and Phase 2 gallery writes go through MediaStore (also no
  permission required on Android 10+).

## Phase 2 — Customization

### Settings model and persistence

A single `OverlaySettings` class in `lib/models/overlay_settings.dart` holds
every user preference. It serializes to JSON and persists under one
`shared_preferences` key — `shared_preferences` is already a dependency but
currently unused, so this adds no new package.

`lib/services/settings_service.dart` handles load and save. Settings load once
at app start and are held in a `ValueNotifier<OverlaySettings>` above the
camera and settings screens. No state-management package: the app has one
writer (the settings screen) and two readers (camera card, detail map), which
does not justify the dependency.

Unknown or missing JSON keys fall back to defaults, so a settings blob written
by an older build never crashes a newer one.

### Basemaps

A `Basemap` model — id, display name, category, tile URL template, optional
subdomain list, attribution text. Built-in sources:

| Name | Category | URL template | Subdomains |
|---|---|---|---|
| OpenStreetMap | Street | `https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png` | a,b,c |
| Carto Voyager | Street | `https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png` | a,b,c |
| Carto Light | Street | `https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}.png` | a,b,c |
| Carto Dark | Street | `https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png` | a,b,c |
| Google Roadmap | Street | `https://{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}` | mt0–mt3 |
| Google Terrain | Street | `https://{s}.google.com/vt/lyrs=p&x={x}&y={y}&z={z}` | mt0–mt3 |
| Google Satellite | Imagery | `https://{s}.google.com/vt/lyrs=s&x={x}&y={y}&z={z}` | mt0–mt3 |
| Google Hybrid | Imagery | `https://{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}` | mt0–mt3 |
| EOX Sentinel-2 cloudless 2025 | Imagery | `https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/GoogleMapsCompatible/{z}/{y}/{x}.jpg` | — |

Users may additionally add their own raster sources with a name and URL
template, validated to contain `{x}`, `{y}`, and `{z}` placeholders. Custom
sources persist with the rest of the settings.

**Google tile caveat, recorded deliberately:** the `{s}.google.com/vt`
endpoints are undocumented. Using them outside Google's official Maps SDK
violates Google's Terms of Service, and they may be rate-limited or withdrawn
without notice. They are included at the project owner's explicit and repeated
request for a personal, non-distributed app. If this app is ever published,
these presets must be removed.

The selected basemap drives both the card's mini-map and the detail screen's
map.

### Overlay card

`WatermarkCard` becomes settings-driven rather than hardcoded.

Content toggles, each independent:

- Mini-map
- Address
- Coordinates
- Date/time

Style controls:

- Background colour and opacity
- Text colour
- Border colour and thickness
- Font scale

Formats:

- **Coordinates:** decimal degrees (`17.424791, 78.434297`), degrees-decimal-
  minutes (`17°25.487'N, 78°26.058'E`), or degrees-minutes-seconds
  (`17°25'29.2"N, 78°26'03.5"E`)
- **Date/time:** a set of presets plus a custom `intl` pattern field

UTM and MGRS are deliberately excluded. Both require datum-aware projection
maths and grid-zone lettering that is easy to get subtly wrong, and a
geotagging app that silently reports incorrect grid references is worse than
one that offers fewer formats. They can be added later against a reference
implementation and a proper test vector set.

Coordinate rendering moves into `lib/utils/coordinate_formatter.dart` as pure
functions, keeping the conversion logic out of the widget and directly
testable.

### Gallery save

Adds the `gal` package (the maintained successor to the deprecated
`image_gallery_saver`). Two settings:

- **Save to gallery** — master toggle
- **Also save unwatermarked original** — keeps a clean copy alongside the
  stamped one

Writes go through MediaStore, which needs no runtime permission on Android
10+. Note that the existing watermark pipeline deletes the temporary camera
file after compositing, so saving the original must happen before that
cleanup.

### Settings screen

`lib/screens/settings_screen.dart`, reached from a gear icon in the camera
screen's top bar. Sections:

1. **Basemap** — pick a built-in or custom source; add/remove custom sources
2. **Overlay content** — the visibility toggles
3. **Overlay style** — colours, opacity, border, font scale
4. **Formats** — coordinate and date/time format
5. **Storage** — gallery toggles

A live `WatermarkCard` preview sits at the top, rendered with sample
coordinates, so changes are visible immediately without shooting a photo.

### Attribution

OpenStreetMap's tile usage policy and EOX both require visible attribution,
which the app currently shows nowhere. The detail screen's map gains an
attribution line reflecting the active basemap. This is a licensing
requirement, not a cosmetic addition.

## Testing

Unit tests cover the logic that can be tested without hardware:

- Coordinate formatting across all three formats, including negative
  latitude/longitude (southern and western hemispheres) and the poles
- `OverlaySettings` JSON round-trip, plus defaulting on absent and malformed
  keys
- Custom tile URL validation — accepts well-formed templates, rejects those
  missing placeholders

Camera capture, GPS acquisition, and gallery writes depend on device hardware
and platform channels, so they are verified on-device rather than mocked. Any
claim about those paths must state whether it was verified on-device or only
compiled.

## Out of Scope

- iOS support (the manifest fix and permission model here are Android-only;
  the project has no iOS configuration)
- Vector basemaps or offline tile caching
- Editing the overlay on already-captured photos — settings apply at capture
  time only
- Writing GPS EXIF metadata into the saved JPEG (currently the location lives
  only in the burned-in overlay and the app's JSON index)

## Known Constraints

Two Windows build workarounds already committed, both needed to compile at
all:

- `kotlin.incremental=false` in `android/gradle.properties` — the Kotlin
  incremental compiler crashes computing a relative path between the project
  on `D:` and the Pub cache on `C:`, which is impossible across Windows drive
  roots.
- A `compileSdk` floor of 34 for library subprojects in
  `android/build.gradle.kts` — `geocoding_android` hardcodes `compileSdk 33`,
  which its own transitive AndroidX dependencies reject.
