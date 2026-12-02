extends RefCounted
class_name AsyncHttpServer


signal request_received(request: HttpRequest, response: HttpResponse)


const MAX_BODY := 8_388_608
const HEADER_LIMIT := 10_000


var _socket: AsyncSocket.TcpListener
var _responses: Array[HttpResponse] = []
var _request_timeout_ms: int


func _init(
	port: int,
	cap := 1024,
	request_timeout_ms := 10_000,
	tls_options: TLSOptions = null
) -> void:
	_socket = AsyncSocket.TcpListener.new('0.0.0.0', port, cap, tls_options, request_timeout_ms)
	_socket.client_connected.connect(_handle_connect)
	_request_timeout_ms = request_timeout_ms


func start() -> Error:
	return _socket.start()


func stop() -> void:
	_socket.stop()


func poll(budget_ms: int = 0) -> void:
	_socket.poll(budget_ms)

	for response in _responses.duplicate():
		if not response.is_finished():
			response.flush()

	for i in range(_responses.size() - 1, -1, -1):
		if _responses[i].is_finished():
			_responses.remove_at(i)


func _handle_connect(client: AsyncSocket.TcpClient) -> void:
	var reader := HttpReader.new(client)

	while true:
		if await _handle_request(reader) == false:
			client.disconnect_from_host()
			break


func _handle_request(reader: HttpReader) -> bool:
	var request := HttpRequest.new()
	var response := HttpResponse.new(reader.client)

	var result: Array
	var line: String
	var parts: Array

	# https://tools.ietf.org/html/rfc7230#section-3.5
	for i in 2:
		result = await reader.read_line(_request_timeout_ms)
		if result[0] != OK:
			if result[0] == ERR_INVALID_DATA:
				response.send_status(431)
			return false
		line = result[1] as String

		if not line.is_empty():
			break

	if line.is_empty():
		response.send_status(400)
		return false

	# GET /path HTTP/1.1
	parts = line.split(' ')
	if parts.size() != 3:
		response.send_status(400)
		return false

	request.method = parts[0]
	request.uri = Uri.new(parts[1])
	request.protocol = parts[2].replace('HTTP/', '')
	response.http_version = request.protocol
	response.suppress_body = request.method == 'HEAD'

	# headers
	var count := 0
	while true:
		result = await reader.read_line(_request_timeout_ms)
		if result[0] != OK:
			if result[0] == ERR_INVALID_DATA:
				response.send_status(431)
			return false
		line = result[1] as String

		if line.is_empty():
			break

		var separator := line.find(':')
		if separator <= 0:
			response.send_status(400)
			return false

		var name := line.substr(0, separator).strip_edges()
		var value := line.substr(separator + 1).strip_edges()
		if not Headers.is_valid_name(name) or not Headers.is_valid_value(value):
			response.send_status(400)
			return false
		request.headers.add(name, value)

		count += 1
		if count > HEADER_LIMIT:
			response.send_status(431)
			return false

	var content_lengths := request.headers.get_all('content-length')
	if content_lengths.size() > 1:
		response.send_status(400)
		return false

	var chunked := _has_chunked_encoding(request)
	if content_lengths.size() == 1 and chunked:
		# Reject ambiguous framing (request smuggling).
		response.send_status(400)
		return false

	if request.headers.has('transfer-encoding') and not chunked:
		response.send_status(501)
		return false

	var framing := HttpBody.Framing.NONE
	var content_length := 0

	if chunked:
		framing = HttpBody.Framing.CHUNKED
	elif content_lengths.size() == 1:
		var raw_length := content_lengths[0]
		if not raw_length.is_valid_int():
			response.send_status(400)
			return false

		content_length = raw_length.to_int()
		if content_length < 0 or content_length > MAX_BODY:
			response.send_status(413)
			return false
		framing = HttpBody.Framing.CONTENT_LENGTH

	request.body = HttpBody.new(reader, framing, content_length, MAX_BODY, _request_timeout_ms)

	if request.headers.has('expect'):
		if request.headers.get_value('expect').find('100-continue') == -1:
			response.send_status(417)
			return false
		response.send_status(100)

	if get_signal_connection_list(&'request_received').is_empty():
		response.send(404)
		return false

	_responses.append(response)
	request_received.emit(request, response)
	if not response.is_finished():
		await response.finished

	if not request.body.is_complete():
		return false

	if response.close_after:
		return false

	if response.headers.has_token('connection', 'close'):
		return false

	var keep_alive := request.protocol == '1.1'
	if request.headers.has_token('connection', 'close'):
		keep_alive = false
	elif request.protocol == '1.0' and request.headers.has_token('connection', 'keep-alive'):
		keep_alive = true
	return keep_alive


func _has_chunked_encoding(request: HttpRequest) -> bool:
	return request.headers.has_token('transfer-encoding', 'chunked')
