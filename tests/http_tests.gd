extends TestRunner


var _server: AsyncHttpServer
var _port := 0
var _tls_server_options: TLSOptions
var _tls_client_options: TLSOptions


func _run_all() -> void:
	_setup_tls()

	await _test('GET', _test_get)
	await _test('POST echo', _test_echo)
	await _test('POST json', _test_json)
	await _test('duplicate request headers', _test_headers)
	await _test('404', _test_not_found)
	await _test('streaming response', _test_stream)
	await _test('SSE response', _test_sse)
	await _test('large response', _test_large)
	await _test('chunked request', _test_chunked_request)
	await _test('pipelined requests', _test_pipelined)
	await _test('SSE incremental', _test_sse_incremental)
	await _test('headers before body', _test_headers_before_body)
	await _test('Expect 100-continue', _test_expect_continue)
	await _test('connection close', _test_connection_close)
	await _test('HTTP version', _test_http_version)
	await _test('header timeout', _test_header_timeout)
	await _test('limits and framing', _test_limits)
	await _test('header validation', _test_header_validation)
	await _test('header iteration', _test_header_iteration)
	await _test('negative sizes', _test_negative_sizes)
	await _test('query parameters', _test_query_params)
	await _test('remote address', _test_remote_address)
	await _test('send helpers', _test_send_helpers)
	await _test('writer', _test_writer)
	await _test('abort closes connection', _test_abort_closes)
	await _test('handler timeout', _test_handler_timeout)
	await _test('writer overflow', _test_writer_overflow)
	await _test('HEAD/204/304', _test_no_body)
	await _test('TLS socket', _test_tls_socket)
	await _test('TLS HTTP', _test_tls_http)


func _before_test() -> void:
	_port = TestNet.free_port()
	var options := AsyncHttpServer.Options.new()
	options.io_timeout_ms = 1000
	_server = AsyncHttpServer.new('127.0.0.1', _port, options)
	_server.request_received.connect(_on_request)

	var error := _server.start()
	_check(error == OK, 'HTTP server started')
	_track(_server)
	await _pump(1)


func _on_request(req: AsyncHttpServer.Request, res: AsyncHttpServer.Response) -> void:
	match req.uri.path:
		'/echo':
			var body: Array = await req.body.get_text(5000)
			if body[0] != OK:
				res.send_status(400)
				return
			res.send_text(body[1])
		'/json':
			var body: Array = await req.body.get_json(5000)
			if body[0] != OK:
				res.send_status(400)
				return
			res.send_text(str(body[1]))
		'/headers':
			res.send_text(str(req.headers.get_all('x-test').size()))
		'/remote':
			res.send_text('%s:%d' % [req.remote_address, req.remote_port])
		'/text':
			res.send_text('hello')
		'/json_out':
			res.send_json({'ok': true})
		'/bad-header':
			res.headers.set_value('Bad Name', 'x')
			res.send_text('x')
		'/hang':
			return
		'/writer-overflow':
			res.headers.set_value('content-length', '2')
			var writer := AsyncHttpServer.Writer.new(res)
			if writer.start(200) != OK:
				return
			writer.write_text('ab')
			writer.write_text('c')
		'/stream':
			var writer := AsyncHttpServer.Writer.new(res)
			if writer.start(200, 'text/plain') != OK:
				return
			writer.write_text('a')
			writer.write_text('b')
			writer.end()
		'/sse':
			var sse := AsyncHttpServer.SseStream.new(res)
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
			res.send(data)
		'/headers_only':
			res.send_text('headers only')
		'/sse_delayed':
			var sse := AsyncHttpServer.SseStream.new(res)
			if sse.start() != OK:
				return
			sse.send_event('one', 'message', '1')
			await get_tree().create_timer(0.3).timeout
			sse.send_event('two', 'message', '2')
			sse.close()
		'/close':
			res.headers.set_value('connection', 'close')
			res.send_text('bye')
		'/no-content':
			res.send_status(204)
		'/not-modified':
			res.send_status(304)
		'/':
			res.send_text('hello')
		_:
			res.send_status(404)


