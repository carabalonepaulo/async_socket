# Changelog

All notable changes to Async Socket are documented here.
This project follows [Semantic Versioning](https://semver.org/).

## [2.0.0] - 2026-12-02

Complete rewrite of the core around a poll-driven state machine, plus a new
HTTP/1.1 server. This release is **not API compatible** with 1.x.

### Added

- `AsyncHttpServer`, a poll-driven HTTP/1.1 server built on the same core:
  - `Request`, `Response`, `Headers`, `Uri`, `Body`, `Reader`, `Writer` and
    `SseStream` types, all nested under `AsyncHttpServer`.
  - `Content-Length` and `chunked` request bodies, read on demand.
  - Streaming responses, `HEAD`, `204`/`304` no-body semantics and
    `Connection: close`.
  - Server-Sent Events through `AsyncHttpServer.SseStream`.
  - Parsed, percent-decoded query parameters in `Uri.query_params`.
  - `Request.remote_address` and `remote_port` for per-connection logging.
  - HTTP/1.1 requests without `Host` are rejected with `400`.
  - Handler timeout: a request that does not start its response within
    `handler_timeout_ms` (30 s by default) is aborted and the connection closes.
  - `AsyncHttpServer.Options` groups TLS, timeouts and request limits.
  - Unrecoverable writer errors finalize the response, so handlers can return
    without calling `end()`.
  - Request limits: 8 MiB body, 10,000 headers, 8 KB per line, plus header name
    and value validation against CR/LF injection.
- TLS for clients, listeners and the HTTP server through `TLSOptions`.
- `TcpClient.recv_some(max_size, timeout_ms)`, which returns as soon as at
  least one byte is available.
- Connect and receive timeouts; `-1` disables them.
- Poll budgets: `poll(budget_ms)` on both `TcpClient` and `TcpListener`.
  `poll(0)` performs exactly one non-blocking pass.
- Read-only `TcpClient` properties: `state`, `peer_address`, `peer_port` and
  `is_connected_to_host`.
- `TcpClient.from_tls_stream()` for wrapping an existing `StreamPeerTLS`.
- `TcpClient.State` enum: `CLOSED`, `CONNECTING`, `CONNECTED`, `CLOSING`,
  `ERROR`.
- Listeners grow their client slots on demand and reuse disconnected slots
  through a free list.
- `TcpListener.capacity` (allocated slots) and `client_count`.
- `TcpListener.handshake_timeout_ms` for TLS handshakes.
- Headless test suites (72 core checks, 178 HTTP checks) and runnable examples.
- Addon packaging: the library now lives in `addons/async_socket/`.

### Changed

- **Breaking:** `TcpClient.send()` returns `[Error, bytes_written]` instead of
  `Error`. Partial writes are reported instead of being hidden.
- **Breaking:** `TcpListener.new(host, port, cap)` became
  `TcpListener.new(host, port, tls_options, handshake_timeout_ms)`. The `cap`
  argument is gone.
- **Breaking:** `connect_to_host()` now takes `timeout_ms` and `tls_options`.
- **Breaking:** `recv()` now takes a timeout and only reads when the full
  requested size is available, so a timeout never consumes buffered bytes.
- **Breaking:** `disconnect_from_host()` returns void and completes on the next
  `poll()` instead of awaiting the `disconnected` signal.
- **Breaking:** minimum Godot version is now 4.7 (was 4.4).
- A second concurrent `recv()` fails immediately with `ERR_BUSY`.

### Removed

- The hard connection cap. The listener no longer refuses connections for
  capacity reasons.
- The internal task/queue machinery, replaced by the explicit connection state
  machine.
