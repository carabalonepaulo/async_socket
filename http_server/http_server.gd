extends RefCounted
class_name AsyncHttpServer


signal request_received(request: HttpRequest, response: HttpResponse)


const MAX_LINE := 8192
const MAX_BODY := 8_388_608
const CRLF := '\r\n'
const HEADER_LIMIT := 10_000


var _socket: AsyncSocket.TcpListener


func _init(port: int, cap := 1024) -> void:
	_socket = AsyncSocket.TcpListener.new('0.0.0.0', port, cap)
	_socket.client_connected.connect(_handle_connect)


func start() -> Error:
	return _socket.start()


func stop() -> void:
	_socket.stop()


func poll(budget_ms: int = 0) -> void:
	_socket.poll(budget_ms)


func _handle_connect(client: AsyncSocket.TcpClient) -> void:
	while true:
		if await _handle_request(client) == false:
			client.disconnect_from_host()
			break


func _handle_request(client: AsyncSocket.TcpClient) -> bool:
	var request := HttpRequest.new()
	var response := HttpResponse.new(client)

	var result: Array
	var line: String
	var parts: Array

	# https://tools.ietf.org/html/rfc7230#section-3.5
	for i in 2:
		result = await _read_line(client)
		if result[0] != OK:
			return false
		line = result[1].get_string_from_ascii()

		if line.length() > MAX_LINE:
			response.send_status(431)
			return false
		elif line == '':
			client.disconnect_from_host()
			return false
		elif line != CRLF:
			break

	# GET /path HTTP/1.1
	parts = line.replace(CRLF, '').split(' ')
	if parts.size() != 3:
		response.send_status(400)
		return false

	request.method = parts[0]
	request.uri = Uri.new(parts[1])
	request.protocol = parts[2].replace('HTTP/', '')

	# headers
	var count := 0
	while true:
		result = await _read_line(client)
		if result[0] != OK:
			return false
		line = result[1].get_string_from_ascii()

		if line.length() > MAX_LINE:
			response.send_status(431)
			return false
		elif line == CRLF:
			break
		elif line == '':
			return false

		var separator := line.find(':')
		if separator <= 0:
			response.send_status(400)
			return false

		var name := line.substr(0, separator).strip_edges()
		var value := line.substr(separator + 1).strip_edges()
		request.headers.add(name, value)

		count += 1
		if count > HEADER_LIMIT:
			response.send_status(431)
			return false

	if request.method == 'POST' and request.headers.has('expect'):
		if request.headers.get_value('expect').find('100-continue') != -1:
			response.send_status(100)
		else:
			response.send_status(417)

	var content_lengths := request.headers.get_all('content-length')
	if content_lengths.size() > 1:
		response.send_status(400)
		return false

	var chunked := _has_chunked_encoding(request)
	if content_lengths.size() == 1 and chunked:
		# Reject ambiguous framing (request smuggling).
		response.send_status(400)
		return false

	if content_lengths.size() == 1:
		var raw_length := content_lengths[0]
		if not raw_length.is_valid_int():
			response.send_status(400)
			return false

		var content_length: int = raw_length.to_int()
		if content_length > MAX_BODY:
			response.send_status(413)
			return false

		result = await client.recv(content_length)
		if result[0] != OK:
			response.send_status(400)
			return false
		request.body = result[1]
	elif chunked:
		request.body = PackedByteArray()

		while true:
			result = await _read_line(client)
			if result[0] != OK:
				response.send_status(400)
				return false

			var size_line: String = result[1].get_string_from_ascii().strip_edges()
			var size_text: String = size_line.split(';', true, 1)[0]
			var chunk_size: int = size_text.hex_to_int()

			if chunk_size == 0:
				# Consume trailer headers.
				while true:
					result = await _read_line(client)
					if result[0] != OK:
						response.send_status(400)
						return false
					if result[1].get_string_from_ascii() == CRLF:
						break
				break

			result = await client.recv(chunk_size)
			if result[0] != OK:
				response.send_status(400)
				return false
			request.body.append_array(result[1])

			if request.body.size() > MAX_BODY:
				response.send_status(413)
				return false

			result = await client.recv(2)
			if result[0] != OK:
				response.send_status(400)
				return false

			if result[1].get_string_from_ascii() != CRLF:
				response.send_status(400)
				return false
	elif request.method == 'POST':
		response.send_status(411)
		return false

	request_received.emit(request, response)

	var keep_alive := request.protocol == '1.1'
	if request.headers.has_token('connection', 'close'):
		keep_alive = false
	elif request.protocol == '1.0' and request.headers.has_token('connection', 'keep-alive'):
		keep_alive = true
	return keep_alive


func _has_chunked_encoding(request: HttpRequest) -> bool:
	return request.headers.has_token('transfer-encoding', 'chunked')


func _read_line(client: AsyncSocket.TcpClient) -> Array:
	var line_buff := PackedByteArray()

	while client.is_connected_to_host:
		var result := await client.recv(1)
		if result[0] != OK:
			push_error('failed to receive data from client')
			return [FAILED]

		var byte := (result[1] as PackedByteArray)[0]
		line_buff.append(byte)

		if byte == ord('\n'):
			return [OK, line_buff]

	return [FAILED]
