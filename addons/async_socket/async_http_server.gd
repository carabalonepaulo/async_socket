## Poll-driven HTTP/1.1 server built on [AsyncSocket].
##
## Connect [signal request_received], call [method start], then call
## [method poll] every frame. Request limits default to 8 MiB bodies and
## 10,000 headers and can be changed through [code]Options[/code]. Handlers
## must send their headers within [code]handler_timeout_ms[/code]; after that
## the timeout no longer applies, so long streams are unaffected.
## [code]-1[/code] disables it.
class_name AsyncHttpServer
extends RefCounted

## Ordered, case-insensitive HTTP headers with duplicate support.
##
## Lookup is case-insensitive. [method keys] returns unique names, while
## iteration and [method items] keep duplicates and insertion order.
class Headers extends RefCounted:

	## Controls how [method add] treats an existing key.
	enum AddMode {
		## Adds the value only when the key is absent.
		IF_ABSENT,
		## Always appends, keeping duplicates. This is the default.
		APPEND,
		## Replaces every existing occurrence.
		REPLACE
	}


	## One header entry, as yielded by iteration and returned by [code]Headers.find()[/code].
	class Header extends RefCounted:
		## Header name, with its original casing.
		var key: String
		## Header value.
		var value: String


		func _init(_key: String, _value: String) -> void:
			key = _key
			value = _value


	const TOKEN_EXTRA := "!#$%&'*+-.^_`|~"


	## Returns true when [param name] is a valid HTTP header token.
	static func is_valid_name(name: String) -> bool:
		if name.is_empty():
			return false

		for i in name.length():
			var code := name.unicode_at(i)
			var valid := (
				(code >= 48 and code <= 57)
				or (code >= 65 and code <= 90)
				or (code >= 97 and code <= 122)
			)
			if not valid and not TOKEN_EXTRA.contains(name.substr(i, 1)):
				return false

		return true


	## Returns true when [param value] contains no control characters, including
	## CR and LF.
	static func is_valid_value(value: String) -> bool:
		for i in value.length():
			var code := value.unicode_at(i)
			if code == 0 or code == 10 or code == 13:
				return false
			if code < 32 and code != 9:
				return false
			if code == 127:
				return false

		return true


	## Returns [constant OK] when every name and value is valid, otherwise
	## [constant ERR_INVALID_PARAMETER].
	func validate() -> Error:
		for entry in _entries:
			if not is_valid_name(entry.key) or not is_valid_value(entry.value):
				return ERR_INVALID_PARAMETER
		return OK


	var _entries: Array[Header] = []


	## Returns the first value for [param key], or [param default] if absent.
	func get_value(key: String, default := '') -> String:
		var index := _find(key)
		if index == -1:
			return default
		return _entries[index].value


	## Returns every value for [param key], in insertion order.
	func get_all(key: String) -> PackedStringArray:
		var result := PackedStringArray()
		for entry in _entries:
			if entry.key.nocasecmp_to(key) == 0:
				result.append(entry.value)
		return result


	## Returns the first entry for [param key] (case-insensitive), or null if
	## absent. Unlike [method get_value], this keeps the original key casing.
	func find(key: String) -> Header:
		var index := _find(key)
		return null if index == -1 else _entries[index]


	## Returns true when [param key] is present.
	func has(key: String) -> bool:
		return _find(key) != -1


	## Replaces every existing occurrence with a single value.
	func set_value(key: String, value: String) -> void:
		var first := _find(key)
		if first == -1:
			_entries.append(Header.new(key, value))
			return

		_entries[first].value = value

		for i in range(_entries.size() - 1, first, -1):
			if _entries[i].key.nocasecmp_to(key) == 0:
				_entries.remove_at(i)


	## Adds a value. APPEND keeps duplicates; REPLACE behaves like [method set_value].
	func add(key: String, value: String, mode: AddMode = AddMode.APPEND) -> void:
		match mode:
			AddMode.IF_ABSENT:
				if not has(key):
					_entries.append(Header.new(key, value))
			AddMode.REPLACE:
				set_value(key, value)
			_:
				_entries.append(Header.new(key, value))


	## Removes every occurrence of [param key].
	func remove(key: String) -> void:
		for i in range(_entries.size() - 1, -1, -1):
			if _entries[i].key.nocasecmp_to(key) == 0:
				_entries.remove_at(i)


	## Checks a comma-separated token, e.g. Connection: keep-alive, Upgrade.
	func has_token(key: String, token: String) -> bool:
		if token.is_empty():
			return false

		for entry in _entries:
			if entry.key.nocasecmp_to(key) != 0:
				continue

			for part in entry.value.split(','):
				if part.strip_edges().nocasecmp_to(token) == 0:
					return true

		return false


	## Returns unique header names in insertion order, with their original casing.
	func keys() -> PackedStringArray:
		var result := PackedStringArray()
		var seen := {}

		for entry in _entries:
			var lower := entry.key.to_lower()
			if seen.has(lower):
				continue
			seen[lower] = true
			result.append(entry.key)

		return result


	## Iterates entries in order, duplicates included.
	##
	## [codeblock]
	## for header in request.headers:
	##     print(header.key, ': ', header.value)
	## [/codeblock]
	func _iter_init(iter: Array) -> bool:
		iter[0] = 0
		return not _entries.is_empty()


	func _iter_next(iter: Array) -> bool:
		iter[0] += 1
		return iter[0] < _entries.size()


	func _iter_get(iter: Variant) -> Header:
		return _entries[iter]


	## Returns the entries as an array, in order. The array is a copy, but the
	## Header objects are the same instances.
	func items() -> Array[Header]:
		return _entries.duplicate()


	## Serializes one "Key: value" line per entry, preserving duplicates.
	func to_lines() -> PackedStringArray:
		var lines := PackedStringArray()
		for entry in _entries:
			lines.append('%s: %s' % [entry.key, entry.value])
		return lines


	## Returns the number of entries, including duplicates.
	func size() -> int:
		return _entries.size()


	## Returns true when there are no entries.
	func is_empty() -> bool:
		return _entries.is_empty()


	## Removes every entry.
	func clear() -> void:
		_entries.clear()


	func _find(key: String) -> int:
		for i in _entries.size():
			if _entries[i].key.nocasecmp_to(key) == 0:
				return i
		return -1

