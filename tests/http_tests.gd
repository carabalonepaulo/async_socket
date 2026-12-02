extends TestRunner


var _server: AsyncHttpServer
var _port := 0


func _run_all() -> void:
	await _test('GET', _test_get)
	await _test('POST echo', _test_echo)
	await _test('POST json', _test_json)
	await _test('duplicate request headers', _test_headers)
	await _test('404', _test_not_found)
	await _test('streaming response', _test_stream)
	await _test('SSE response', _test_sse)
	await _test('large response', _test_large)


func _before_test() -> void:
	_port = TestNet.free_port()
	_server = AsyncHttpServer.new(_port, 16)
	_server.request_received.connect(_on_request)

	var error := _server.start()
	_check(error == OK, 'HTTP server started')
	_track(_server)
	await _pump(1)


func _on_request(req: HttpRequest, res: HttpResponse) -> void:
	match req.uri.path:
		'/echo':
			var body: Array = await req.body.get_text(65536, 5000)
			if body[0] != OK:
				res.send(400)
				return
			res.set_body_text(body[1])
			res.send(200)
		'/json':
			var body: Array = await req.body.get_json(65536, 5000)
			if body[0] != OK:
				res.send(400)
				return
			res.set_body_text(str(body[1]))
			res.send(200)
		'/headers':
			res.set_body_text(str(req.headers.get_all('x-test').size()))
			res.send(200)
		'/stream':
			res.headers.set_value('content-type', 'text/plain')
			if res.send_headers(200) != OK:
				return
			res.write('a'.to_utf8_buffer())
			res.write('b'.to_utf8_buffer())
			res.end()
		'/sse':
			var sse := SseStream.new(res)
			if sse.start() != OK:
				return
			sse.send_event('one', 'message', '1')
			sse.send_event('two', 'message', '2')
			sse.close()
		'/big':
			var data := PackedByteArray()
			data.resize(256 * 1024)
			data.fill(65)
			res.headers.set_value('content-type', 'application/octet-stream')
			res.body = data
			res.send(200)
		'/':
			res.headers.set_value('content-type', 'text/plain')
			res.set_body_text('hello')
			res.send(200)
		_:
			res.send(404)


func _request(
	path: String,
	method: int = HTTPClient.METHOD_GET,
	headers := PackedStringArray(),
	data := ''
) -> Array:
	var request := HTTPRequest.new()
	request.accept_gzip = false
	request.timeout = 5.0
	add_child(request)

	var error := request.request('http://127.0.0.1:%d%s' % [_port, path], headers, method, data)
	if error != OK:
		request.queue_free()
		_check(false, 'HTTPRequest failed: %s' % error_string(error))
		return [HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray()]

	var result: Array = await request.request_completed
	request.queue_free()
	return result


func _body_text(result: Array) -> String:
	return (result[3] as PackedByteArray).get_string_from_utf8()


func _has_header(result: Array, name: String) -> bool:
	var headers: PackedStringArray = result[2]
	var prefix := name.to_lower() + ':'
	for header in headers:
		if header.to_lower().begins_with(prefix):
			return true
	return false


func _test_get() -> void:
	var result := await _request('/')
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'GET result is success')
	_check(result[1] == 200, 'GET status is 200')
	_check(_body_text(result) == 'hello', 'GET body is hello')
	_check(_has_header(result, 'content-type'), 'GET has content-type')


func _test_echo() -> void:
	var result := await _request(
		'/echo',
		HTTPClient.METHOD_POST,
		PackedStringArray(['Content-Type: text/plain']),
		'olá mundo'
	)
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'POST result is success')
	_check(result[1] == 200, 'POST status is 200')
	_check(_body_text(result) == 'olá mundo', 'POST body round-trips as UTF-8')


func _test_json() -> void:
	var result := await _request(
		'/json',
		HTTPClient.METHOD_POST,
		PackedStringArray(['Content-Type: application/json']),
		'{"a":1}'
	)
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'JSON result is success')
	_check(result[1] == 200, 'JSON status is 200')

	var parsed = JSON.parse_string(_body_text(result))
	_check(parsed is Dictionary and parsed.get('a') == 1, 'JSON body round-trips')


func _test_headers() -> void:
	var result := await _request(
		'/headers',
		HTTPClient.METHOD_GET,
		PackedStringArray(['X-Test: one', 'X-Test: two'])
	)
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'headers request succeeded')
	_check(_body_text(result) == '2', 'duplicate request headers are preserved')


func _test_not_found() -> void:
	var result := await _request('/missing')
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, '404 result is success')
	_check(result[1] == 404, 'unknown path returns 404')


func _test_stream() -> void:
	var result := await _request('/stream')
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'stream result is success')
	_check(result[1] == 200, 'stream status is 200')
	_check(_body_text(result) == 'ab', 'streamed chunks are decoded')


func _test_sse() -> void:
	var result := await _request('/sse')
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'SSE result is success')
	_check(result[1] == 200, 'SSE status is 200')

	var text := _body_text(result)
	_check(text.find('event: message') != -1, 'SSE includes event field')
	_check(text.find('data: one') != -1, 'SSE includes first event')
	_check(text.find('data: two') != -1, 'SSE includes second event')


func _test_large() -> void:
	var result := await _request('/big')
	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'large result is success')
	_check(result[1] == 200, 'large status is 200')
	_check((result[3] as PackedByteArray).size() == 256 * 1024, 'large response body has full size')
