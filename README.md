# Async Socket

Single-threaded, poll-driven TCP/TLS sockets for Godot 4.7.

No blocking calls. You call `poll()` from your normal game loop;
the game keeps running while connections, reads and writes progress. Async
functions only advance while `poll()` is running.

## Installation

Install it from the Godot Asset Store / AssetLib, or copy the
`addons/async_socket/` folder into your project.

```text
your_project/
├── addons/
│   └── async_socket/
│       ├── async_socket.gd
│       ├── async_http_server.gd
│       ├── LICENSE
│       └── README.md
└── project.godot
```

## Repository layout

```text
addons/async_socket/   the library, and the only folder shipped to users
examples/              runnable demos (development only)
tests/                 headless test suites (development only)
```

The repository root is a regular Godot project so the examples and tests run
directly. Release archives contain only `addons/`, thanks to the
`export-ignore` rules in `.gitattributes`.

## TcpClient

```gdscript
# Connect and wait for the poll-driven result.
# Pass TLSOptions for TLS; the timeout comes last.
func connect_to_host(
    host: String,
    port: int,
    tls_options: TLSOptions = null,
    timeout_ms: int = 5000
) -> Error

# Wrap an already connected StreamPeerTCP. Returns null if it is not connected.
static func from_stream(stream: StreamPeerTCP) -> TcpClient

# Wrap an already connected StreamPeerTLS.
static func from_tls_stream(stream: StreamPeerTLS) -> TcpClient

# Request a disconnect. The disconnected signal is emitted by the next poll().
func disconnect_from_host() -> void

# One non-blocking write attempt. Partial sends are normal.
# Returns [Error, bytes_written].
func send(buffer: PackedByteArray) -> Array

# Wait for exactly size bytes. Returns [OK, PackedByteArray] or [error, null].
func recv(size: int, timeout_ms: int = -1) -> Array

# Wait for at least one byte, up to max_size.
func recv_some(max_size: int, timeout_ms: int = -1) -> Array

# Advance by at most budget_ms. 0 performs a single non-blocking pass.
func poll(budget_ms: int = 0) -> void

var state: State
var peer_address: String
var peer_port: int
var is_connected_to_host: bool
```

`State` is one of `CLOSED`, `CONNECTING`, `CONNECTED`, `CLOSING`, `ERROR`.
The `var` entries are read-only properties (getter only).

- `timeout_ms < 0` disables the timeout.
- Timeouts are checked by `poll()`. If you never call `poll()`, nothing times
  out.
- `send()` never hides a partial write. The result is always
  `[Error, bytes_written]`; retry the rest later.
- `recv()` only reads when the full requested size is available, so a timeout
  does not consume buffered bytes.
- `recv_some()` returns as soon as at least one byte is available.
- Errors use Godot's native `Error` codes: `ERR_TIMEOUT`, `ERR_CANT_CONNECT`,
  `ERR_CANT_RESOLVE`, `ERR_CONNECTION_ERROR`, `ERR_BUSY`, `ERR_UNAVAILABLE`,
  `ERR_INVALID_PARAMETER`.

## TcpListener

```gdscript
func _init(
    host: String,
    port: int,
    tls_options: TLSOptions = null,
    handshake_timeout_ms: int = 10_000
) -> void
func start() -> Error
func stop() -> void
func poll(budget_ms: int = 0) -> void
var is_listening: bool
var client_count: int
var host: String
var port: int
var capacity: int   # allocated slots, grows on demand

signal client_connected(client: TcpClient)
signal client_disconnected(client: TcpClient)
```

The listener owns and polls its clients. Do not call `poll()` on a client that
came from `client_connected`.

`start()` returns `ERR_ALREADY_IN_USE` if the listener is already running.
`stop()` closes all clients and releases their slots. `client_disconnected`
signals are delivered by subsequent `poll()` calls.

## Runnable example

`examples/echo.tscn` runs both sides in one scene. The script is split into
`# --- server ---` and `# --- client ---` sections, so each side is easy to
copy independently.

```sh
godot --path . res://examples/echo.tscn
```

In headless mode it prints `PASS` or `FAIL` and exits with a matching status
code:

```sh
godot --headless --path . res://examples/echo.tscn
```

## HTTP example

`examples/http_server.tscn` is a self-contained HTTP server:

```sh
godot --path . res://examples/http_server.tscn
```