## Minimal RFC 3986-style URI splitter.
##
## Fields are empty when the corresponding part is absent.
class Uri extends RefCounted:

	## Regex used to split the URI. Compiled once and reused.
	const PATTERN := "^(([^:/?#]+):)?(//([^/?#]*))?([^?#]*)(\\?([^#]*))?(#(.*))?"

	static var _regex: RegEx


	## Scheme without the trailing colon, e.g. [code]https[/code].
	var scheme: String
	## Authority, e.g. [code]example.com:443[/code].
	var authority: String
	## Path portion of the target.
	var path: String
	## Query string without the leading [code]?[/code].
	var query: String
	## Parsed query parameters, percent-decoded, e.g. [code]{ "page": "2" }[/code].
	## When a key repeats, the first value is kept. Use [member query] for the
	## raw string.
	var query_params: Dictionary[String, String] = {}
	## Fragment without the leading [code]#[/code].
	var fragment: String


	func _init(text: String) -> void:
		var result := _compiled_regex().search(text)
		if result == null:
			return

		scheme = result.strings[2]
		authority = result.strings[4]
		path = result.strings[5]
		query = result.strings[7]
		fragment = result.strings[9]
		_parse_query()


	func _parse_query() -> void:
		query_params.clear()
		if query.is_empty():
			return

		for pair in query.split('&', false):
			var separator := pair.find('=')
			var raw_key := pair if separator == -1 else pair.substr(0, separator)
			if raw_key.is_empty():
				continue

			var raw_value := '' if separator == -1 else pair.substr(separator + 1)
			var key := raw_key.uri_decode()
			if not query_params.has(key):
				query_params[key] = raw_value.uri_decode()


	static func _compiled_regex() -> RegEx:
		if _regex == null:
			_regex = RegEx.new()
			_regex.compile(PATTERN)
		return _regex

