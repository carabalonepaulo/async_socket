class_name SseStream
extends RefCounted
## Server-Sent Events helper composed on top of HttpResponse streaming.


const CRLF := '\r\n'

var _response: HttpResponse
var _started := false
var _closed := false


func _init(response: HttpResponse) -> void:
	_response = response


func start() -> Error:
	if _started:
		return ERR_ALREADY_IN_USE

	_started = true
	_response.headers.set_value('Content-Type', 'text/event-stream')
	_response.headers.set_value('Cache-Control', 'no-cache')
	_response.headers.set_value('Connection', 'keep-alive')
	return _response.send_headers(200)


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
	return _response.write(payload.to_utf8_buffer())


func comment(text: String) -> Error:
	if not _started or _closed:
		return ERR_UNCONFIGURED
	return _response.write((': ' + text + CRLF + CRLF).to_utf8_buffer())


func close() -> void:
	if _closed:
		return

	_closed = true

	if not _started:
		_started = true
		_response.headers.set_value('Content-Type', 'text/event-stream')
		_response.headers.set_value('Cache-Control', 'no-cache')
		_response.send_headers(200)

	_response.end()


func is_open() -> bool:
	return _started and not _closed and not _response.is_finished()
