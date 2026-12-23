# 06: Real File & Photo Pickers, Pure-Dart Image Compression & Upload Progress UI

**What to build:** Replace the synthetic placeholder media picker with real native camera/gallery photo pickers and file/PDF pickers, pure-Dart client-side image compression, and live upload progress feedback across all four operational media surfaces so **Staff Members** can attach real photos and catering invoice PDFs reliably on Web, Tablet, and Mobile.

**Blocked by:** 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**Status:** ready-for-agent

- [ ] Wire real cross-platform pickers behind `MediaPipelineScope` using `image_picker` (camera/gallery choice on mobile/tablet) for image surfaces and `file_picker` (PDF selection and Web/desktop file picking), preserving `MediaPipelineScope` overrides so Seam 2 widget tests remain deterministic and injectable.
- [ ] Implement the default `MediaImageCompressor` using the pure-Dart `image` package to resize images exceeding 1600px on the longest edge and re-encode as JPEG (~80% quality) before upload while passing PDFs through untouched, with pure-Dart unit tests verifying resize, compression, and PDF pass-through behavior.
- [ ] Upgrade `HttpKitchenHeroTransport.uploadMedia` to report real upload byte progress via the `onProgress(double fraction)` callback (chunked streaming request on IO and XHR upload progress on Web, falling back gracefully to indeterminate progress when total length is unavailable).
- [ ] Wire the real picker flow, client-side compression, live upload progress indicator (determinate percentage bar when progress is known, indeterminate fallback otherwise), and clear error-retry feedback across all four media surfaces:
  - **Checklist Run** item photos
  - **Catering Order** external invoice PDFs
  - **Condition Report** photos
  - **Trip Stop** delivery proof photos
- [ ] Add Seam 2 Flutter app shell tests covering picker invocation, compression hook invocation, live progress rendering, and error recovery across all four media surfaces, and verify full static checks and tests (`make check-static` and `make test-app`).