func _request(
	path: String,
	method: int = HTTPClient.METHOD_GET,
	headers := PackedStringArray(),
	data := ''
) -> Array:
	return await _request_url(
		'http://127.0.0.1:%d%s' % [_port, path],
		method,
		headers,
		data
	)


func _request_url(
	url: String,
	method: int = HTTPClient.METHOD_GET,
	headers := PackedStringArray(),
	data := '',
	tls_options: TLSOptions = null
) -> Array:
	var request := HTTPRequest.new()
	request.accept_gzip = false
	request.timeout = 5.0
	add_child(request)

	if tls_options != null:
		request.set_tls_options(tls_options)

	var error := request.request(url, headers, method, data)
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


func _test_chunked_request() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	var payload := (
		'POST /echo HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Transfer-Encoding: chunked\r\n'
		+ '\r\n'
		+ '6\r\nhello \r\n'
		+ '5\r\nworld\r\n'
		+ '0\r\n\r\n'
	)

	_check(await _raw_send(client, payload.to_ascii_buffer()), 'chunked request sent')

	var response := await _read_raw_response(reader)
	_check(response['error'] == OK, 'chunked response received')
	_check(response['status'] == 200, 'chunked request status is 200')
	_check((response['body'] as PackedByteArray).get_string_from_utf8() == 'hello world', 'chunked request body was decoded')


func _test_pipelined() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	var payload := (
		'GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n'
		+ 'GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n'
	)

	_check(await _raw_send(client, payload.to_ascii_buffer()), 'pipelined requests sent')

	var first := await _read_raw_response(reader)
	var second := await _read_raw_response(reader)

	_check(first['error'] == OK and first['status'] == 200, 'first pipelined request succeeded')
	_check(second['error'] == OK and second['status'] == 200, 'second pipelined request succeeded')
	_check((first['body'] as PackedByteArray).get_string_from_utf8() == 'hello', 'first pipelined body is hello')
	_check((second['body'] as PackedByteArray).get_string_from_utf8() == 'hello', 'second pipelined body is hello')


func _test_sse_incremental() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	var request := _raw_request('GET', '/sse_delayed')
	_check(await _raw_send(client, request), 'SSE request sent')

	var head := await _read_raw_headers(reader)
	_check(head['error'] == OK and head['status'] == 200, 'SSE headers received')

	var first := await _read_raw_until(reader, 'data: one'.to_ascii_buffer(), 2000)
	_check(first['error'] == OK, 'first SSE event arrived')
	_check(_find_bytes(first['data'], 'data: two'.to_ascii_buffer()) == -1, 'second SSE event is still delayed')

	var second := await _read_raw_until(reader, 'data: two'.to_ascii_buffer(), 2000)
	_check(second['error'] == OK, 'second SSE event arrived')


func _test_headers_before_body() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	var headers := (
		'POST /headers_only HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Content-Length: 5\r\n'
		+ '\r\n'
	)

	_check(await _raw_send(client, headers.to_ascii_buffer()), 'headers-only request sent')

	var response := await _read_raw_response(reader)
	_check(response['error'] == OK and response['status'] == 200, 'response arrived before the body')
	_check((response['body'] as PackedByteArray).get_string_from_utf8() == 'headers only', 'headers-only body is correct')

	var closed := await _wait_until(func() -> bool: return client.state != AsyncSocket.TcpClient.State.CONNECTED)
	_check(closed, 'connection closes when the request body is not consumed')