## Buffered per-connection reader shared by the HTTP parser and request body.
##
## Keeps leftover bytes between headers, body chunks and pipelined requests.
## Low-level helper; most code should use [code]AsyncHttpServer.Body[/code].
class Reader extends RefCounted:

	## Bytes requested from the socket per read.
	const DEFAULT_BUFFER_SIZE := 4096
	## Maximum line length accepted by [method read_line].
	const DEFAULT_MAX_LINE := 8192

	## The client this reader reads from.
	var client: AsyncSocket.TcpClient:
		get: return _client

	var _client: AsyncSocket.TcpClient
	var _buffer := PackedByteArray()
	var _buffer_size: int
	var _max_line: int


	func _init(
		client: AsyncSocket.TcpClient,
		buffer_size: int = DEFAULT_BUFFER_SIZE,
		max_line: int = DEFAULT_MAX_LINE
	) -> void:
		_client = client
		_buffer_size = maxi(buffer_size, 1)
		_max_line = maxi(max_line, 1)


	## Returns [Error, String?] with the line terminator and surrounding
	## whitespace stripped. A timeout leaves the buffer intact so the caller can
	## retry.
	func read_line(timeout_ms: int = -1) -> Array:
		while true:
			var newline := _find_newline()
			if newline != -1:
				if newline + 1 > _max_line:
					return [ERR_INVALID_DATA, null]
				var line := _buffer.slice(0, newline + 1)
				_buffer = _buffer.slice(newline + 1)
				return [OK, line.get_string_from_ascii().strip_edges()]

			if _buffer.size() > _max_line:
				return [ERR_INVALID_DATA, null]

			var result := await _client.recv_some(_buffer_size, timeout_ms)
			if result[0] != OK:
				return [result[0], null]

			var chunk: PackedByteArray = result[1]
			if chunk.is_empty():
				return [ERR_CONNECTION_ERROR, null]
			_buffer.append_array(chunk)

		return [ERR_CONNECTION_ERROR, null]


	## Reads at most max_size bytes. Returns [Error, PackedByteArray?].
	func read_some(max_size: int, timeout_ms: int = -1) -> Array:
		if max_size < 0:
			return [ERR_INVALID_PARAMETER, null]
		if max_size == 0:
			return [OK, PackedByteArray()]

		if not _buffer.is_empty():
			var amount := mini(max_size, _buffer.size())
			var output := _buffer.slice(0, amount)
			_buffer = _buffer.slice(amount)
			return [OK, output]

		return await _client.recv_some(max_size, timeout_ms)


	## Reads exactly size bytes. Returns [Error, PackedByteArray?].
	func read_exact(size: int, timeout_ms: int = -1) -> Array:
		if size < 0:
			return [ERR_INVALID_PARAMETER, null]
		if size == 0:
			return [OK, PackedByteArray()]

		var output := PackedByteArray()
		while output.size() < size:
			var result := await read_some(size - output.size(), timeout_ms)
			if result[0] != OK:
				return [result[0], null]

			var chunk: PackedByteArray = result[1]
			if chunk.is_empty():
				return [ERR_CONNECTION_ERROR, null]
			output.append_array(chunk)

		return [OK, output]


	## Bytes already buffered and not read yet.
	func buffered_bytes() -> int:
		return _buffer.size()


	func _find_newline() -> int:
		for i in _buffer.size():
			if _buffer[i] == 10:
				return i
		return -1