It listens on `127.0.0.1:8080` and exposes:

- `GET /` — usage text
- `GET /headers` — method, path, query and all headers
- `POST /echo` — reads the body and echoes it
- `POST /json` — reads JSON and returns it formatted
- `GET /stream` — chunked streaming response
- `GET /sse` — Server-Sent Events
- `GET /big` — 1 MB response
- `GET /close` — response with `Connection: close`

Use any HTTP client to exercise the routes.

## HTTP API

### AsyncHttpServer

```gdscript
var server := AsyncHttpServer.new('0.0.0.0', 8080)
server.request_received.connect(_on_request)
server.start()

func _process(_delta: float) -> void:
    server.poll(2)
```

`AsyncHttpServer.new(host, port, tls_options := null, request_timeout_ms := 10_000, max_body := MAX_BODY, max_headers := MAX_HEADERS)`.
`request_received(request, response)` is emitted after the headers are parsed,
before the body is read.

### AsyncHttpServer.Request

- `method: StringName`
- `uri: AsyncHttpServer.Uri` (`uri.path`, `uri.query`, `uri.scheme`, ...)
- `protocol: String`
- `headers: AsyncHttpServer.Headers`
- `body: AsyncHttpServer.Body`

### AsyncHttpServer.Headers

Ordered and case-insensitive. Duplicates are preserved.

```gdscript
headers.get_value('content-type')
headers.get_all('cookie')
headers.find('content-type')
headers.has('content-length')
headers.has_token('connection', 'keep-alive')
headers.set_value('content-type', 'text/plain')
headers.add('set-cookie', 'a=1')
headers.remove('x-debug')
headers.keys()
headers.items()
headers.validate()

for header in headers: # insertion order, duplicates included
    print(header.key, ': ', header.value)
```

Iteration yields `Headers.Header` entries. Use `items()` when you need to
mutate the headers while looping, since it returns a copy of the entry list.

Header names and values are validated before responses are sent, rejecting
CR/LF injection and malformed names.

### AsyncHttpServer.Body

```gdscript
await request.body.read_some(64 * 1024, 5000)
await request.body.read_all(5000)
await request.body.discard(5000)
await request.body.get_text(5000)
await request.body.get_json(5000)
request.body.is_complete
request.body.framing   # NONE, CONTENT_LENGTH, CHUNKED
request.body.remaining # -1 for chunked
```

`read_some()` takes a max chunk size; every other helper takes only an optional
timeout, and the server body limit already caps the total. Timeout `-1` uses the
server request timeout. All of them return
`[Error, PackedByteArray/String/Variant?]`. The server never pre-reads the body.
If the handler responds without consuming it, the connection closes after the
response.

Chunked bodies return at most 64 KB per `read_some()` call. That is an internal
bound for parsing chunk framing, not a socket limit, so `max_size` may not be
reached in one call.

### AsyncHttpServer.Response

```gdscript
response.set_body_text('hello')
response.headers.set_value('content-type', 'text/plain')
response.send(200)
```

Streaming:

```gdscript
response.headers.set_value('content-type', 'text/plain')
response.send_headers(200)
response.write_text('chunk\n')
response.end()
```

- `send()` uses `Content-Length`.
- `send_headers()` without a length uses chunked on HTTP/1.1.
- `write()` and `write_text()` are queued and drained on `poll`; partial sends are retried.
- `send()`, `send_headers()`, `end()`, `write()` and `write_text()` return `Error`.
  `end()` requires `send_headers()` and returns `ERR_UNCONFIGURED` otherwise.
- `Response.body` is the raw payload buffer, while `request.body` is a streaming reader.
- `finished` is emitted only after all bytes are sent.
- `HEAD` suppresses the body but keeps `Content-Length`.
- `204` and `304` send no body and no `Content-Length`.

### AsyncHttpServer.SseStream

```gdscript
var sse := AsyncHttpServer.SseStream.new(response)
sse.start()
sse.send_event('hello', 'message', '1')
sse.comment('ping')
sse.close()
```

### Limits

- request line and header line: 8 KB
- header count: 10,000
- request body: 8 MB
- request timeout: 10 seconds by default

The header count and body size defaults can be overridden with the
`max_headers` and `max_body` constructor arguments.

Duplicate `Content-Length`, invalid `Content-Length`, and
`Transfer-Encoding` plus `Content-Length` are rejected.