func _test_expect_continue() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	_check(await _raw_send(client, (
		'POST /echo HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Content-Length: 5\r\n'
		+ 'Expect: 100-continue\r\n'
		+ '\r\n'
	).to_ascii_buffer()), 'expect request sent')

	var status := await reader.read_line(5000)
	_check(status[0] == OK and (status[1] as String).contains('100 Continue'), 'server sends 100 Continue')

	var blank := await reader.read_line(5000)
	_check(blank[0] == OK and (blank[1] as String).is_empty(), '100 Continue has no headers')

	_check(await _raw_send(client, 'hello'.to_ascii_buffer()), 'body sent after 100 Continue')

	var response := await _read_raw_response(reader)
	_check(response['status'] == 200, 'request completes after 100 Continue')
	_check((response['body'] as PackedByteArray).get_string_from_utf8() == 'hello', 'echo body after 100 Continue')


func _test_connection_close() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	_check(await _raw_send(client, _raw_request('GET', '/close')), 'close request sent')

	var response := await _read_raw_response(reader)
	_check(response['error'] == OK and response['status'] == 200, 'close response received')
	_check((response['body'] as PackedByteArray).get_string_from_utf8() == 'bye', 'close response body is correct')
	_check(_response_has_header(response['headers'], 'connection', 'close'), 'Connection: close is present')

	var closed := await _wait_until(func() -> bool: return client.state != AsyncSocket.TcpClient.State.CONNECTED)
	_check(closed, 'server closes the connection')


func _test_http_version() -> void:
	var one_zero := await _raw_exchange('GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n')
	_check(one_zero['error'] == OK and one_zero['status'] == 200, 'HTTP/1.0 request succeeds')
	_check(one_zero['version'] == 'HTTP/1.0', 'status line stays on HTTP/1.0')

	var one_one := await _raw_exchange('GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')
	_check(one_one['error'] == OK and one_one['status'] == 200, 'HTTP/1.1 request succeeds')
	_check(one_one['version'] == 'HTTP/1.1', 'status line stays on HTTP/1.1')


func _test_header_timeout() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']

	_check(await _raw_send(client, 'GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n'.to_ascii_buffer()), 'partial headers sent')

	var closed := await _wait_until(func() -> bool: return client.state != AsyncSocket.TcpClient.State.CONNECTED, 2000)
	_check(closed, 'incomplete headers time out')


func _test_limits() -> void:
	var duplicate_length := await _raw_exchange(
		'POST /echo HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Content-Length: 1\r\n'
		+ 'Content-Length: 1\r\n'
		+ '\r\n'
	)
	_check(duplicate_length['status'] == 400, 'duplicate Content-Length returns 400')

	var ambiguous := await _raw_exchange(
		'POST /echo HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Content-Length: 5\r\n'
		+ 'Transfer-Encoding: chunked\r\n'
		+ '\r\n'
	)
	_check(ambiguous['status'] == 400, 'Content-Length plus Transfer-Encoding returns 400')

	var too_large := await _raw_exchange(
		'POST /echo HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Content-Length: 8388609\r\n'
		+ '\r\n'
	)
	_check(too_large['status'] == 413, 'oversized Content-Length returns 413')

	var long_header := await _raw_exchange(
		'GET / HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'X-Long: ' + 'a'.repeat(9000) + '\r\n'
		+ '\r\n'
	)
	_check(long_header['status'] == 431, 'oversized header returns 431')

	var invalid_name := await _raw_exchange(
		'GET / HTTP/1.1\r\n'
		+ 'Host: 127.0.0.1\r\n'
		+ 'Bad Name: value\r\n'
		+ '\r\n'
	)
	_check(invalid_name['status'] == 400, 'invalid header name returns 400')

	var missing_host := await _raw_exchange('GET / HTTP/1.1\r\n\r\n')
	_check(missing_host['status'] == 400, 'HTTP/1.1 without Host returns 400')


func _test_header_validation() -> void:
	var valid := AsyncHttpServer.Headers.new()
	valid.add('X-Test', 'ok')
	_check(valid.validate() == OK, 'valid header passes validation')

	var bad_name := AsyncHttpServer.Headers.new()
	bad_name.add('Bad Name', 'value')
	_check(bad_name.validate() != OK, 'invalid header name fails validation')

	var bad_value := AsyncHttpServer.Headers.new()
	bad_value.add('X-Test', 'bad\r\nInjected: yes')
	_check(bad_value.validate() != OK, 'CRLF in header value fails validation')


