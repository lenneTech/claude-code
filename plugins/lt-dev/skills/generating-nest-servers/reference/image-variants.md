# Image Variants (scaled public images)

Uploaded images are delivered in the width a page shows them in, as WebP: `GET /files/public/:id?w=640`. Originals are
the largest single cost of a public page (one hero image: 957 KB as uploaded, 28-81 KB scaled). The app side is
`developing-lt-frontend` → `reference/performance.md`.

Use what the project or the framework already ships before building this (`checking-upstream-first`).

## Contract

- **Only public files, and the access check runs before anything else**, on every request, also for a cached variant.
- **Every failure ends in the stored file.** A conversion can make an image smaller, never unavailable.
- **The API returns the dimensions** (`{ width, height } | null`) with every record that references an image, so the
  page can reserve the space. The lookup has an upper time limit (1.5 s) and answers `null` after it: a busy file store
  must not delay the record.
- A variant has its own `ETag`; the same id always has the same bytes, so it is cacheable.
- Never enlarge, respect the EXIF orientation, and deliver GIF (may be animated) and SVG as stored.

## Hardening

The endpoint is anonymous and converts images, which makes it a way to exhaust the server. Each rule closes a hole that
was reproduced in a review:

| Rule | Without it |
|------|------------|
| A fixed list of widths, any other value is a 400 | anybody triggers unlimited conversions of one image |
| Normalise the id (`new Types.ObjectId(id).toHexString()`) before it becomes a cache key | upper and lower case bypass cache and queue |
| `sharp.block({ operation: ['VipsForeignLoad'] })`, then unblock only the JPEG, PNG and WebP buffer loaders | an SVG uploaded as `image/png` held the queue for 140 s |
| One queue for conversions **and** dimension lookups, one at a time, with a maximum length | 100 parallel lookups took 738 MB |
| A memory budget per image: progressive JPEG, interlaced PNG, WebP and rotated images are decoded as a whole, not line by line | a 16-bit interlaced PNG ended a 512 MB container |
| Remember images that cannot be converted or do not get smaller | every request computes again |
| `sharp.cache(false)`, `sharp.concurrency(1)`, `.timeout({ seconds })` | libvips takes one thread per core and keeps its own cache |
| Limits for file size, pixels (`limitInputPixels`) and the total size of the in-memory cache | memory grows with the uploads |

A pixel limit alone is too coarse: 25 million refuses a harmless logo of 8053 × 5477 (0.8 MB, converted in 230 ms). Allow
about 50 million for images read line by line and let the memory budget refuse the rest.

`sharp` ships a prebuilt binary for Alpine (musl x64). Check it in the built image, not only on the developer's machine.

## Tests

- `w` outside the list answers 400; a private file answers 404 with and without `w`
- the id in upper case hits the same cache entry
- a broken file, an SVG declared as PNG and an image over the limits are delivered as stored
- parallel requests for one variant convert once
