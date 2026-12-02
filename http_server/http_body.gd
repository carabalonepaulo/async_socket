class_name HttpBody
extends RefCounted
## Request body reader. The HTTP server emits request_received after the
## headers, leaving reading policy (all, chunks, discard) to the handler.


enum Framing { NONE, CONTENT_LENGTH, CHUNKED }

const CRLF := '\r\n'
const READ_CHUNK := 65536

var framing: Framing = Framing.NONE
var remaining: int = 0

var _reader: HttpReader
var _max_body: int
var _default_timeout_ms: int
var _received := 0
var _complete := false
var _chunk_remaining := 0
var _need_chunk_crlf := false


func _init(
	reader: HttpReader,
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


func is_complete() -> bool:
	return _complete


## Reads at most max_size body bytes. Returns [Error, PackedByteArray?].
## A timeout leaves the framing state intact so the caller can retry.
func read_some(max_size: int, timeout_ms: int = -1) -> Array:
	if max_size <= 0:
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


## Reads the remaining body, up to max_bytes (or the server limit).
## Returns [Error, PackedByteArray?].
func read_all(max_bytes: int = -1, timeout_ms: int = -1) -> Array:
	var limit := _max_body if max_bytes < 0 else mini(max_bytes, _max_body)
	var output := PackedByteArray()

	while not _complete:
		var room := limit - output.size()
		if room <= 0:
			return [ERR_OUT_OF_MEMORY, null]

		var result := await read_some(mini(room, READ_CHUNK), timeout_ms)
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
## Returns [Error, String?].
func get_text(max_bytes: int = -1, timeout_ms: int = -1) -> Array:
	var result := await read_all(max_bytes, timeout_ms)
	if result[0] != OK:
		return [result[0], null]
	return [OK, (result[1] as PackedByteArray).get_string_from_utf8()]


## Reads the remaining body and parses it as JSON.
## Returns [Error, Variant]; on parse failure the value is null.
func get_json(max_bytes: int = -1, timeout_ms: int = -1) -> Array:
	var text_result := await get_text(max_bytes, timeout_ms)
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
