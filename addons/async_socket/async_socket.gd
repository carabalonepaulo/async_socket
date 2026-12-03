## Asynchronous, single-threaded TCP sockets driven by [code]TcpListener.poll()[/code]
## and [code]TcpClient.poll()[/code].
##
## Nothing here uses threads or blocking calls. Async functions only advance
## while [code]poll()[/code] is running, so call it from your main loop.
class_name AsyncSocket
extends Object


## A TCP or TLS client driven by [method poll].
##
## Await [method connect_to_host], then call [method poll] every frame. The
## connection only advances while [code]poll()[/code] is running.
class TcpClient extends RefCounted:
    ## Emitted once the connection (and TLS handshake, if any) is ready.
    signal connected
    ## Emitted by [method poll] after the connection closes.
    signal disconnected

    ## Connection states reported by [member state].
    ##
    ## [code]CLOSED[/code], [code]CONNECTING[/code], [code]CONNECTED[/code],
    ## [code]CLOSING[/code] and [code]ERROR[/code].
    enum State { CLOSED, CONNECTING, CONNECTED, CLOSING, ERROR }

    ## Default connect timeout used by [method connect_to_host].
    const DEFAULT_CONNECT_TIMEOUT_MS := 5000

    signal _connect_done(error: Error)
    signal _recv_done(result: Array)

    ## True while the socket is connected and ready for I/O.
    var is_connected_to_host: bool:
        get: return _state == State.CONNECTED

    ## Current connection state, one of [enum State].
    var state: State:
        get: return _state

    ## Remote address. Cached, so it is still available after disconnecting.
    var peer_address: String:
        get: return _peer_address

    ## Remote port. Cached, so it is still available after disconnecting.
    var peer_port: int:
        get: return _peer_port

    var _tcp: StreamPeerTCP
    var _tls: StreamPeerTLS
    var _stream: StreamPeer
    var _tls_options: TLSOptions
    var _host := ''
    var _peer_address := ''
    var _peer_port := 0
    var _tls_handshaking := false
    var _state: State = State.CLOSED
    var _connected_emitted := false
    var _disconnected_emitted := false

    var _connecting := false
    var _connect_timeout_ms := -1
    var _connect_started_ms := -1

    var _recv_pending := false
    var _recv_some := false
    var _recv_size := 0
    var _recv_timeout_ms := -1
    var _recv_started_ms := -1


    func _init() -> void:
        _tcp = StreamPeerTCP.new()
        _stream = _tcp


    ## Wraps an already connected [StreamPeerTCP].
    ## Returns null if the stream is not connected.
    static func from_stream(stream: StreamPeerTCP) -> TcpClient:
        if stream == null:
            return null

        if stream.get_status() != StreamPeerTCP.Status.STATUS_CONNECTED:
            stream.disconnect_from_host()
            return null

        stream.set_no_delay(true)

        var client := TcpClient.new()
        client._tcp = stream
        client._stream = stream
        client._state = State.CONNECTED
        client._connected_emitted = true
        client._peer_address = stream.get_connected_host()
        client._peer_port = stream.get_connected_port()
        return client


    ## Wraps an already connected [StreamPeerTLS].
    ## Returns null if the stream is not connected.
    static func from_tls_stream(stream: StreamPeerTLS) -> TcpClient:
        if stream == null:
            return null

        if stream.get_status() != StreamPeerTLS.STATUS_CONNECTED:
            stream.disconnect_from_stream()
            return null

        var client := TcpClient.new()
        client._tls = stream
        client._tcp = stream.get_stream() as StreamPeerTCP
        client._stream = stream
        client._state = State.CONNECTED
        client._connected_emitted = true

        if client._tcp != null:
            client._tcp.set_no_delay(true)
            client._peer_address = client._tcp.get_connected_host()
            client._peer_port = client._tcp.get_connected_port()

        return client


    ## Connects to [param host]:[param port] and awaits the result.
    ##
    ## Pass [param tls_options] to perform a TLS handshake after TCP connects.
    ## A [param timeout_ms] of [code]-1[/code] disables the connect timeout.
    ## Returns [constant OK] on success or an [enum Error] code. The
    ## connection only advances while [method poll] runs.
    func connect_to_host(
        host: String,
        port: int,
        tls_options: TLSOptions = null,
        timeout_ms: int = DEFAULT_CONNECT_TIMEOUT_MS
    ) -> Error:
        if _state == State.CONNECTING or _state == State.CONNECTED or _state == State.CLOSING:
            return ERR_ALREADY_IN_USE
        if _recv_pending:
            return ERR_BUSY

        _tcp = StreamPeerTCP.new()
        _tls = null
        _stream = _tcp
        _tls_options = tls_options
        _host = host
        _peer_address = ''
        _peer_port = 0
        _tls_handshaking = false
        _state = State.CONNECTING
        _connected_emitted = false
        _disconnected_emitted = false
        _connecting = true
        _connect_timeout_ms = timeout_ms
        _connect_started_ms = -1
        _recv_pending = false
        _recv_started_ms = -1

        var error := _tcp.connect_to_host(host, port)
        if error != OK:
            _state = State.ERROR
            _connecting = false
            return error

        return await _connect_done


    ## Requests a disconnect. [signal disconnected] is emitted by the next
    ## poll(). This call does not wait for it.
    func disconnect_from_host() -> void:
        if _state == State.CLOSED or _state == State.CLOSING:
            return

        _state = State.CLOSING
        _disconnect_stream()


    ## Sends as much of [param buffer] as possible right now.
    ## Returns [code][Error, bytes_written][/code]. Partial sends are normal;
    ## retry the rest later. [code]ERR_BUSY[/code] means the socket is not
    ## writable at this moment.
    func send(buffer: PackedByteArray) -> Array:
        if _state != State.CONNECTED:
            return [ERR_UNAVAILABLE, 0]
        if buffer.is_empty():
            return [OK, 0]

        var result := _stream.put_partial_data(buffer)
        if result[0] != OK and result[0] != ERR_BUSY:
            _state = State.ERROR
            _disconnect_stream()
        return result


    ## Waits for exactly [param size] bytes.
    ## Returns [code][OK, PackedByteArray][/code] or [code][error, null][/code].
    ## Bytes are only consumed when the full size is available, so a timeout
    ## leaves the buffer intact. A timeout of -1 disables the timeout.
    func recv(size: int, timeout_ms: int = -1) -> Array:
        if size < 0:
            return [ERR_INVALID_PARAMETER, null]
        if size == 0:
            return [OK, PackedByteArray()]
        if _state != State.CONNECTED:
            return [ERR_UNAVAILABLE, null]
        if _recv_pending:
            return [ERR_BUSY, null]

        _recv_pending = true
        _recv_some = false
        _recv_size = size
        _recv_timeout_ms = timeout_ms
        _recv_started_ms = -1
        return await _recv_done


    ## Waits for at least one byte, up to [param max_size].
    ## Returns [code][OK, PackedByteArray][/code] or [code][error, null][/code].
    ## A timeout of -1 disables the timeout.
    func recv_some(max_size: int, timeout_ms: int = -1) -> Array:
        if max_size < 0:
            return [ERR_INVALID_PARAMETER, null]
        if max_size == 0:
            return [OK, PackedByteArray()]
        if _state != State.CONNECTED:
            return [ERR_UNAVAILABLE, null]
        if _recv_pending:
            return [ERR_BUSY, null]

        _recv_pending = true
        _recv_some = true
        _recv_size = max_size
        _recv_timeout_ms = timeout_ms
        _recv_started_ms = -1
        return await _recv_done


    ## Advances this client by at most [param budget_ms] milliseconds.
    ## A budget of 0 performs a single non-blocking pass.
    func poll(budget_ms: int = 0) -> void:
        if budget_ms <= 0:
            _poll(Time.get_ticks_msec(), 0)
            return

        var start := Time.get_ticks_msec()

        while true:
            var now := Time.get_ticks_msec()
            var elapsed := now - start

            if elapsed >= budget_ms:
                return

            if not _poll(now, budget_ms - elapsed):
                return


    ## One processing pass. Returns true when more immediate work may exist.
    ## [param now_ms] is injectable so tests can control timeouts.
    func _poll(now_ms: int, _budget_ms: int = 0) -> bool:
        match _state:
            State.CONNECTING:
                return _poll_connecting(now_ms)
            State.CONNECTED:
                return _poll_connected(now_ms)
            State.CLOSING:
                return _poll_closing()
            State.ERROR:
                return _poll_error()
            _:
                return false


    func _poll_connecting(now_ms: int) -> bool:
        if _tls_handshaking:
            return _poll_tls_handshaking(now_ms)

        _tcp.poll()
        var status := _tcp.get_status()

        if status == StreamPeerTCP.Status.STATUS_CONNECTED:
            _tcp.set_no_delay(true)

            if _tls_options != null:
                _start_tls_handshake()
                return true

            _finish_connect()
            return true

        if status == StreamPeerTCP.Status.STATUS_NONE or status == StreamPeerTCP.Status.STATUS_ERROR:
            _fail_connect(ERR_CANT_CONNECT)
            return true

        return _check_connect_timeout(now_ms)


    func _start_tls_handshake() -> void:
        _tls = StreamPeerTLS.new()
        _stream = _tls
        _tls_handshaking = true

        var error := _tls.connect_to_stream(_tcp, _host, _tls_options)
        if error != OK:
            _fail_connect(ERR_CANT_CONNECT)


    func _poll_tls_handshaking(now_ms: int) -> bool:
        _tls.poll()

        match _tls.get_status():
            StreamPeerTLS.STATUS_CONNECTED:
                _finish_connect()
                return true
            StreamPeerTLS.STATUS_HANDSHAKING:
                return _check_connect_timeout(now_ms)
            _:
                _fail_connect(ERR_CONNECTION_ERROR)
                return true


    func _check_connect_timeout(now_ms: int) -> bool:
        if _connect_started_ms < 0:
            _connect_started_ms = now_ms

        if _connect_timeout_ms >= 0 and now_ms - _connect_started_ms >= _connect_timeout_ms:
            _fail_connect(ERR_TIMEOUT)
            return true

        return false


    func _finish_connect() -> void:
        _state = State.CONNECTED
        _connected_emitted = true
        _connecting = false
        _tls_handshaking = false
        _connect_started_ms = -1
        if _tcp != null:
            _peer_address = _tcp.get_connected_host()
            _peer_port = _tcp.get_connected_port()
        connected.emit()
        _connect_done.emit(OK)


    func _fail_connect(error: Error) -> void:
        _disconnect_stream()
        _state = State.ERROR
        _connecting = false
        _tls_handshaking = false
        _connect_started_ms = -1
        _connect_done.emit(error)


    func _disconnect_stream() -> void:
        if _tls != null:
            _tls.disconnect_from_stream()
        if _tcp != null:
            _tcp.disconnect_from_host()


    func _poll_connected(now_ms: int) -> bool:
        var connected := false
        var closed := false
        var close_state := State.ERROR

        if _tls != null:
            _tls.poll()
            var status := _tls.get_status()
            connected = status == StreamPeerTLS.STATUS_CONNECTED
            closed = (
                status == StreamPeerTLS.STATUS_DISCONNECTED
                or status == StreamPeerTLS.STATUS_ERROR
                or status == StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH
            )
            if status == StreamPeerTLS.STATUS_DISCONNECTED:
                close_state = State.CLOSED
        else:
            _tcp.poll()
            var status := _tcp.get_status()
            connected = status == StreamPeerTCP.Status.STATUS_CONNECTED
            closed = status == StreamPeerTCP.Status.STATUS_NONE or status == StreamPeerTCP.Status.STATUS_ERROR
            if status == StreamPeerTCP.Status.STATUS_NONE:
                close_state = State.CLOSED

        if _recv_pending:
            var available := 0
            if connected:
                available = _stream.get_available_bytes()

            if _recv_started_ms < 0:
                _recv_started_ms = now_ms

            if _recv_some:
                if available > 0:
                    var amount := mini(available, _recv_size)
                    var result := _stream.get_partial_data(amount)
                    if result[0] != OK:
                        _fail_connection(result[0], State.ERROR)
                        return true
                    _complete_recv(result)
                    return true
            elif available >= _recv_size:
                var result := _stream.get_partial_data(_recv_size)
                if result[0] != OK:
                    _fail_connection(result[0], State.ERROR)
                    return true
                _complete_recv(result)
                return true

            if closed:
                _fail_connection(ERR_CONNECTION_ERROR, close_state)
                return true

            if _recv_timeout_ms >= 0 and now_ms - _recv_started_ms >= _recv_timeout_ms:
                _fail_recv(ERR_TIMEOUT)
                return true

            return false

        if closed:
            _fail_connection(ERR_CONNECTION_ERROR, close_state)
            return true

        return false


    func _poll_closing() -> bool:
        if _connecting:
            _connecting = false
            _connect_started_ms = -1
            _connect_done.emit(ERR_CONNECTION_ERROR)

        _fail_recv(ERR_UNAVAILABLE)
        _disconnect_stream()

        _state = State.CLOSED

        if _connected_emitted and not _disconnected_emitted:
            _disconnected_emitted = true
            disconnected.emit()

        return true


    func _poll_error() -> bool:
        var did_work := false

        if _connecting:
            _connecting = false
            _connect_started_ms = -1
            _connect_done.emit(ERR_CONNECTION_ERROR)
            did_work = true

        if _recv_pending:
            _fail_recv(ERR_CONNECTION_ERROR)
            did_work = true

        if _connected_emitted and not _disconnected_emitted:
            _disconnected_emitted = true
            disconnected.emit()
            did_work = true

        return did_work


    func _complete_recv(result: Array) -> void:
        _recv_pending = false
        _recv_started_ms = -1
        _recv_done.emit(result)


    func _fail_recv(error: Error) -> void:
        if not _recv_pending:
            return
        _complete_recv([error, null])


    func _fail_connection(error: Error, new_state: int = State.ERROR) -> void:
        if _state != State.CONNECTED:
            return

        _state = new_state
        _disconnect_stream()

        _fail_recv(error)

        if _connected_emitted and not _disconnected_emitted:
            _disconnected_emitted = true
            disconnected.emit()


