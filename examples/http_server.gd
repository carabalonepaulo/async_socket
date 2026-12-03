extends Node
## HTTP handler examples.
##
## In the repository, run:
##   godot --path . res://examples/http_server.tscn
##
## In the installed addon, attach this script to a Node.
##
## Then use any HTTP client against http://127.0.0.1:8080.
##
## Routes:
##   GET  /             one-shot text
##   GET  /health       one-shot JSON
##   GET  /empty        204 No Content
##   GET  /cached       304 Not Modified
##   GET  /head         HEAD demo (Content-Length without a body)
##   POST /users        JSON body + validation
##   POST /json         echo a JSON body back as JSON
##   POST /upload       streaming request body
##   GET  /stream       chunked streaming response
##   GET  /stream-fixed response with a known Content-Length
##   GET  /events       Server-Sent Events (10 events, then closes)
##   POST /slow-body    body timeout handling (2 s)
##   GET  /overflow     writer overflow (finalizes the response)
##   GET  /bad-header   invalid header (aborts and closes the connection)
##   GET  /hang         handler that never responds (handler timeout closes it)
##
## The handler timeout is 3 s so /hang does not wait long.


const PORT := 8080

var _server: AsyncHttpServer


func _ready() -> void:
    var options := AsyncHttpServer.Options.new()
    options.handler_timeout_ms = 3_000
    options.max_body = 4 * 1024 * 1024

    _server = AsyncHttpServer.new('0.0.0.0', PORT, options)
    _server.request_received.connect(_on_request)

    var error := _server.start()
    if error != OK:
        push_error('HTTP routes example failed to start: %s' % error_string(error))
        return

    print('[http] listening on http://127.0.0.1:%d' % PORT)


func _process(_delta: float) -> void:
    if _server != null:
        _server.poll(2)


func _on_request(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    print('[http] %s %s from %s' % [req.method, req.uri.path, req.remote_address])
    res.finished.connect(func() -> void:
        print('[http] %s %s finished' % [req.method, req.uri.path]))

    match req.uri.path:
        '/':
            res.send_text('hello')
        '/health':
            res.send_json({'ok': true, 'clients': _server.client_count})
        '/empty':
            res.send_status(204)
        '/cached':
            res.send_status(304)
        '/head':
            _head_demo(req, res)
        '/users':
            await _create_user(req, res)
        '/json':
            await _echo_json(req, res)
        '/upload':
            await _upload(req, res)
        '/stream':
            await _stream_chunked(req, res)
        '/stream-fixed':
            await _stream_fixed(req, res)
        '/events':
            await _events(req, res)
        '/slow-body':
            await _slow_body(req, res)
        '/overflow':
            _overflow(res)
        '/bad-header':
            _bad_header(res)
        '/hang':
            pass # never responds; the handler timeout aborts it
        _:
            res.send_text('not found', 404)


# --- one-shot ---------------------------------------------------------------

func _head_demo(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    if req.method == &'HEAD':
        res.send_text('body suppressed for HEAD')
    else:
        res.send_text('send HEAD to see Content-Length without a body')


func _create_user(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var parsed: Array = await req.body.get_json()
    if parsed[0] != OK:
        res.send_text('invalid json', 400)
        return

    var data: Variant = parsed[1]
    if typeof(data) != TYPE_DICTIONARY or not data.has('name'):
        res.send_text('name is required', 422)
        return

    res.send_json({'id': 1, 'name': data['name']}, 201)


# --- request body ------------------------------------------------------------

func _echo_json(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var parsed: Array = await req.body.get_json()
    if parsed[0] != OK:
        res.send_text('invalid json', 400)
        return
    res.send_json(parsed[1])

func _upload(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var total := 0

    while not req.body.is_complete:
        var chunk: Array = await req.body.read_some(16 * 1024)
        if chunk[0] != OK:
            res.send_text('upload failed', 400)
            return
        total += (chunk[1] as PackedByteArray).size()

    res.send_json({'bytes': total})


func _slow_body(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var body: Array = await req.body.get_text(2000)
    match body[0]:
        OK:
            res.send_text(body[1])
        ERR_TIMEOUT:
            res.send_text('body timeout', 408)
        _:
            res.send_text('body error', 400)


# --- streaming response ------------------------------------------------------

func _stream_chunked(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var writer := AsyncHttpServer.Writer.new(res)
    if writer.start(200, 'text/plain; charset=utf-8') != OK:
        return

    for i in 20:
        if writer.write_text('line %d\n' % i) != OK:
            return
        await get_tree().create_timer(0.05).timeout

    writer.end()


func _stream_fixed(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var parts := PackedStringArray(['a', 'b', 'c'])
    var size := 0
    for part in parts:
        size += part.to_utf8_buffer().size()

    res.headers.set_value('content-type', 'text/plain; charset=utf-8')
    res.headers.set_value('content-length', str(size))

    var writer := AsyncHttpServer.Writer.new(res)
    if writer.start(200) != OK:
        return

    for part in parts:
        if writer.write_text(part) != OK:
            return

    writer.end()


func _events(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
    var sse := AsyncHttpServer.SseStream.new(res)
    if sse.start() != OK:
        return

    var id := 0
    while sse.is_open and id < 10:
        if sse.send_event('tick %d' % id, 'tick', str(id)) != OK:
            break
        id += 1
        await get_tree().create_timer(0.5).timeout

    sse.close()


# --- failures ----------------------------------------------------------------

func _overflow(res: AsyncHttpServer.Response) -> void:
    res.headers.set_value('content-length', '4')

    var writer := AsyncHttpServer.Writer.new(res)
    if writer.start(200) != OK:
        return

    writer.write_text('abcd')
    if writer.write_text('e') != OK:
        return # overflow finalizes the response


func _bad_header(res: AsyncHttpServer.Response) -> void:
    res.headers.set_value('Bad Name', 'x')
    res.send_text('never sent')
