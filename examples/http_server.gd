extends Node
## Async HTTP server example.
##
## Run:
##   godot --path . res://examples/http_server.tscn
##
## Then use any HTTP client against http://127.0.0.1:8080.


const PORT := 8080
const CAPACITY := 128

var _server: AsyncHttpServer


func _ready() -> void:
	_server = AsyncHttpServer.new(PORT, CAPACITY)
	_server.request_received.connect(_on_request)

	var error := _server.start()
	if error != OK:
		push_error('HTTP example failed to start: %s' % error_string(error))
		return

	print('[http] listening on http://127.0.0.1:%d' % PORT)


func _on_request(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
	match req.uri.path:
		'/':
			res.headers.set_value('content-type', 'text/plain; charset=utf-8')
			res.set_body_text(
				'AsyncSocket HTTP example\n\n'
				+ 'GET  /headers\n'
				+ 'POST /echo\n'
				+ 'POST /json\n'
				+ 'GET  /stream\n'
				+ 'GET  /sse\n'
				+ 'GET  /big\n'
				+ 'GET  /close\n'
			)
			res.send(200)

		'/headers':
			res.headers.set_value('content-type', 'text/plain; charset=utf-8')
			res.set_body_text(_headers_text(req))
			res.send(200)

		'/echo':
			var body: Array = await req.body.get_text(1_048_576, 5000)
			if body[0] != OK:
				res.send(400)
				return
			res.headers.set_value('content-type', 'text/plain; charset=utf-8')
			res.set_body_text(body[1])
			res.send(200)

		'/json':
			var body: Array = await req.body.get_json(1_048_576, 5000)
			if body[0] != OK:
				res.send(400)
				return
			res.headers.set_value('content-type', 'application/json')
			res.set_body_text(JSON.stringify(body[1]))
			res.send(200)

		'/stream':
			res.headers.set_value('content-type', 'text/plain; charset=utf-8')
			if res.send_headers(200) != OK:
				return
			for i in 5:
				if res.write(('line %d\n' % i).to_utf8_buffer()) != OK:
					return
				await get_tree().create_timer(0.25).timeout
			res.end()

		'/sse':
			var sse := AsyncHttpServer.SseStream.new(res)
			if sse.start() != OK:
				return
			for i in 5:
				if sse.send_event('tick %d' % i, 'tick', str(i)) != OK:
					return
				await get_tree().create_timer(0.5).timeout
			sse.close()

		'/big':
			var data := PackedByteArray()
			data.resize(1024 * 1024)
			data.fill(65)
			res.headers.set_value('content-type', 'application/octet-stream')
			res.body = data
			res.send(200)

		'/close':
			res.headers.set_value('connection', 'close')
			res.set_body_text('connection closed by response')
			res.send(200)

		_:
			res.headers.set_value('content-type', 'text/plain; charset=utf-8')
			res.set_body_text('not found')
			res.send(404)


func _headers_text(req: AsyncHttpServer.Request) -> String:
	var lines := PackedStringArray()
	lines.append('method: %s' % req.method)
	lines.append('path: %s' % req.uri.path)
	lines.append('query: %s' % req.uri.query)
	lines.append('protocol: %s' % req.protocol)
	lines.append('')

	for key in req.headers.keys():
		for value in req.headers.get_all(key):
			lines.append('%s: %s' % [key, value])

	return '\n'.join(lines)


func _process(_delta: float) -> void:
	if _server != null:
		_server.poll(2)
