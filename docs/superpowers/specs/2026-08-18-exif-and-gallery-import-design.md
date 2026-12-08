# GPS Camera — EXIF Metadata and Gallery Import

**Date:** 2026-08-18
**Status:** Awaiting review

Two related features, both concerning EXIF metadata:

- **A.** Captured photos carry real EXIF metadata, including GPS coordinates.
- **B.** Existing photos can be imported from the gallery, read for GPS, and
  stamped with the same overlay.

## A. Write EXIF Metadata on Capture

### Problem

Captured photos reach the device with **no GPS metadata**. Flutter's `camera`
plugin does not write location tags, so a photo's coordinates exist only as
pixels burned into the overlay and as a row in the app's private JSON index.
Nothing else can read them: shared out of the app, or opened in any other tool,
the photo carries no machine-readable location.

**Correction, verified experimentally.** An earlier draft of this spec claimed
compositing destroyed *all* EXIF — that decoding to a pixel buffer and
re-encoding discarded every tag the camera wrote. That is false. A probe
replicating the original pipeline exactly (`decodeImage` → `compositeImage` →
`encodeJpg`) showed `Make`, `Model` and GPS all surviving intact: `decodeImage`
populates `Image.exif`, `compositeImage` never touches it, and `encodeJpg`
writes it back out. The gap was always narrower than described — missing GPS,
not wholesale metadata loss.

This matters for the implementation: explicitly copying the source EXIF onto the
composited image is **defensive, not load-bearing**, because `Image.exif`
returns a reference to the same object rather than a snapshot. It is worth
keeping in case the library ever returns clones instead, but it must not be
described as the thing that prevents metadata loss.

### What This Adds

The output JPEG carries:

- **GPS**: latitude, longitude, and altitude, from the same fix used for the
  overlay
- **Timestamp**: `DateTimeOriginal` set to the capture time
- **Everything the camera originally wrote**, preserved rather than discarded

### Approach

`WatermarkService` gains responsibility for metadata as well as pixels. Before
encoding, it copies the source image's EXIF onto the composited image, then
writes the GPS tags. The `image` package already supports both reading and
writing EXIF, so no new dependency is required.

GPS in EXIF is not a pair of floats. Latitude and longitude are each stored as
three rationals — degrees, minutes, seconds — with the hemisphere held in a
*separate* reference tag (`N`/`S`, `E`/`W`). The stored rationals are always
positive; the sign lives entirely in the reference tag. Altitude likewise has
its own reference where `1` means below sea level. Writing a negative value
into the rationals, or omitting the reference, produces coordinates that look
plausible but land in the wrong hemisphere.

### Risk: orientation double-application

This is the part most likely to go wrong. The camera records an orientation
tag rather than rotating pixels. If the decode step bakes that rotation into
the pixel buffer and we then copy the original orientation tag onto the
output, viewers will rotate the already-rotated image — every photo comes out
sideways.

The implementation must establish which of the two is happening and handle it
explicitly: either bake the rotation and reset orientation to `1`, or preserve
the pixels unrotated and carry the tag through. It must not copy the tag
blindly. On-device verification of a portrait photo is required, because this
failure is invisible in unit tests.

## B. Import From Gallery

### What This Adds

Select multiple existing photos, read each one's GPS and capture time from
EXIF, render the standard overlay, and save into `DCIM/GPS Camera/`.

### Decisions Taken

| Decision | Choice | Reasoning |
|---|---|---|
| Batch size | Multi-select | Back-filling existing photos is inherently bulk work. |
| Photos with no GPS EXIF | **Still generate the image**, with the overlay reading "Location not available", and report that photo as an error in the summary | The user gets a stamped image either way; the missing location is stated plainly rather than invented or silently omitted. |
| Save destination | Always `DCIM/GPS Camera/` | Producing a gallery-visible image is the feature's purpose, so it does not depend on the `saveToGallery` capture setting. |
| Timestamp source | EXIF `DateTimeOriginal`, falling back to file modification time | The photo's real date, not the import date. |
| Output EXIF | Same treatment as capture (feature A) | Where GPS was found it is preserved in the output; original metadata is carried over. |

### The "location not available" overlay

When a photo has no GPS, the overlay still renders, but must not imply a
location it does not have:

- the address line reads `Location not available`
- the coordinates row is **suppressed entirely** — it must never fall back to
  `0.000000, 0.000000`, which is a real place in the Gulf of Guinea
- the mini-map shows the existing grey placeholder rather than a map

`WatermarkCard` currently infers "no GPS" from `latitude == 0 && longitude == 0`,
which conflates "unknown" with "genuinely at the origin". It gains an explicit
flag distinguishing the two, defaulting to the present behaviour so the camera
flow is unaffected.

### Architecture

**`lib/services/exif_service.dart`** — reads and writes geo EXIF. Used by both
features, which is what makes them one piece of work rather than two.

```
({double latitude, double longitude, double altitude, DateTime? takenAt})?
  readGeoExif(Uint8List bytes)

void writeGeoExif(img.Image target, {lat, lng, altitude, takenAt})
```

**`lib/services/import_service.dart`** — the per-photo pipeline, with no UI
dependency so it can be tested directly:

1. Read bytes
2. `readGeoExif` — `null` means no location; continue with the flag set
3. Reverse-geocode when coordinates exist
4. Render the overlay
5. `WatermarkService.applyWatermark` — unchanged
6. `StorageService.savePhoto` — unchanged, already serialized
7. `GalleryService.saveImage` — unchanged, already writes to `DCIM/GPS Camera/`

