# Async Socket

Single-threaded, poll-driven TCP, TLS and HTTP/1.1 for Godot 4.

No threads and no blocking calls. You call `poll()` from your game loop and use
`await` for connections, reads and writes.

## Installation

Install it from the Asset Store, or copy the `addons/async_socket/` folder into
your project. There is nothing to enable in **Project Settings > Plugins**.

## Quick start

Server:

```gdscript
var server: AsyncSocket.TcpListener

func _ready() -> void:
    server = AsyncSocket.TcpListener.new('0.0.0.0', 5000)
    server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
        var result: Array = await client.recv_some(1024, 5000)
        if result[0] == OK:
            client.send(result[1])
    )
    server.start()

func _process(_delta: float) -> void:
    server.poll(2)
```

Client:

```gdscript
var client := AsyncSocket.TcpClient.new()

func _ready() -> void:
    var error := await client.connect_to_host('127.0.0.1', 5000)
    if error == OK:
        client.send('hello'.to_ascii_buffer())

func _process(_delta: float) -> void:
    client.poll(2)
```

HTTP:

```gdscript
var server: AsyncHttpServer

func _ready() -> void:
    server = AsyncHttpServer.new('0.0.0.0', 8080)
    server.request_received.connect(
        func(request: AsyncHttpServer.Request, response: AsyncHttpServer.Response) -> void:
            response.send_text('hello')
    )
    server.start()

func _process(_delta: float) -> void:
    server.poll(2)
```

TLS is a `TLSOptions` argument on the client, the listener and the HTTP server.

## Features

- TCP client and listener with connect and read timeouts
- Optional TLS for clients, listeners and the HTTP server
- HTTP/1.1 server with streaming bodies, streaming responses and Server-Sent Events
- No connection cap: client slots grow on demand and are reused
- Typed, two scripts, no dependencies

## API

| Class | What it does |
|---|---|
| `AsyncSocket.TcpClient` | TCP/TLS client |
| `AsyncSocket.TcpListener` | Accepts connections and polls its clients |
| `AsyncHttpServer` | HTTP/1.1 server |
| `AsyncHttpServer.Options` | TLS, timeouts and request limits |
| `AsyncHttpServer.Request` / `.Response` | Request data and one-shot response |
| `AsyncHttpServer.Writer` | Streaming response writer |
| `AsyncHttpServer.Uri` | Request target, path and parsed query parameters |
| `AsyncHttpServer.Headers` | Ordered, case-insensitive headers |
| `AsyncHttpServer.Body` | Streaming request body reader |
| `AsyncHttpServer.SseStream` | Server-Sent Events helper |

Press **F1** in the editor and search for `AsyncSocket` or `AsyncHttpServer` for
the full reference. Every method, property and signal is documented in the
source.

## Requirements

Godot 4.7 or newer, GDScript. MIT licensed.

## Links

- [Source, examples and changelog](https://github.com/carabalonepaulo/async_socket)
- [MIT License](LICENSE.md)