## TLS

TCP and TLS share the same async API; the handshake is driven by `poll()`.

Server:

```gdscript
var key := CryptoKey.new()
key.load_from_file('res://server_key.pem')

var cert := X509Certificate.new()
cert.load_from_file('res://server_cert.pem')

var server_tls := TLSOptions.server(key, cert)
var listener := AsyncSocket.TcpListener.new('0.0.0.0', 8443, server_tls)
```

Client:

```gdscript
var client := AsyncSocket.TcpClient.new()
var error := await client.connect_to_host(
    'example.com',
    443,
    TLSOptions.client()
)
```

For a self-signed certificate:

```gdscript
var client_tls := TLSOptions.client(cert)
```

HTTP server:

```gdscript
var server := AsyncHttpServer.new('0.0.0.0', 8443, server_tls)
```

`client_connected` is emitted only after the TLS handshake completes. The
listener has a separate handshake timeout (10 seconds by default). Certificate
verification is on by default; use `TLSOptions.client_unsafe()` only in
development/tests.

## Example

### Server

```gdscript
func _ready() -> void:
    _server = AsyncSocket.TcpListener.new('0.0.0.0', 5000)
    _server.client_connected.connect(_on_client)
    _server.start()

func _on_client(client: AsyncSocket.TcpClient) -> void:
    var result: Array = await client.recv(11, 5000)
    if result[0] != OK:
        return
    client.send(result[1])
    client.disconnect_from_host()

func _process(_delta: float) -> void:
    _server.poll(2) # at most 2 ms; returns early when idle
```

### Client

```gdscript
func _ready() -> void:
    _client = AsyncSocket.TcpClient.new()
    _client.disconnected.connect(func() -> void: print('disconnected'))

    var error: int = await _client.connect_to_host('127.0.0.1', 5000)
    if error != OK:
        push_error(error_string(error))
        return

    var sent: Array = _client.send('hello world'.to_ascii_buffer())
    if sent[0] != OK:
        push_error(error_string(sent[0]))
        return

    var result: Array = await _client.recv(11, 5000)
    if result[0] == OK:
        print(result[1].get_string_from_ascii())

func _process(_delta: float) -> void:
    _client.poll(2)
```

### Sending a full buffer

`send()` may write only part of the buffer. Keep the offset and retry:

```gdscript
var offset := 0

func _process(_delta: float) -> void:
    client.poll(2)

    while offset < _pending.size():
        var result: Array = client.send(_pending.slice(offset))
        if result[0] != OK:
            break
        offset += result[1]
        if result[1] == 0:
            break # socket is full; retry next frame
```

## Poll budget

`poll(budget_ms)` uses the budget as a ceiling, not a target. It processes
pending accepts, reads, writes and timeouts until there is no more immediate
work, or until the budget runs out. An idle `poll(100)` returns almost
immediately.

`poll(0)` performs exactly one non-blocking pass.

## Tests

Core sockets:

```sh
godot --headless --path . res://tests/test_runner.tscn
```

HTTP server:

```sh
godot --headless --path . res://tests/http_test_runner.tscn
```

The suites share `tests/framework/test_runner.gd` and
`tests/framework/test_net.gd`. The core suite covers connect failures, echo,
timeouts, concurrent reads, peer closes, `recv_some`, stop/restart and signal
counts. The HTTP suite uses Godot's `HTTPRequest` node
for GET, POST, JSON, duplicate headers, 404, streaming, SSE and large responses.
Raw `TcpClient` cases cover chunked requests, pipelining, incremental SSE,
headers-before-body, `Connection: close`, limits, header validation and
HEAD/204/304. TLS coverage generates a self-signed certificate at runtime and
tests both the core socket and HTTPS.

Current counts: core **72**, HTTP **135**.

Note: Godot's `HTTPRequest` does not complete correctly for bodyless 204/304
responses without `Content-Length`; those are covered by the raw client. The
server response follows the RFC (bodyless, no `Content-Length` for 204).

## Packaging a release

`.gitattributes` marks everything outside `addons/` as `export-ignore`, so
`git archive` produces a clean, installable ZIP:

```sh
git archive --format=zip -o async_socket.zip HEAD
```

The archive contains `addons/async_socket/` only, which is exactly the layout
the Asset Store expects for an addon.