Each photo yields `imported`, `importedWithoutLocation`, or `failed(reason)`.
One photo failing never aborts the batch.

**`lib/widgets/overlay_renderer.dart`** — renders a real `WatermarkCard` into
PNG bytes with no camera preview on screen. The card is mounted in a
`RepaintBoundary` that is genuinely laid out and painted but positioned
outside the visible viewport.

It must be the real widget. Redrawing an equivalent card onto a canvas would
duplicate the layout and let imported and captured overlays drift apart as
settings evolve.

**Tile loading.** The mini-map fetches tiles over the network. On the camera
screen the map has been visible for a while before the shutter is pressed; on
import it is fresh, so a naive snapshot can capture a blank grey map. The
renderer waits on tile-load completion with a timeout rather than a fixed
delay, which would be both fragile and slow across a batch. Photos with no
location skip this wait entirely, having no map to draw.

**`lib/screens/import_screen.dart`** — progress during the batch, then a
summary: how many imported, which lacked location, and which failed outright,
each with its reason. Reached from the gallery screen.

### New dependency

`image_picker`, for multi-select. Everything else reuses what is present.

## Error Handling

Failures are per-photo and never abort the batch. Reasons reported to the user:

- `Location not available` — imported, but without location
- unreadable or unsupported image file
- map tiles failed to load within the timeout
- compositing or save failure

The summary lists each affected file with its reason, so "no location" is
distinguishable from "failed to process".

## Testing

Unit-testable, and where the real risk sits:

- **GPS EXIF round-trip** — write coordinates, read them back, assert they
  match. Covers both hemispheres in both axes, the zero case, and altitude
  above and below sea level. Hemisphere sign errors are the single most likely
  defect in this work.
- **Reading malformed EXIF** — missing reference tags, absent GPS IFD,
  corrupt rationals. Must return `null` rather than throw.
- **EXIF preservation** — metadata present in a source image survives
  compositing.
- **Timestamp** — valid `DateTimeOriginal`, malformed values, fallback to file
  modification time.
- **Import pipeline** — a photo with GPS imports; one without imports with the
  no-location flag and the correct reason; one photo failing does not stop the
  others; results map one-to-one onto inputs.
- **Overlay with no location** — the coordinates row is absent, and
  `0.000000, 0.000000` appears nowhere.

Requiring a device, and stated as such rather than mocked:

- **Orientation of a portrait photo after capture** — the double-rotation risk
  above, invisible to unit tests
- GPS visible in the output file's metadata when inspected by another tool
- the gallery picker
- tile loading and the render timeout under real network conditions

## Out of Scope

- Editing overlays on photos already captured or imported
- Importing video
- A map-based location picker for photos lacking GPS — they now import with
  "Location not available" instead
- Writing EXIF beyond GPS, timestamp, and what the source already carried

## Risks

**Orientation double-application** (feature A) — described above. The most
likely way this work produces visibly broken photos.

**Tile-load latency dominates batch time** (feature B) — each photo waits for
its mini-map, a network-bound wait. Large batches on slow connections will be
slow, and the timeout must be generous enough not to reject photos
spuriously. Caching tiles across a batch is the obvious follow-up, deliberately
not built now.

**Offscreen rendering is the least conventional part of the design** — it
depends on the card being laid out and painted while not visible, and is the
piece most likely to need adjustment on a device.

## C. Re-save To Gallery From The Photo Detail Screen

### The storage model, verified

Captured photos exist as **two independent copies**:

1. The app's private copy, in `getApplicationDocumentsDirectory()`, whose path
   is what the JSON index stores. This is what the in-app gallery renders.
2. A copy in `DCIM/GPS Camera/`, produced by streaming the private copy's
   bytes into a new MediaStore entry. The source file is not moved or
   referenced — it is duplicated.

`deletePhoto` removes only the private copy and the index row.

Consequences in both directions:

- Deleting the photo from the device gallery leaves the app's copy intact, so
  the app still displays it.
- Deleting the photo inside the app leaves the `DCIM` copy in place, so it
  remains in the camera roll.

Every photo therefore occupies roughly twice its size on disk. That redundancy
is what makes re-saving possible.

### What This Adds

A **Save to gallery** action on the photo detail screen, which re-copies the
app's private file into `DCIM/GPS Camera/`. The app's copy is authoritative,
so a photo deleted from the camera roll can always be restored.

### Behaviour

- If the app's private file is missing, the action is unavailable and the
  screen says so. Nothing can be restored from a file that no longer exists,
  and offering a button that cannot work is worse than offering none.
- If a copy is already present in `DCIM/GPS Camera/`, do not blindly write a
  second one — MediaStore resolves filename collisions by appending a suffix,
  which would silently produce `geophoto_123 (1).jpg` duplicates every time the
  button is pressed. Detect the existing entry and report that the photo is
  already in the gallery instead.
- Report success and failure explicitly. This action exists precisely because
  a previous save failed or was undone, so a silent no-op is the one outcome
  that must not happen.

### Deliberately not changed

Deleting a photo in the app continues to leave the `DCIM` copy untouched. An
app reaching into the user's camera roll to delete files is more surprising,
and less recoverable, than leaving a copy behind. Symmetric deletion would be a
separate, explicitly-requested decision.
