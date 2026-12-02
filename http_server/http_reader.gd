class_name HttpReader
extends RefCounted
## Buffered per-connection reader shared by the HTTP parser and request body.
## Keeps leftover bytes between headers, body chunks and pipelined requests.


const DEFAULT_BUFFER_SIZE := 4096
const DEFAULT_MAX_LINE := 8192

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


## Returns [Error, String?] with the line terminator stripped.
## A timeout leaves the buffer intact so the caller can retry.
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
	if max_size <= 0:
		return [OK, PackedByteArray()]

	if not _buffer.is_empty():
		var amount := mini(max_size, _buffer.size())
		var output := _buffer.slice(0, amount)
		_buffer = _buffer.slice(amount)
		return [OK, output]

	return await _client.recv_some(max_size, timeout_ms)


## Reads exactly size bytes. Returns [Error, PackedByteArray?].
func read_exact(size: int, timeout_ms: int = -1) -> Array:
	if size <= 0:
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


func buffered_bytes() -> int:
	return _buffer.size()


func _find_newline() -> int:
	for i in _buffer.size():
		if _buffer[i] == 10:
			return i
	return -1