func _test_header_iteration() -> void:
	var headers := AsyncHttpServer.Headers.new()
	headers.add('Set-Cookie', 'a=1')
	headers.add('X-Test', 'one')
	headers.add('set-cookie', 'b=2')

	var seen: Array[String] = []
	for header in headers:
		seen.append('%s=%s' % [header.key, header.value])
	_check(seen.size() == 3, 'iterator yields every entry')
	_check(seen[0] == 'Set-Cookie=a=1', 'iterator keeps insertion order')
	_check(seen[2] == 'set-cookie=b=2', 'iterator keeps duplicates')

	var first := headers.find('set-cookie')
	_check(first != null and first.value == 'a=1', 'find returns the first matching entry')
	_check(first.key == 'Set-Cookie', 'find keeps the original key casing')
	_check(headers.find('missing') == null, 'find returns null when absent')

	var pairs := 0
	for _outer in headers:
		for _inner in headers:
			pairs += 1
	_check(pairs == 9, 'iterator supports nested loops')

	var snapshot := headers.items()
	_check(snapshot.size() == 3, 'items returns every entry')
	headers.remove('x-test')
	_check(snapshot.size() == 3, 'items is a copy of the entry list')
	_check(headers.size() == 2, 'removing a header does not touch the snapshot')

	var empty := AsyncHttpServer.Headers.new()
	var count := 0
	for _header in empty:
		count += 1
	_check(count == 0, 'empty headers iterate zero times')


func _test_negative_sizes() -> void:
	var reader: AsyncHttpServer.Reader = AsyncHttpServer.Reader.new(AsyncSocket.TcpClient.new())

	var some: Array = await reader.read_some(-1)
	_check(some[0] == ERR_INVALID_PARAMETER, 'Reader.read_some rejects a negative size')

	var exact: Array = await reader.read_exact(-1)
	_check(exact[0] == ERR_INVALID_PARAMETER, 'Reader.read_exact rejects a negative size')

	var body: AsyncHttpServer.Body = AsyncHttpServer.Body.new(
		reader, AsyncHttpServer.Body.Framing.NONE, 0, AsyncHttpServer.DEFAULT_MAX_BODY, 1000
	)
	var body_some: Array = await body.read_some(-1)
	_check(body_some[0] == ERR_INVALID_PARAMETER, 'Body.read_some rejects a negative size')


func _test_query_params() -> void:
	var uri := AsyncHttpServer.Uri.new('/search?q=hello%20world&page=2&q=again&flag')
	_check(uri.query_params.get('q', '') == 'hello world', 'query values are decoded')
	_check(uri.query_params.get('page', '') == '2', 'every parameter is parsed')
	_check(uri.query_params.get('missing', 'none') == 'none', 'missing keys use the default')
	_check(uri.query_params.get('flag', '') == '', 'a key without a value parses as empty')
	_check(uri.query_params.size() == 3, 'repeated keys keep the first value')

	var empty := AsyncHttpServer.Uri.new('/path')
	_check(empty.query_params.is_empty(), 'no query yields no parameters')


func _test_remote_address() -> void:
	var response := await _request('/remote')
	_check(response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200, 'remote route responds')

	var body: String = (response[3] as PackedByteArray).get_string_from_utf8()
	_check(body.begins_with('127.0.0.1:'), 'request carries the peer address')
	_check(body.get_slice(':', 1).to_int() > 0, 'request carries the peer port')


func _test_send_helpers() -> void:
	var text := await _request('/text')
	_check(text[0] == HTTPRequest.RESULT_SUCCESS and text[1] == 200, 'send_text responds')
	_check((text[3] as PackedByteArray).get_string_from_utf8() == 'hello', 'send_text sends the body')
	_check(_response_has_header(text[2], 'content-type', 'text/plain'), 'send_text sets a text content type')
	_check(_response_has_header(text[2], 'content-length', '5'), 'send_text sets Content-Length')

	var json := await _request('/json_out')
	_check(json[0] == HTTPRequest.RESULT_SUCCESS and json[1] == 200, 'send_json responds')
	_check((json[3] as PackedByteArray).get_string_from_utf8() == '{"ok":true}', 'send_json serializes the value')
	_check(_response_has_header(json[2], 'content-type', 'application/json'), 'send_json sets a JSON content type')