## Streaming request body reader.
##
## The server emits [code]request_received[/code] after the headers and never
## pre-reads the body. Use [method read_some] to stream it, or [method read_all],
## [method get_text] and [method get_json] to consume it whole.
class Body extends RefCounted:

	## How the request body is framed.
	enum Framing {
		## No body.
		NONE,
		## Length comes from [code]Content-Length[/code].
		CONTENT_LENGTH,
		## Body is split into chunks ([code]Transfer-Encoding: chunked[/code]).
		CHUNKED
	}

	## Line terminator used by chunked framing.
	const CRLF := '\r\n'
	## Maximum bytes returned by one chunked [method read_some] call.
	const READ_CHUNK := 65536

	## Framing of this body, one of [enum Framing].
	var framing: Framing = Framing.NONE
	## Bytes left for content-length bodies; [code]-1[/code] for chunked.
	var remaining: int = 0

	## True once the whole body has been consumed.
	var is_complete: bool:
		get: return _complete

	var _reader: Reader
	var _max_body: int
	var _default_timeout_ms: int
	var _received := 0
	var _complete := false
	var _chunk_remaining := 0
	var _need_chunk_crlf := false


	func _init(
		reader: Reader,
		_framing: Framing,
		_content_length: int,
		max_body: int,
		default_timeout_ms: int = 10_000
	) -> void:
		_reader = reader
		framing = _framing
		_max_body = maxi(max_body, 0)
		_default_timeout_ms = default_timeout_ms

		match framing:
			Framing.CONTENT_LENGTH:
				remaining = maxi(_content_length, 0)
				_complete = remaining == 0
			Framing.CHUNKED:
				remaining = -1
			_:
				remaining = 0
				_complete = true


	## Reads at most max_size body bytes. Returns [Error, PackedByteArray?].
	## A timeout leaves the framing state intact so the caller can retry.
	## Chunked bodies return at most [constant READ_CHUNK] bytes per call,
	## regardless of [param max_size], because chunk framing is parsed between
	## reads. This is an internal bound, not a socket limit.
	func read_some(max_size: int, timeout_ms: int = -1) -> Array:
		if max_size < 0:
			return [ERR_INVALID_PARAMETER, null]
		if max_size == 0:
			return [OK, PackedByteArray()]
		if _complete:
			return [OK, PackedByteArray()]

		var effective_timeout := _timeout(timeout_ms)
		match framing:
			Framing.CONTENT_LENGTH:
				return await _read_content_length(mini(max_size, remaining), effective_timeout)
			Framing.CHUNKED:
				return await _read_chunked(mini(max_size, READ_CHUNK), effective_timeout)
			_:
				return [OK, PackedByteArray()]


	## Reads the remaining body, up to the server body limit.
	## [param timeout_ms] defaults to the server request timeout.
	## Returns [Error, PackedByteArray?].
	func read_all(timeout_ms: int = -1) -> Array:
		var output := PackedByteArray()

		while not _complete:
			var result := await read_some(READ_CHUNK, timeout_ms)
			if result[0] != OK:
				return result
			output.append_array(result[1])

		return [OK, output]


	## Consumes the remaining body and returns only the error.
	func discard(timeout_ms: int = -1) -> Error:
		while not _complete:
			var result := await read_some(READ_CHUNK, timeout_ms)
			if result[0] != OK:
				return result[0]
		return OK


	## Reads the remaining body and decodes it as UTF-8.
	## [param timeout_ms] defaults to the server request timeout.
	## Returns [Error, String?].
	func get_text(timeout_ms: int = -1) -> Array:
		var result := await read_all(timeout_ms)
		if result[0] != OK:
			return [result[0], null]
		return [OK, (result[1] as PackedByteArray).get_string_from_utf8()]


	## Reads the remaining body and parses it as JSON.
	## [param timeout_ms] defaults to the server request timeout.
	## Returns [Error, Variant]; on parse failure the value is null.
	func get_json(timeout_ms: int = -1) -> Array:
		var text_result := await get_text(timeout_ms)
		if text_result[0] != OK:
			return [text_result[0], null]

		var text: String = text_result[1]
		var json := JSON.new()
		var error := json.parse(text)
		if error != OK:
			return [error, null]
		return [OK, json.data]


	func _read_content_length(amount: int, timeout_ms: int) -> Array:
		var result := await _reader.read_some(amount, timeout_ms)
		if result[0] != OK:
			if result[0] != ERR_TIMEOUT and result[0] != ERR_BUSY:
				_complete = true
			return [result[0], null]

		var chunk: PackedByteArray = result[1]
		if chunk.is_empty():
			return [OK, chunk]

		remaining -= chunk.size()
		_received += chunk.size()

		if _received > _max_body:
			_complete = true
			return [ERR_OUT_OF_MEMORY, null]
		if remaining <= 0:
			_complete = true
		return [OK, chunk]


	func _read_chunked(max_size: int, timeout_ms: int) -> Array:
		while true:
			if _complete:
				return [OK, PackedByteArray()]

			if _chunk_remaining == 0:
				if _need_chunk_crlf:
					var separator_result := await _reader.read_exact(2, timeout_ms)
					if separator_result[0] != OK:
						return [separator_result[0], null]

					var separator: PackedByteArray = separator_result[1]
					if separator.get_string_from_ascii() != CRLF:
						_complete = true
						return [ERR_INVALID_DATA, null]
					_need_chunk_crlf = false

				var line_result := await _reader.read_line(timeout_ms)
				if line_result[0] != OK:
					return [line_result[0], null]

				var line: String = line_result[1]
				var size_text: String = line.split(';', true, 1)[0].strip_edges()
				if not size_text.is_valid_hex_number(false):
					_complete = true
					return [ERR_INVALID_DATA, null]

				var chunk_size: int = size_text.hex_to_int()
				if chunk_size == 0:
					while true:
						var trailer := await _reader.read_line(timeout_ms)
						if trailer[0] != OK:
							_complete = true
							return [trailer[0], null]
						if (trailer[1] as String).is_empty():
							break

					_complete = true
					return [OK, PackedByteArray()]

				if _received + chunk_size > _max_body:
					_complete = true
					return [ERR_OUT_OF_MEMORY, null]

				_chunk_remaining = chunk_size
				_need_chunk_crlf = true

			var amount := mini(max_size, _chunk_remaining)
			var result := await _reader.read_some(amount, timeout_ms)
			if result[0] != OK:
				if result[0] != ERR_TIMEOUT and result[0] != ERR_BUSY:
					_complete = true
				return [result[0], null]

			var chunk: PackedByteArray = result[1]
			if chunk.is_empty():
				return [OK, chunk]

			_chunk_remaining -= chunk.size()
			_received += chunk.size()
			return [OK, chunk]

		return [ERR_INVALID_DATA, null]


	func _timeout(timeout_ms: int) -> int:
		return _default_timeout_ms if timeout_ms < 0 else timeout_ms

