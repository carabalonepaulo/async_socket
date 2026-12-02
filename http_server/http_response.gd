class_name HttpResponse
extends RefCounted


signal before_send
signal after_send
signal finished


const CRLF := "\r\n"
const SEND_CHUNK := 65536
const STATUS := {
	100: "Continue",
	101: "Switching protocols",
	102: "Processing",
	103: "Early Hints",

	200: "OK",
	201: "Created",
	202: "Accepted",
	203: "Non-Authoritative Information",
	204: "No Content",
	205: "Reset Content",
	206: "Partial Content",
	207: "Multi-Status",
	208: "Already Reported",
	226: "IM Used",

	300: "Multiple Choices",
	301: "Moved Permanently",
	302: "Found (Previously 'Moved Temporarily')",
	303: "See Other",
	304: "Not Modified",
	305: "Use Proxy",
	306: "Switch Proxy",
	307: "Temporary Redirect",
	308: "Permanent Redirect",

	400: "Bad Request",
	401: "Unauthorized",
	402: "Payment Required",
	403: "Forbidden",
	404: "Not Found",
	405: "Method Not Allowed",
	406: "Not Acceptable",
	407: "Proxy Authentication Required",
	408: "Request Timeout",
	409: "Conflict",
	410: "Gone",
	411: "Length Required",
	412: "Precondition Failed",
	413: "Payload Too Large",
	414: "URI Too Long",
	415: "Unsupported Media Type",
	416: "Range Not Satisfiable",
	417: "Expectation Failed",
	418: "I'm a Teapot",
	421: "Misdirected Request",
	422: "Unprocessable Entity",
	423: "Locked",
	424: "Failed Dependency",
	425: "Too Early",
	426: "Upgrade Required",
	428: "Precondition Required",
	429: "Too Many Requests",
	431: "Request Header Fields Too Large",
	451: "Unavailable For Legal Reasons",

	500: "Internal Server Error",
	501: "Not Implemented",
	502: "Bad Gateway",
	503: "Service Unavailable",
	504: "Gateway Timeout",
	505: "HTTP Version Not Supported",
	506: "Variant Also Negotiates",
	507: "Insufficient Storage",
	508: "Loop Detected",
	510: "Not Extended",
	511: "Network Authentication Required"
}

var headers := Headers.new()
var body := PackedByteArray()
var http_version := '1.1'
var close_after := false
var suppress_body := false

var headers_sent: bool:
	get: return _headers_sent

var _client: AsyncSocket.TcpClient
var _headers_sent := false
var _ended := false
var _finished := false
var _chunked := false
var _no_body := false
var _outbox := PackedByteArray()
var _out_offset := 0


func _init(client: AsyncSocket.TcpClient) -> void:
	_client = client


## Reads the remaining body as text into the response body as UTF-8.
func set_body_text(text: String) -> void:
	body = text.to_utf8_buffer()


## One-shot response: sends headers with Content-Length and [member body].
func send(code := 200) -> void:
	if _ended or _finished:
		return

	_no_body = suppress_body or code == 204 or code == 304

	if code == 204 or code == 304:
		headers.remove('content-length')
		headers.remove('transfer-encoding')
	elif not headers.has('content-length'):
		headers.set_value('Content-Length', str(body.size()))

	if send_headers(code) != OK:
		return

	if not _no_body and not body.is_empty():
		_queue(body)

	end()


## Streaming headers. If neither Content-Length nor Transfer-Encoding is set,
## HTTP/1.1 switches to chunked and HTTP/1.0 closes the connection after end().
func send_headers(code := 200) -> Error:
	if _ended or _headers_sent:
		return ERR_ALREADY_IN_USE

	if headers.validate() != OK:
		_abort()
		return ERR_INVALID_PARAMETER

	_no_body = suppress_body or code == 204 or code == 304

	if _no_body:
		headers.remove('transfer-encoding')
		if code == 204 or code == 304:
			headers.remove('content-length')
		_chunked = false
		close_after = false
	else:
		var has_length := headers.has('content-length')
		var has_encoding := headers.has('transfer-encoding')

		if has_length and has_encoding:
			_abort()
			return ERR_INVALID_PARAMETER

		if has_length:
			_chunked = false
		elif has_encoding:
			if not headers.has_token('transfer-encoding', 'chunked'):
				_abort()
				return ERR_INVALID_PARAMETER
			_chunked = true
		elif http_version == '1.1':
			headers.set_value('Transfer-Encoding', 'chunked')
			_chunked = true
		else:
			_chunked = false
			close_after = true

	_headers_sent = true
	emit_signal("before_send")
	_queue(_build_head(code))
	return OK


## Writes a piece of a streaming response. Requires [method send_headers].
func write(data: PackedByteArray) -> Error:
	if _ended or _finished:
		return ERR_UNAVAILABLE
	if not _headers_sent:
		return ERR_UNCONFIGURED
	if _no_body or data.is_empty():
		return OK

	if _chunked:
		var frame := PackedByteArray()
		frame.append_array(String.num_int64(data.size(), 16, false).to_ascii_buffer())
		frame.append_array(CRLF.to_ascii_buffer())
		frame.append_array(data)
		frame.append_array(CRLF.to_ascii_buffer())
		_queue(frame)
	else:
		_queue(data)

	return OK


## Ends a streaming response and flushes the final bytes.
func end() -> void:
	if _ended:
		return

	if not _headers_sent:
		if send_headers(200) != OK:
			return

	_ended = true

	if _chunked:
		_queue('0\r\n\r\n'.to_ascii_buffer())
	else:
		_flush()

	_maybe_finish()


## Sends a final status-only response (used for parser errors).
func send_status(code: int) -> void:
	if code == 100:
		if not _headers_sent:
			_client.send(('HTTP/1.1 100 Continue' + CRLF + CRLF).to_ascii_buffer())
		return

	if _ended or _finished:
		return

	if not headers.has('content-length'):
		headers.set_value('Content-Length', '0')

	if send_headers(code) != OK:
		return

	end()


## Called by the HTTP server on every poll to drain pending bytes.
func flush() -> void:
	_flush()


func is_finished() -> bool:
	return _finished


func _build_head(code: int) -> PackedByteArray:
	var lines := PackedStringArray()
	lines.append("HTTP/1.1 %d %s" % [code, STATUS.get(code, "Unknown")])

	for line in headers.to_lines():
		lines.append(line)

	lines.append('')
	lines.append('')

	return CRLF.join(lines).to_ascii_buffer()


func _queue(data: PackedByteArray) -> void:
	if data.is_empty() or _finished:
		return
	_outbox.append_array(data)
	_flush()


func _flush() -> void:
	if _finished:
		return

	if _out_offset >= _outbox.size():
		_outbox.clear()
		_out_offset = 0
		_maybe_finish()
		return

	var amount := mini(SEND_CHUNK, _outbox.size() - _out_offset)
	var result := _client.send(_outbox.slice(_out_offset, _out_offset + amount))
	if result[0] == ERR_BUSY or (result[0] == OK and result[1] == 0):
		return

	if result[0] != OK:
		_abort()
		return

	var written: int = result[1]
	if written <= 0:
		return

	_out_offset += written
	if _out_offset >= _outbox.size():
		_outbox.clear()
		_out_offset = 0

	_maybe_finish()


func _maybe_finish() -> void:
	if not _ended or _finished:
		return
	if _out_offset < _outbox.size():
		return

	_finished = true
	emit_signal("after_send")
	finished.emit()


func _abort() -> void:
	_outbox.clear()
	_out_offset = 0
	_ended = true
	if not _finished:
		_finished = true
		finished.emit()