func _test_writer() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']

	var response := AsyncHttpServer.Response.new(client)
	response.headers.set_value('Content-Length', '4')
	var writer := AsyncHttpServer.Writer.new(response)
	_check(writer.write_text('x') == ERR_UNCONFIGURED, 'write before start fails')
	_check(writer.start(200) == OK, 'writer starts')
	_check(writer.start(200) == ERR_ALREADY_IN_USE, 'second start fails')
	_check(writer.write_text('abcd') == OK, 'exact length is accepted')
	_check(writer.write_text('e') == ERR_INVALID_PARAMETER, 'overflow is rejected')
	_check(writer.end() == ERR_ALREADY_IN_USE, 'overflow already ended the writer')
	_check(writer.write_text('x') == ERR_UNAVAILABLE, 'write after end fails')

	var raw2 := await _raw_connect()
	var client2: AsyncSocket.TcpClient = raw2['client']
	var response2 := AsyncHttpServer.Response.new(client2)
	response2.headers.set_value('Content-Length', '4')
	var writer2 := AsyncHttpServer.Writer.new(response2)
	_check(writer2.start(200) == OK, 'second writer starts')
	_check(writer2.write_text('ab') == OK, 'partial write is accepted')
	_check(writer2.end() == ERR_INVALID_DATA, 'short write is reported')
	_check(response2.close_after, 'short write closes the connection')


func _test_abort_closes() -> void:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	_check(await _raw_send(client, _raw_request('GET', '/bad-header')), 'bad header request sent')

	var closed := await _wait_until(func() -> bool:
		return client.state != AsyncSocket.TcpClient.State.CONNECTED
	, 2000)
	_check(closed, 'aborted response closes the connection')


func _test_handler_timeout() -> void:
	var port := TestNet.free_port()
	var options := AsyncHttpServer.Options.new()
	options.io_timeout_ms = 1000
	options.handler_timeout_ms = 200
	var server := AsyncHttpServer.new('127.0.0.1', port, options)
	server.request_received.connect(_on_request)
	_track(server)
	var listen_error := server.start()
	_check(listen_error == OK, 'timeout server started')

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', port, null, 2000)
	_check(error == OK, 'timeout client connected')
	_check(await _raw_send(client, _raw_request('GET', '/hang')), 'hang request sent')

	var closed := await _wait_until(func() -> bool:
		return client.state != AsyncSocket.TcpClient.State.CONNECTED
	, 3000)
	_check(closed, 'handler timeout closes the connection')


func _test_writer_overflow() -> void:
	var response := await _request('/writer-overflow')
	_check(response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200, 'overflow response succeeds')
	_check((response[3] as PackedByteArray).get_string_from_utf8() == 'ab', 'overflow response keeps the written bytes')
	_check(_response_has_header(response[2], 'content-length', '2'), 'overflow response keeps Content-Length')


func _test_no_body() -> void:
	var head := await _request('/', HTTPClient.METHOD_HEAD)
	_check(head[0] == HTTPRequest.RESULT_SUCCESS, 'HEAD result is success')
	_check(head[1] == 200, 'HEAD status is 200')
	_check((head[3] as PackedByteArray).is_empty(), 'HEAD has no body')
	_check(_has_header(head, 'content-length'), 'HEAD keeps Content-Length')

	var no_content := await _raw_exchange('GET /no-content HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')
	_check(no_content['error'] == OK and no_content['status'] == 204, '204 status is preserved')
	_check((no_content['body'] as PackedByteArray).is_empty(), '204 has no body')
	_check(not _response_has_header_name(no_content['headers'], 'content-length'), '204 has no Content-Length')

	var not_modified := await _raw_exchange('GET /not-modified HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n')
	_check(not_modified['error'] == OK and not_modified['status'] == 304, '304 status is preserved')
	_check((not_modified['body'] as PackedByteArray).is_empty(), '304 has no body')
	_check(not _response_has_header_name(not_modified['headers'], 'content-length'), '304 has no Content-Length')