## Accepts incoming connections and polls every client it owns.
##
## Do not call [code]TcpClient.poll()[/code] on a client that came from
## [signal client_connected]: the listener polls it.
class TcpListener extends RefCounted:
    ## Emitted when a connection is ready. With TLS, only after the handshake.
    signal client_connected(client: TcpClient)
    ## Emitted by [method poll] after a client closes or is stopped.
    signal client_disconnected(client: TcpClient)

    ## True between [method start] and [method stop].
    var is_listening: bool:
        get: return _listener != null

    ## Number of connected clients.
    var client_count: int:
        get: return _clients.size() - _free_indices.size()

    ## Host passed to the constructor.
    var host: String:
        get: return _host

    ## Port passed to the constructor.
    var port: int:
        get: return _port

    ## Allocated client slots. Grows on demand; disconnected slots are reused.
    var capacity: int:
        get: return _clients.size()

    const INITIAL_CAPACITY := 16
    ## Default TLS handshake timeout used by the constructor.
    const DEFAULT_HANDSHAKE_TIMEOUT_MS := 10_000

    var _listener: TCPServer
    var _host: String
    var _port: int
    var _clients: Array[TcpClient] = []
    var _free_indices: Array[int] = []
    var _pending_closed: Array = []
    var _tls_options: TLSOptions
    var _handshake_timeout_ms: int
    var _pending_tls: Array = []


    ## Creates a listener. Call [method start] to bind and listen.
    ##
    ## [param handshake_timeout_ms] limits TLS handshakes; [code]-1[/code]
    ## disables it.
    func _init(
        host: String,
        port: int,
        tls_options: TLSOptions = null,
        handshake_timeout_ms: int = DEFAULT_HANDSHAKE_TIMEOUT_MS
    ) -> void:
        _host = host
        _port = port
        _clients = []
        _clients.resize(INITIAL_CAPACITY)
        _free_indices = []
        for i in range(INITIAL_CAPACITY - 1, -1, -1):
            _free_indices.append(i)
        _pending_closed = []
        _tls_options = tls_options
        _handshake_timeout_ms = handshake_timeout_ms
        _pending_tls = []


    ## Starts listening. Returns [code]ERR_ALREADY_IN_USE[/code] if it is
    ## already listening.
    func start() -> Error:
        if _listener != null:
            return ERR_ALREADY_IN_USE

        var listener := TCPServer.new()
        var error := listener.listen(_port, _host)
        if error != OK:
            return error

        _listener = listener
        return OK


    ## Stops listening and closes every client. Disconnect signals are emitted
    ## by subsequent poll() calls.
    func stop() -> void:
        if _listener != null:
            _listener.stop()
            _listener = null

        for entry in _pending_tls:
            var tls: StreamPeerTLS = entry['tls']
            if tls != null:
                tls.disconnect_from_stream()
            _free_indices.append(entry['idx'])
        _pending_tls.clear()

        for i in _clients.size():
            var client: TcpClient = _clients[i]
            if client == null:
                continue
            _clients[i] = null
            _free_indices.append(i)
            _pending_closed.append(client)
            client.disconnect_from_host()


    ## Advances the listener and all of its clients by at most [param budget_ms]
    ## milliseconds. A budget of 0 performs a single non-blocking pass.
    func poll(budget_ms: int = 0) -> void:
        if budget_ms <= 0:
            _poll(Time.get_ticks_msec(), 0)
            return

        var start := Time.get_ticks_msec()

        while true:
            var now := Time.get_ticks_msec()
            var elapsed := now - start

            if elapsed >= budget_ms:
                return

            if not _poll(now, budget_ms - elapsed):
                return


    func _poll(now_ms: int, budget_ms: int = 0) -> bool:
        var did_work := false
        var deadline := -1
        if budget_ms > 0:
            deadline = Time.get_ticks_msec() + budget_ms

        if _listener != null:
            while _listener.is_connection_available():
                _accept_conn(now_ms)
                did_work = true
                if deadline != -1 and Time.get_ticks_msec() >= deadline:
                    return true

        if not _pending_tls.is_empty():
            if _poll_tls_handshakes(now_ms, deadline):
                did_work = true

        for i in _clients.size():
            var client: TcpClient = _clients[i]
            if client == null:
                continue

            if client._poll(now_ms, 0):
                did_work = true

            if _clients[i] == client:
                var state := client.state
                if state == TcpClient.State.CLOSED or state == TcpClient.State.ERROR:
                    _clients[i] = null
                    _free_indices.append(i)
                    client_disconnected.emit(client)
                    did_work = true

            if deadline != -1 and Time.get_ticks_msec() >= deadline:
                return true

        if not _pending_closed.is_empty():
            did_work = true
            _flush_pending_closed(now_ms)

        return did_work


    func _accept_conn(now_ms: int) -> void:
        var stream := _listener.take_connection()
        if stream == null:
            return

        var idx: int

        if _free_indices.is_empty():
            idx = _clients.size()
            _clients.append(null)
        else:
            idx = _free_indices.pop_back()

        if _tls_options != null:
            var tls := StreamPeerTLS.new()
            var error := tls.accept_stream(stream, _tls_options)
            if error != OK:
                stream.disconnect_from_host()
                _free_indices.append(idx)
                return

            _pending_tls.append({
                'tls': tls,
                'idx': idx,
                'started_ms': now_ms,
            })
            return

        var client := TcpClient.from_stream(stream)
        if client == null:
            _free_indices.push_back(idx)
            return

        _clients[idx] = client
        client_connected.emit(client)


    func _poll_tls_handshakes(now_ms: int, deadline: int) -> bool:
        var did_work := false

        for i in range(_pending_tls.size() - 1, -1, -1):
            if i >= _pending_tls.size():
                break

            var entry: Dictionary = _pending_tls[i]
            var tls: StreamPeerTLS = entry['tls']
            var idx: int = entry['idx']

            tls.poll()
            var status := tls.get_status()

            if status == StreamPeerTLS.STATUS_CONNECTED:
                _pending_tls.remove_at(i)
                var client := TcpClient.from_tls_stream(tls)
                if client == null:
                    tls.disconnect_from_stream()
                    _free_indices.push_back(idx)
                else:
                    _clients[idx] = client
                    client_connected.emit(client)
                did_work = true
            elif status == StreamPeerTLS.STATUS_HANDSHAKING:
                if _handshake_timeout_ms >= 0 and now_ms - int(entry['started_ms']) >= _handshake_timeout_ms:
                    _pending_tls.remove_at(i)
                    tls.disconnect_from_stream()
                    _free_indices.push_back(idx)
                    did_work = true
            else:
                _pending_tls.remove_at(i)
                tls.disconnect_from_stream()
                _free_indices.push_back(idx)
                did_work = true

            if deadline != -1 and Time.get_ticks_msec() >= deadline:
                return true

        return did_work


    func _flush_pending_closed(now_ms: int) -> void:
        var pending := _pending_closed
        _pending_closed = []

        for client in pending:
            if client == null:
                continue
            client._poll(now_ms, 0)
            client_disconnected.emit(client)