## A parsed request, emitted by [code]request_received[/code].
class Request extends RefCounted:

	## HTTP method, e.g. [code]GET[/code] or [code]POST[/code].
	var method: StringName
	## Request headers.
	var headers := Headers.new()
	## Protocol version, e.g. [code]1.1[/code].
	var protocol: String
	## Remote address of the connection that sent this request.
	var remote_address: String
	## Remote port of the connection that sent this request.
	var remote_port: int
	## Parsed request target.
	var uri: Uri
	## Streaming body reader.
	var body: Body

## Writes the response for one request.
##
## One-shot: [method send], [method send_text], [method send_json] or
## [method send_status]. Streaming: [code]AsyncHttpServer.Writer[/code].
## All of them return [enum Error].
class Response extends RefCounted:

	## Emitted right before the headers are queued.
	signal before_send
	## Emitted once the response has been flushed to the socket.
	signal after_send
	## Emitted when the response is done, successfully or not.
	signal finished


	## Line terminator used by the response format.
	const CRLF := "\r\n"
	## Maximum bytes handed to the socket per flush.
	const SEND_CHUNK := 65536
	## Reason phrases by HTTP status code.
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
		302: "Found",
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

	## Response headers. Set [code]Content-Type[/code], [code]Content-Length[/code]
	## or any custom header here.
	var headers := Headers.new()
	## Protocol version taken from the request.
	var http_version := '1.1'
	## When true, the server closes the connection after this response.
	var close_after := false
	## When true, no body is written. The server sets this for HEAD requests.
	var suppress_body := false

	## True once the status line and headers have been queued.
	var headers_sent: bool:
		get: return _headers_sent

	## True once every queued byte has been sent.
	var is_finished: bool:
		get: return _finished

	var _client: AsyncSocket.TcpClient
	var _headers_sent := false
	var _ended := false
	var _finished := false
	var _chunked := false
	var _no_body := false
	var _outbox := PackedByteArray()
	var _out_offset := 0
	var _started_ms := -1


	func _init(client: AsyncSocket.TcpClient) -> void:
		_client = client


	## Sends [param data] with an exact [code]Content-Length[/code].
	func send(data: PackedByteArray, code := 200) -> Error:
		return _send_data(data, code)


	## Sends [param text] encoded as UTF-8. Sets a text content type when absent.
	func send_text(text: String, code := 200) -> Error:
		if not headers.has('content-type'):
			headers.set_value('Content-Type', 'text/plain; charset=utf-8')
		return _send_data(text.to_utf8_buffer(), code)


	## Sends [param value] serialized as JSON. Sets [code]application/json[/code]
	## when absent.
	func send_json(value: Variant, code := 200) -> Error:
		if not headers.has('content-type'):
			headers.set_value('Content-Type', 'application/json')
		return _send_data(JSON.stringify(value).to_utf8_buffer(), code)


	## Sends a status-only response with an empty body.
	## [code]100[/code] is reserved for [code]Expect: 100-continue[/code] and is
	## rejected.
	func send_status(code: int) -> Error:
		if code == 100:
			return ERR_INVALID_PARAMETER
		headers.set_value('Content-Length', '0')
		return _send_data(PackedByteArray(), code)


	func _send_data(data: PackedByteArray, code: int) -> Error:
		if _ended or _finished:
			return ERR_ALREADY_IN_USE

		if code == 204 or code == 304:
			headers.remove('content-length')
			headers.remove('transfer-encoding')
		else:
			headers.set_value('Content-Length', str(data.size()))

		var error := _send_headers(code)
		if error != OK:
			return error

		if not _no_body and not data.is_empty():
			var write_error := _write(data)
			if write_error != OK:
				return write_error

		return _end()


	# Sends the status line and headers. Called by Writer.
	# If neither Content-Length nor Transfer-Encoding is set, HTTP/1.1 switches
	# to chunked and HTTP/1.0 closes the connection after the end.
	func _send_headers(code := 200) -> Error:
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


	# Queues a piece of the body. Called by Writer.
	func _write(data: PackedByteArray) -> Error:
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


	# Queues a UTF-8 string. Called by Writer and the SSE helper.
	func _write_text(text: String) -> Error:
		return _write(text.to_utf8_buffer())


	# Ends the response and flushes the final bytes. Called by Writer.
	# Returns ERR_UNCONFIGURED when headers were not sent, and ERR_ALREADY_IN_USE
	# when the response already ended.
	func _end() -> Error:
		if _ended:
			return ERR_ALREADY_IN_USE
		if not _headers_sent:
			return ERR_UNCONFIGURED

		_ended = true

		if _chunked:
			_queue('0\r\n\r\n'.to_ascii_buffer())
		else:
			_flush()

		_maybe_finish()
		return OK


	# Sends an interim 100 Continue. Used by the parser.
	func _send_continue() -> Error:
		if _headers_sent:
			return OK
		var head := 'HTTP/%s 100 Continue' % http_version
		var result: Array = _client.send((head + CRLF + CRLF).to_ascii_buffer())
		return result[0]


	## Called by the HTTP server on every poll to drain pending bytes.
	func flush() -> void:
		_flush()


	func _build_head(code: int) -> PackedByteArray:
		var lines := PackedStringArray()
		lines.append('HTTP/%s %d %s' % [http_version, code, STATUS.get(code, "Unknown")])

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
		close_after = true
		if not _finished:
			_finished = true
			finished.emit()


