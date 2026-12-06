# 05: Authenticated WebSocket Event Hub & Live Connection Indicator

**What to build:** End-to-end real-time event plumbing connecting the Dart Frog API and the Flutter shell across Web, Tablet, and Mobile. Authenticated clients—using either an individual access token or a **Station** device token—establish a WebSocket connection, subscribe to named domain event topics (`checklists`, `orders`, `packaging`, `trips`, `alerts`), receive typed JSON event envelopes published through a clean internal server broadcaster interface, maintain connectivity with heartbeat ping/pong and automatic reconnect backoff, and show a clear live connection-status indicator in the Flutter app shell.

**Blocked by:** 03 (Station Provisioning & Shared Tablet Pairing)

**Status:** ready-for-agent

- [ ] The WebSocket endpoint authenticates incoming handshakes using either a valid individual access token or an active **Station** device token, rejecting missing, expired, or revoked credentials.
- [ ] Connected clients can subscribe and unsubscribe to named topics (`checklists`, `orders`, `packaging`, `trips`, `alerts`) and receive typed JSON event envelopes broadcast only to matching topic subscribers via an internal `EventBroadcaster` interface.
- [ ] The WebSocket hub responds to client heartbeats and cleanly drops disconnected or revoked sessions without leaking subscriptions.
- [ ] The Flutter WebSocket transport automatically reconnects with exponential backoff after transient disconnects and re-subscribes to active topics upon reconnect.
- [ ] The Flutter app shell (across Web, Tablet, and Mobile, for both individual and **Station** sessions) displays a clear connection-status indicator reflecting connected, reconnecting, and disconnected states.
- [ ] Seam 1 backend tests (real WebSocket client handshakes for individual and **Station** tokens, unauthorized rejection, topic fan-out isolation, heartbeat) and Seam 2 Flutter flow tests (connection-status indicator transitions across connect, drop, and reconnect) plus shared envelope serialization unit tests pass end-to-end.
