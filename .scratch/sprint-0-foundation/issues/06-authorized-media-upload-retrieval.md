# 06: Authorized Media Upload & Retrieval Pipeline

**What to build:** End-to-end authorized media upload and retrieval backed by S3-compatible object storage (MinIO locally) and PostgreSQL metadata tracking, shared by all upcoming photo and invoice-PDF features. Any authenticated acting **Staff Member**—whether signed in individually on Web/Mobile or acting via verified 4-digit PIN on a paired **Station** tablet—can upload an image or PDF within allowed MIME-type and size limits and retrieve it through an authorized download URL, while unauthorized or invalid uploads are rejected cleanly.

**Blocked by:** 04 (Station Tap-Avatar & 4-Digit PIN Attribution with Idle Auto-Clear)

**Status:** ready-for-agent

- [ ] Migrations create `media_objects` tracking storage key, content type, byte size, uploading `staff_member_id`, optional `station_id`, and creation timestamp.
- [ ] The media upload endpoint requires `requireActingStaff` (succeeding for both individual logins and **Station** + verified PIN sessions, and rejecting unattributed **Station** requests) and stores uploaded bytes in S3-compatible object storage (MinIO in local/test environments) while recording attribution metadata in PostgreSQL.
- [ ] Upload validation enforces allowed MIME types (images such as JPEG/PNG/WebP and PDF) and configurable maximum byte size, returning clear structured errors without leaving orphan objects in storage when validation fails.
- [ ] Authorized clients can retrieve an uploaded media object via a scoped download/stream URL while unauthenticated callers are denied.
- [ ] The Flutter client transport exposes typed media upload (with client-side image compression hook) and authorized retrieval helpers exercised through an end-to-end upload/preview flow.
- [ ] Seam 1 backend tests against real PostgreSQL and real MinIO (covering individual upload, **Station**+PIN upload, unattributed **Station** rejection, disallowed MIME type, oversized payload, and download round-trip) and Seam 2 Flutter flow tests pass end-to-end.