## Streams a response body. Create it with [code]Writer.new(response)[/code].
##
## Call [method start] to send the status line and headers, then [method write],
## [method write_text] or [method write_json], and [method end] to finish.
## Without a [code]Content-Length[/code] header, HTTP/1.1 uses chunked encoding
## and HTTP/1.0 closes the connection after the end.
##
## An unrecoverable error finalizes the response, so the handler can simply
## return instead of calling [method end].
##
## Writes are appended to an internal outbox and flushed immediately. If the
## socket is full, the rest stays queued and is retried by
## [code]AsyncHttpServer.poll()[/code]; [method end] only finishes once the
## outbox drains. Writes do not block or apply backpressure, so yield between
## large batches when the client may be slow.
class Writer extends RefCounted:

	## True while the writer can still accept data.
	var is_open: bool:
		get: return _started and not _ended and not _response.is_finished

	## Payload bytes queued so far, excluding chunk framing.
	var bytes_written: int:
		get: return _written

	var _response: Response
	var _started := false
	var _ended := false
	var _declared_length := -1
	var _written := 0


	func _init(response: Response) -> void:
		_response = response


	## Sends the status line and headers and starts the stream.
	##
	## [param content_type] fills [code]Content-Type[/code] when the header is
	## absent. If [code]Content-Length[/code] is set, writes are validated
	## against it; otherwise HTTP/1.1 switches to chunked.
	func start(code := 200, content_type := '') -> Error:
		if _started:
			return ERR_ALREADY_IN_USE

		if content_type != '' and not _response.headers.has('content-type'):
			_response.headers.set_value('Content-Type', content_type)

		var declared := -1
		if _response.headers.has('content-length'):
			var raw := _response.headers.get_value('content-length')
			if not raw.is_valid_int() or raw.to_int() < 0:
				_response._abort()
				return ERR_INVALID_PARAMETER
			declared = raw.to_int()

		var error := _response._send_headers(code)
		if error != OK:
			if not _response.headers_sent:
				_response._abort()
			return error

		_started = true
		_declared_length = -1 if _response._no_body else declared
		return OK


	## Queues raw bytes. Writing past [code]Content-Length[/code] finalizes the
	## response and returns [code]ERR_INVALID_PARAMETER[/code].
	func write(data: PackedByteArray) -> Error:
		if _ended:
			return ERR_UNAVAILABLE
		if not _started:
			return ERR_UNCONFIGURED
		if _response._no_body or data.is_empty():
			return OK
		if _declared_length >= 0 and _written + data.size() > _declared_length:
			end()
			return ERR_INVALID_PARAMETER

		var error := _response._write(data)
		if error != OK:
			_response._abort()
			return error

		_written += data.size()
		return OK


	## Queues a UTF-8 string.
	func write_text(text: String) -> Error:
		return write(text.to_utf8_buffer())


	## Queues [param value] serialized as JSON.
	func write_json(value: Variant) -> Error:
		return write(JSON.stringify(value).to_utf8_buffer())


	## Ends the stream and flushes the final bytes.
	## Returns [code]ERR_INVALID_DATA[/code] when fewer bytes than
	## [code]Content-Length[/code] were written.
	func end() -> Error:
		if _ended:
			return ERR_ALREADY_IN_USE
		if not _started:
			return ERR_UNCONFIGURED

		_ended = true
		var mismatch := _declared_length >= 0 and _written != _declared_length
		if mismatch:
			_response.close_after = true

		var error := _response._end()
		if error != OK:
			_response._abort()
			return error
		return ERR_INVALID_DATA if mismatch else OK


