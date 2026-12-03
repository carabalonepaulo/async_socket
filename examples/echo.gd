extends Node
## Minimal echo example. One scene runs both sides for convenience.
##
## In the repository, run it normally to inspect the logs, or headless as a smoke test:
##   godot --headless --path . res://examples/echo.tscn
##
## In the installed addon, attach this script to a Node and run the scene.


const HOST := '127.0.0.1'
const PORT := 5000
const TIMEOUT_MS := 5000
const MESSAGE := 'hello world'

var _payload: PackedByteArray
var _server: AsyncSocket.TcpListener
var _client: AsyncSocket.TcpClient
var _finished := false


func _ready() -> void:
	_payload = MESSAGE.to_ascii_buffer()
	if _start_server():
		_run_client()


# --- server ---------------------------------------------------------------

func _start_server() -> bool:
	_server = AsyncSocket.TcpListener.new(HOST, PORT)
	_server.client_connected.connect(_on_client_connected)
	_server.client_disconnected.connect(_on_client_disconnected)

	var error := _server.start()
	if error != OK:
		_fail('server listen: %s' % error_string(error))
		return false

	print('[server] listening on %s:%d' % [HOST, PORT])
	return true


func _on_client_connected(client: AsyncSocket.TcpClient) -> void:
	print('[server] client connected')

	var received: Array = await client.recv(_payload.size(), TIMEOUT_MS)
	if received[0] != OK:
		_fail('server recv: %s' % error_string(received[0]))
		return

	var sent: Array = client.send(received[1])
	if sent[0] != OK or sent[1] != (received[1] as PackedByteArray).size():
		_fail('server send: %s' % error_string(sent[0]))
		return

	print('[server] echoed %d bytes' % sent[1])


func _on_client_disconnected(_client: AsyncSocket.TcpClient) -> void:
	print('[server] client disconnected')


# --- client ---------------------------------------------------------------

func _run_client() -> void:
	_client = AsyncSocket.TcpClient.new()

	var error: int = await _client.connect_to_host(HOST, PORT, null, TIMEOUT_MS)
	if error != OK:
		_fail('client connect: %s' % error_string(error))
		return
	print('[client] connected')

	var sent: Array = _client.send(_payload)
	if sent[0] != OK or sent[1] != _payload.size():
		_fail('client send: %s (%d/%d bytes)' % [
			error_string(sent[0]), sent[1], _payload.size()])
		return

	var received: Array = await _client.recv(_payload.size(), TIMEOUT_MS)
	if received[0] != OK:
		_fail('client recv: %s' % error_string(received[0]))
		return

	print('[client] received: %s' % (received[1] as PackedByteArray).get_string_from_utf8())
	_client.disconnect_from_host()
	_pass()


# --- result ---------------------------------------------------------------

func _pass() -> void:
	if _finished:
		return
	_finished = true
	print('PASS: echo round-trip')
	if DisplayServer.get_name() == 'headless':
		get_tree().quit(0)


func _fail(message: String) -> void:
	if _finished:
		return
	_finished = true
	push_error('FAIL: ' + message)
	if DisplayServer.get_name() == 'headless':
		get_tree().quit(1)


# --- poll -----------------------------------------------------------------

func _process(_delta: float) -> void:
	if _server != null:
		_server.poll()
	if _client != null:
		_client.poll()
