# Async Socket

Single-threaded, poll-driven TCP sockets for Godot 4.7.

No threads, no blocking calls. You call `poll()` from your normal game loop;
the game keeps running while connections, reads and writes progress. Async
functions only advance while `poll()` is running.

## TcpClient

```gdscript
# Connect and wait for the poll-driven result.
func connect_to_host(host: String, port: int, timeout_ms: int = 5000) -> Error

# Wrap an already connected StreamPeerTCP. Returns null if it is not connected.
static func from_stream(stream: StreamPeerTCP) -> TcpClient

# Request a disconnect. The disconnected signal is emitted by the next poll().
func disconnect_from_host() -> Error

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
func _init(host: String, port: int, cap: int)
func start() -> Error
func stop() -> void
func poll(budget_ms: int = 0) -> void
var is_listening: bool
var client_count: int
var host: String
var port: int
var capacity: int

signal client_connected(client: TcpClient)
signal client_disconnected(client: TcpClient)
```

The listener owns and polls its clients. Do not call `poll()` on a client that
came from `client_connected`.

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

## Example

### Server

```gdscript
func _ready() -> void:
    _server = AsyncSocket.TcpListener.new('0.0.0.0', 5000, 512)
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
timeouts, concurrent reads, peer closes, `recv_some`, listener capacity,
stop/restart and signal counts. The HTTP suite uses Godot's `HTTPRequest` node
for GET, POST, JSON, duplicate headers, 404, streaming, SSE and large responses.
Raw `TcpClient` cases cover chunked requests, pipelining, incremental SSE,
headers-before-body and `Connection: close`.