## Server-Sent Events helper composed on top of [code]Writer[/code].
class SseStream extends RefCounted:

	## Line terminator used by the event format.
	const CRLF := '\r\n'

	var _response: Response
	var _writer: Writer
	var _started := false
	var _closed := false

	## True while events can still be sent.
	var is_open: bool:
		get: return _started and not _closed and not _response.is_finished


	func _init(response: Response) -> void:
		_response = response


	## Sends the SSE headers. Call once before sending events.
	func start() -> Error:
		if _started:
			return ERR_ALREADY_IN_USE

		_response.headers.set_value('Cache-Control', 'no-cache')
		_response.headers.set_value('Connection', 'keep-alive')
		_writer = Writer.new(_response)

		var error := _writer.start(200, 'text/event-stream')
		if error != OK:
			return error

		_started = true
		return OK


	## Writes one event. [param event], [param id] and [param retry] are optional.
	func send_event(data: String, event := '', id := '', retry := -1) -> Error:
		if not _started or _closed:
			return ERR_UNCONFIGURED

		var payload := ''

		if not event.is_empty():
			payload += 'event: ' + event + CRLF
		if not id.is_empty():
			payload += 'id: ' + id + CRLF
		if retry >= 0:
			payload += 'retry: ' + str(retry) + CRLF

		for line in data.replace('\r\n', '\n').split('\n'):
			payload += 'data: ' + line + CRLF

		payload += CRLF
		return _writer.write_text(payload)


	## Writes a comment line, useful as a keep-alive.
	func comment(text: String) -> Error:
		if not _started or _closed:
			return ERR_UNCONFIGURED
		return _writer.write_text(': ' + text + CRLF + CRLF)


	## Ends the stream. Idempotent: closing twice returns [code]OK[/code].
	func close() -> Error:
		if _closed:
			return OK

		_closed = true

		if not _started:
			var error := start()
			if error != OK:
				return error

		return _writer.end()



## Emitted after the request headers are parsed, before the body is read.
signal request_received(request: Request, response: Response)


## Default per-I/O timeout for parsing and body reads.
const DEFAULT_IO_TIMEOUT_MS := 10_000
## Default TLS handshake timeout, matching the listener default.
const DEFAULT_HANDSHAKE_TIMEOUT_MS := AsyncSocket.TcpListener.DEFAULT_HANDSHAKE_TIMEOUT_MS
## Default time a handler has to send its response headers.
const DEFAULT_HANDLER_TIMEOUT_MS := 30_000
## Default maximum request body size, in bytes (8 MiB).
const DEFAULT_MAX_BODY := 8_388_608
## Default maximum number of request headers.
const DEFAULT_MAX_HEADERS := 10_000


## Optional configuration for [AsyncHttpServer].
##
## Every field has a default; create one only when you need to change TLS,
## timeouts or request limits.
class Options extends RefCounted:
	## TLS options, or null for plain HTTP.
	var tls_options: TLSOptions = null
	## Per-I/O timeout for parsing and body reads. [code]-1[/code] disables it.
	var io_timeout_ms := DEFAULT_IO_TIMEOUT_MS
	## TLS handshake timeout. [code]-1[/code] disables it.
	var handshake_timeout_ms := DEFAULT_HANDSHAKE_TIMEOUT_MS
	## Time a handler has to send its response headers. [code]-1[/code] disables it.
	var handler_timeout_ms := DEFAULT_HANDLER_TIMEOUT_MS
	## Maximum request body size, in bytes.
	var max_body := DEFAULT_MAX_BODY
	## Maximum number of request headers.
	var max_headers := DEFAULT_MAX_HEADERS