func _raw_exchange(payload: String) -> Dictionary:
	var raw := await _raw_connect()
	var client: AsyncSocket.TcpClient = raw['client']
	var reader: AsyncHttpServer.Reader = raw['reader']

	await _raw_send(client, payload.to_ascii_buffer())
	return await _read_raw_response(reader)


func _setup_tls() -> void:
	var crypto := Crypto.new()
	var key := crypto.generate_rsa(2048)
	var cert := crypto.generate_self_signed_certificate(
		key,
		'CN=127.0.0.1',
		'20200101000000',
		'20350101000000'
	)

	_check(key != null, 'TLS key generated')
	_check(cert != null, 'TLS certificate generated')

	_tls_server_options = TLSOptions.server(key, cert)
	_tls_client_options = TLSOptions.client(cert)


func _test_tls_socket() -> void:
	var tls_port := TestNet.free_port()
	var listener := AsyncSocket.TcpListener.new(
		'127.0.0.1',
		tls_port,
		_tls_server_options,
		2000
	)
	_track(listener)
	listener.client_connected.connect(_tls_echo)

	var listen_error := listener.start()
	_check(listen_error == OK, 'TLS listener started')

	var client := AsyncSocket.TcpClient.new()
	_track(client)

	var connect_error: int = await client.connect_to_host(
		'127.0.0.1',
		tls_port,
		_tls_client_options,
		5000
	)
	_check(connect_error == OK, 'TLS client connected')
	_check(client.state == AsyncSocket.TcpClient.State.CONNECTED, 'TLS client is connected')

	var sent: Array = client.send('hello'.to_ascii_buffer())
	_check(sent[0] == OK and sent[1] == 5, 'TLS send reports five bytes')

	var received: Array = await client.recv(5, 5000)
	_check(received[0] == OK, 'TLS recv returns OK')
	_check((received[1] as PackedByteArray).get_string_from_ascii() == 'hello', 'TLS echo payload matches')


func _test_tls_http() -> void:
	var tls_port := TestNet.free_port()
	var options := AsyncHttpServer.Options.new()
	options.tls_options = _tls_server_options
	options.io_timeout_ms = 1000
	var tls_server := AsyncHttpServer.new('127.0.0.1', tls_port, options)
	tls_server.request_received.connect(_on_request)
	_track(tls_server)

	var listen_error := tls_server.start()
	_check(listen_error == OK, 'TLS HTTP server started')

	var result := await _request_url(
		'https://127.0.0.1:%d/' % tls_port,
		HTTPClient.METHOD_GET,
		PackedStringArray(),
		'',
		_tls_client_options
	)

	_check(result[0] == HTTPRequest.RESULT_SUCCESS, 'TLS HTTP result is success')
	_check(result[1] == 200, 'TLS HTTP status is 200')
	_check(_body_text(result) == 'hello', 'TLS HTTP body is hello')


func _tls_echo(client: AsyncSocket.TcpClient) -> void:
	var received: Array = await client.recv(5, 5000)
	if received[0] == OK:
		client.send(received[1])


func _raw_connect() -> Dictionary:
	var client := AsyncSocket.TcpClient.new()
	_track(client)

	var error: int = await client.connect_to_host('127.0.0.1', _port, null, 2000)
	_check(error == OK, 'raw client connected')

	return {'client': client, 'reader': AsyncHttpServer.Reader.new(client)}