var _socket: AsyncSocket.TcpListener
var _responses: Array[Response] = []
var _io_timeout_ms: int
var _handler_timeout_ms: int
var _max_body: int
var _max_headers: int

## True between [method start] and [method stop].
var is_listening: bool:
	get: return _socket.is_listening

## Number of open connections.
var client_count: int:
	get: return _socket.client_count

## Host passed to the constructor.
var host: String:
	get: return _socket.host

## Port passed to the constructor.
var port: int:
	get: return _socket.port


## Creates the server with optional [param options].
##
## When [param options] is null, [code]Options.new()[/code] is used, so every
## default applies. Call [method start] to bind and listen.
func _init(
	host: String,
	port: int,
	options: Options = null
) -> void:
	if options == null:
		options = Options.new()

	_socket = AsyncSocket.TcpListener.new(host, port, options.tls_options, options.handshake_timeout_ms)
	_socket.client_connected.connect(_handle_connect)
	_io_timeout_ms = options.io_timeout_ms
	_handler_timeout_ms = options.handler_timeout_ms
	_max_body = maxi(options.max_body, 0)
	_max_headers = maxi(options.max_headers, 0)


## Starts listening. Returns [constant OK], or [constant ERR_ALREADY_IN_USE] if
## it is already listening, or another [enum Error] code.
func start() -> Error:
	return _socket.start()


## Stops listening and disconnects every client.
func stop() -> void:
	_socket.stop()


## Advances the server by at most [param budget_ms] milliseconds.
## [code]0[/code] performs a single non-blocking pass.
func poll(budget_ms: int = 0) -> void:
	_socket.poll(budget_ms)

	var now := Time.get_ticks_msec()
	for i in range(_responses.size() - 1, -1, -1):
		var response: Response = _responses[i]
		if response.is_finished:
			_responses.remove_at(i)
			continue

		if (
			_handler_timeout_ms >= 0
			and not response.headers_sent
			and response._started_ms >= 0
			and now - response._started_ms >= _handler_timeout_ms
		):
			response._abort()
			_responses.remove_at(i)
			continue

		response.flush()
		if response.is_finished:
			_responses.remove_at(i)


func _handle_connect(client: AsyncSocket.TcpClient) -> void:
	var reader := Reader.new(client)

	while true:
		if await _handle_request(reader) == false:
			client.disconnect_from_host()
			break


func _handle_request(reader: Reader) -> bool:
	var request := Request.new()
	var response := Response.new(reader.client)

	request.remote_address = reader.client.peer_address
	request.remote_port = reader.client.peer_port

	var result: Array
	var line: String
	var parts: Array

	# https://tools.ietf.org/html/rfc7230#section-3.5
	for i in 2:
		result = await reader.read_line(_io_timeout_ms)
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
		result = await reader.read_line(_io_timeout_ms)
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
		if count > _max_headers:
			response.send_status(431)
			return false

	if request.protocol == '1.1' and not request.headers.has('host'):
		response.send_status(400)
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

	var framing := Body.Framing.NONE
	var content_length := 0

	if chunked:
		framing = Body.Framing.CHUNKED
	elif content_lengths.size() == 1:
		var raw_length := content_lengths[0]
		if not raw_length.is_valid_int():
			response.send_status(400)
			return false

		content_length = raw_length.to_int()
		if content_length < 0 or content_length > _max_body:
			response.send_status(413)
			return false
		framing = Body.Framing.CONTENT_LENGTH

	request.body = Body.new(reader, framing, content_length, _max_body, _io_timeout_ms)

	if request.headers.has('expect'):
		if request.headers.get_value('expect').find('100-continue') == -1:
			response.send_status(417)
			return false
		if response._send_continue() != OK:
			return false

	if get_signal_connection_list(&'request_received').is_empty():
		response.send_status(404)
		return false

	response._started_ms = Time.get_ticks_msec()
	_responses.append(response)
	request_received.emit(request, response)
	if not response.is_finished:
		await response.finished

	if not request.body.is_complete:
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


func _has_chunked_encoding(request: Request) -> bool:
	return request.headers.has_token('transfer-encoding', 'chunked')