func _raw_send(client: AsyncSocket.TcpClient, data: PackedByteArray) -> bool:
	var offset := 0

	while offset < data.size():
		var result: Array = client.send(data.slice(offset))
		if result[0] != OK:
			_check(false, 'raw send failed: %s' % error_string(result[0]))
			return false

		offset += result[1]
		if result[1] == 0:
			await _pump(1)

	return true


func _raw_request(
	method: String,
	path: String,
	headers := PackedStringArray(),
	body := PackedByteArray()
) -> PackedByteArray:
	var head := '%s %s HTTP/1.1\r\nHost: 127.0.0.1\r\n' % [method, path]

	for header in headers:
		head += header + '\r\n'
	head += '\r\n'

	var data := head.to_ascii_buffer()
	data.append_array(body)
	return data


func _read_raw_headers(reader: AsyncHttpServer.Reader) -> Dictionary:
	var status_result := await reader.read_line(5000)
	if status_result[0] != OK:
		return {'error': status_result[0], 'status': 0, 'version': '', 'headers': PackedStringArray()}

	var status_line: String = status_result[1]
	var parts := status_line.split(' ')
	var version := ''
	var status := 0
	if parts.size() > 0:
		version = parts[0]
	if parts.size() > 1:
		status = parts[1].to_int()

	var headers := PackedStringArray()

	while true:
		var line_result: Array = await reader.read_line(5000)
		if line_result[0] != OK:
			return {'error': line_result[0], 'status': status, 'version': version, 'headers': headers}

		var line: String = line_result[1]
		if line.is_empty():
			break
		headers.append(line)

	return {'error': OK, 'status': status, 'version': version, 'headers': headers}


func _read_raw_response(reader: AsyncHttpServer.Reader) -> Dictionary:
	var head := await _read_raw_headers(reader)
	if head['error'] != OK:
		return {'error': head['error'], 'status': 0, 'version': '', 'headers': PackedStringArray(), 'body': PackedByteArray()}

	var content_length := 0
	var has_length := false

	for header in head['headers']:
		if header.to_lower().begins_with('content-length:'):
			content_length = header.substr(15).strip_edges().to_int()
			has_length = true

	var body := PackedByteArray()

	if has_length and content_length > 0:
		var body_result: Array = await reader.read_exact(content_length, 5000)
		if body_result[0] != OK:
			return {'error': body_result[0], 'status': head['status'], 'version': head['version'], 'headers': head['headers'], 'body': body}
		body = body_result[1]

	return {'error': OK, 'status': head['status'], 'version': head['version'], 'headers': head['headers'], 'body': body}


func _read_raw_until(reader: AsyncHttpServer.Reader, marker: PackedByteArray, timeout_ms: int) -> Dictionary:
	var buffer := PackedByteArray()
	var start := Time.get_ticks_msec()

	while Time.get_ticks_msec() - start < timeout_ms:
		if _find_bytes(buffer, marker) != -1:
			return {'error': OK, 'data': buffer}

		var result: Array = await reader.read_some(4096, 100)
		if result[0] == ERR_TIMEOUT:
			continue
		if result[0] != OK:
			return {'error': result[0], 'data': buffer}

		buffer.append_array(result[1])

	return {'error': ERR_TIMEOUT, 'data': buffer}


func _find_bytes(haystack: PackedByteArray, needle: PackedByteArray) -> int:
	if needle.is_empty():
		return 0
	if haystack.size() < needle.size():
		return -1

	for i in range(haystack.size() - needle.size() + 1):
		var matched := true
		for j in needle.size():
			if haystack[i + j] != needle[j]:
				matched = false
				break
		if matched:
			return i

	return -1


func _response_has_header(headers: PackedStringArray, name: String, token: String) -> bool:
	var prefix := name.to_lower() + ':'
	for header in headers:
		var lower := header.to_lower()
		if lower.begins_with(prefix) and lower.find(token) != -1:
			return true
	return false


func _response_has_header_name(headers: PackedStringArray, name: String) -> bool:
	var prefix := name.to_lower() + ':'
	for header in headers:
		if header.to_lower().begins_with(prefix):
			return true
	return false
