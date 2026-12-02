extends Node


var _targets: Array = []
var _failures := 0
var _checks := 0
var _current := ''


func _ready() -> void:
	randomize()
	await _run_all()


func _process(_delta: float) -> void:
	for i in _targets.size():
		if i >= _targets.size():
			break
		var target = _targets[i]
		if is_instance_valid(target):
			target.poll(0)


func _run_all() -> void:
	var watchdog := get_tree().create_timer(20.0)
	var on_timeout := func() -> void:
		push_error('TESTS TIMED OUT')
		print('TESTS TIMED OUT')
		get_tree().quit(2)
	watchdog.timeout.connect(on_timeout)

	await _test('connect refused', _test_connect_refused)
	await _test('echo and signals', _test_echo)
	await _test('peer close during recv', _test_peer_close_during_recv)
	await _test('recv timeout recovery', _test_recv_timeout_recovery)
	await _test('concurrent recv', _test_concurrent_recv)
	await _test('injected poll clock', _test_injected_poll_clock)
	await _test('recv_some', _test_recv_some)
	await _test('send preconditions', _test_send_preconditions)
	await _test('listener stop and restart', _test_listener_stop_restart)
	await _test('stop from disconnect handler', _test_stop_from_disconnect_handler)
	await _test('listener capacity', _test_listener_capacity)
	await _test('idle poll budget', _test_idle_poll_budget)

	watchdog.timeout.disconnect(on_timeout)

	print('')
	print('checks: %d, failures: %d' % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _test(name: String, fn: Callable) -> void:
	_current = name
	print('--- %s' % name)
	await fn.call()
	await _cleanup()


func _cleanup() -> void:
	for target in _targets:
		_disconnect_public_signals(target)

	for target in _targets:
		if target is AsyncSocket.TcpClient:
			target.disconnect_from_host()
		elif target is AsyncSocket.TcpListener:
			target.stop()

	await get_tree().process_frame
	await get_tree().process_frame
	_targets.clear()
	await get_tree().process_frame


func _disconnect_public_signals(target: Variant) -> void:
	if target is AsyncSocket.TcpClient:
		_disconnect_signal(target, &'connected')
		_disconnect_signal(target, &'disconnected')
	elif target is AsyncSocket.TcpListener:
		_disconnect_signal(target, &'client_connected')
		_disconnect_signal(target, &'client_disconnected')


func _disconnect_signal(target: Object, signal_name: StringName) -> void:
	for connection in target.get_signal_connection_list(signal_name):
		target.disconnect(signal_name, connection.callable)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print('  ok: %s' % message)
	else:
		_failures += 1
		print('  FAIL: %s' % message)
		push_error('FAIL [%s]: %s' % [_current, message])


func _track(target: Variant) -> Variant:
	_targets.append(target)
	return target


func _untrack(target: Variant) -> void:
	_targets.erase(target)


func _wait_until(predicate: Callable, timeout_ms: int = 1000) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if predicate.call():
			return true
		await get_tree().process_frame
	return predicate.call()


func _make_server(cap: int = 8) -> AsyncSocket.TcpListener:
	var base := randi_range(20000, 40000)
	for i in 50:
		var port := base + i
		if port > 60000:
			port = 20000 + (port % 40000)
		var server := AsyncSocket.TcpListener.new('127.0.0.1', port, cap)
		if server.start() == OK:
			return server
	return null


func _closed_port() -> int:
	var base := randi_range(41000, 45000)
	for i in 50:
		var port := base + i
		if port > 60000:
			port = 41000 + (port % 19000)
		var probe := TCPServer.new()
		if probe.listen(port, '127.0.0.1') == OK:
			probe.stop()
			return port
	return 45999


func _start_recv(client: AsyncSocket.TcpClient, out: Dictionary, timeout_ms: int = 1000) -> void:
	out.result = await client.recv(1, timeout_ms)


func _echo_server(client: AsyncSocket.TcpClient) -> void:
	var received: Array = await client.recv(5, 1000)
	if received[0] == OK:
		client.send(received[1])


func _test_connect_refused() -> void:
	var client := AsyncSocket.TcpClient.new()
	_track(client)

	var port := _closed_port()
	var error: int = await client.connect_to_host('127.0.0.1', port, 250)

	_check(error == ERR_CANT_CONNECT or error == ERR_TIMEOUT, 'connect to a closed port returns an error')
	_check(client.state == AsyncSocket.TcpClient.State.ERROR, 'client state is ERROR after a refused connect')
	_untrack(client)


func _test_echo() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_check(server.host == '127.0.0.1', 'listener host property is set')
	_check(server.capacity == 4, 'listener capacity property is set')
	_track(server)

	var server_state := {'connected': 0, 'disconnected': 0, 'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.connected += 1
		server_state.client = client
		_echo_server(client))
	server.client_disconnected.connect(func(_client: AsyncSocket.TcpClient) -> void:
		server_state.disconnected += 1)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var client_state := {'connected': 0, 'disconnected': 0}
	client.connected.connect(func() -> void:
		client_state.connected += 1)
	client.disconnected.connect(func() -> void:
		client_state.disconnected += 1)

	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'connect_to_host returns OK')
	_check(client.state == AsyncSocket.TcpClient.State.CONNECTED, 'client state is CONNECTED')
	_check(client.is_connected_to_host, 'is_connected_to_host is true')
	_check(client.peer_address == '127.0.0.1', 'peer address is 127.0.0.1')
	_check(client.peer_port == server.port, 'peer port matches the listener')
	_check(client_state.connected == 1, 'connected signal emitted once')

	var second_connect: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(second_connect == ERR_ALREADY_IN_USE, 'connecting an already connected client returns ERR_ALREADY_IN_USE')

	var accepted := await _wait_until(func() -> bool: return server_state.client != null)
	_check(accepted, 'server accepted the client')
	_check(server_state.connected == 1, 'client_connected signal emitted once')

	var sent: Array = client.send('hello'.to_ascii_buffer())
	_check(sent[0] == OK and sent[1] == 5, 'send reports all five bytes')

	var received: Array = await client.recv(5, 1000)
	_check(received[0] == OK, 'recv returns OK')
	_check((received[1] as PackedByteArray).get_string_from_ascii() == 'hello', 'echoed payload matches')

	var empty: Array = client.send(PackedByteArray())
	_check(empty[0] == OK and empty[1] == 0, 'sending an empty buffer returns OK, 0')

	client.disconnect_from_host()
	var closed := await _wait_until(func() -> bool:
		return client.state == AsyncSocket.TcpClient.State.CLOSED)
	_check(closed, 'client reaches CLOSED after disconnect')
	_check(client_state.disconnected == 1, 'disconnected signal emitted once')

	var server_notified := await _wait_until(func() -> bool: return server_state.disconnected == 1)
	_check(server_notified, 'server emits client_disconnected once')


func _test_peer_close_during_recv() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var server_state := {'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.client = client)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server_state.client != null)

	server_state.client.disconnect_from_host()

	var received: Array = await client.recv(1, 1000)
	_check(received[0] == ERR_CONNECTION_ERROR, 'pending recv fails on peer close')
	_check(received[1] == null, 'error result carries null data')
	_check(client.state != AsyncSocket.TcpClient.State.CONNECTED, 'client is not connected after peer close')


func _test_recv_timeout_recovery() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var server_state := {'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.client = client)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server_state.client != null)

	var timed_out: Array = await client.recv(1, 60)
	_check(timed_out[0] == ERR_TIMEOUT, 'recv returns ERR_TIMEOUT')
	_check(timed_out[1] == null, 'timeout result carries null data')
	_check(client.state == AsyncSocket.TcpClient.State.CONNECTED, 'client stays connected after timeout')

	server_state.client.send('ab'.to_ascii_buffer())
	await get_tree().create_timer(0.03).timeout

	var partial_timeout: Array = await client.recv(5, 60)
	_check(partial_timeout[0] == ERR_TIMEOUT, 'recv times out while waiting for the full size')

	server_state.client.send('cde'.to_ascii_buffer())

	var received: Array = await client.recv(5, 500)
	_check(received[0] == OK, 'recv works after a timeout')
	_check((received[1] as PackedByteArray).get_string_from_ascii() == 'abcde', 'timeout did not consume buffered bytes')


func _test_concurrent_recv() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var server_state := {'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.client = client)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server_state.client != null)

	var first_state := {}
	_start_recv(client, first_state)

	var second: Array = await client.recv(1, 1000)
	_check(second[0] == ERR_BUSY, 'second concurrent recv returns ERR_BUSY')

	server_state.client.send('z'.to_ascii_buffer())

	var completed := await _wait_until(func() -> bool: return first_state.has('result'))
	_check(completed, 'first recv completes')
	if completed:
		_check(first_state.result[0] == OK, 'first recv returns OK')


func _test_injected_poll_clock() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var server_state := {'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.client = client)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server_state.client != null)

	_untrack(client)
	var recv_state := {}
	_start_recv(client, recv_state, 100)

	client._poll(1000, 0)
	client._poll(1050, 0)
	var timed_out := client._poll(1101, 0)
	_check(timed_out, 'poll reports work when it times out a recv')
	_check(recv_state.has('result') and recv_state.result[0] == ERR_TIMEOUT, 'injected clock triggers recv timeout')
	_check(client._poll(1102, 0) == false, 'poll returns false when idle')

	client.disconnect_from_host()
	client._poll(1103, 0)
	_check(client.state == AsyncSocket.TcpClient.State.CLOSED, 'client closes after manual poll')


func _test_recv_some() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var server_state := {'client': null}
	server.client_connected.connect(func(client: AsyncSocket.TcpClient) -> void:
		server_state.client = client)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server_state.client != null)

	server_state.client.send('abc'.to_ascii_buffer())

	var text := ''
	var deadline := Time.get_ticks_msec() + 500
	while text.length() < 3 and Time.get_ticks_msec() < deadline:
		var part: Array = await client.recv_some(10, 500)
		if part[0] != OK:
			break
		text += (part[1] as PackedByteArray).get_string_from_ascii()
	_check(text == 'abc', 'recv_some returns the available payload')

	var zero: Array = await client.recv_some(0, 0)
	_check(zero[0] == OK and (zero[1] as PackedByteArray).is_empty(), 'recv_some(0) returns an empty buffer')

	var exact_zero: Array = await client.recv(0, 0)
	_check(exact_zero[0] == OK and (exact_zero[1] as PackedByteArray).is_empty(), 'recv(0) returns an empty buffer')

	var invalid: Array = await client.recv(-1, 0)
	_check(invalid[0] == ERR_INVALID_PARAMETER and invalid[1] == null, 'recv(-1) returns ERR_INVALID_PARAMETER')


func _test_send_preconditions() -> void:
	var client := AsyncSocket.TcpClient.new()

	var sent: Array = client.send('x'.to_ascii_buffer())
	_check(sent[0] == ERR_UNAVAILABLE and sent[1] == 0, 'send on a closed client returns ERR_UNAVAILABLE')

	var received: Array = await client.recv(1, 0)
	_check(received[0] == ERR_UNAVAILABLE and received[1] == null, 'recv on a closed client returns ERR_UNAVAILABLE')


func _test_listener_stop_restart() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server.client_count == 1)

	server.stop()
	_check(server.is_listening == false, 'listener is stopped')
	_check(server.client_count == 0, 'client slots are released on stop')

	var client_closed := await _wait_until(func() -> bool:
		return client.state == AsyncSocket.TcpClient.State.CLOSED)
	_check(client_closed, 'connected client is closed by stop')

	var restart: int = server.start()
	_check(restart == OK, 'listener restarts')

	var client2 := AsyncSocket.TcpClient.new()
	_track(client2)
	var error2: int = await client2.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error2 == OK, 'client connects after restart')
	await _wait_until(func() -> bool: return server.client_count == 1)
	_check(server.client_count == 1, 'restarted listener accepts clients')


func _test_stop_from_disconnect_handler() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var stopped := {'value': false}
	var server_ref: WeakRef = weakref(server)
	server.client_disconnected.connect(func(_client: AsyncSocket.TcpClient) -> void:
		stopped.value = true
		var target = server_ref.get_ref()
		if target != null:
			target.stop())

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server.client_count == 1)

	client.disconnect_from_host()
	var handled := await _wait_until(func() -> bool: return stopped.value)
	_check(handled, 'client_disconnected handler ran')
	_check(server.is_listening == false, 'listener stopped from the handler')

	var restart: int = server.start()
	_check(restart == OK, 'listener restarts after stop from handler')


func _test_listener_capacity() -> void:
	var server := _make_server(1)
	_check(server != null, 'listener started with capacity 1')
	if server == null:
		return
	_track(server)

	var client1 := AsyncSocket.TcpClient.new()
	_track(client1)
	var error1: int = await client1.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error1 == OK, 'first client connects')
	await _wait_until(func() -> bool: return server.client_count == 1)

	var client2 := AsyncSocket.TcpClient.new()
	_track(client2)
	var error2: int = await client2.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error2 == OK or error2 == ERR_CANT_CONNECT, 'second connect is accepted or refused')

	var one_closed := await _wait_until(func() -> bool:
		return client1.state != AsyncSocket.TcpClient.State.CONNECTED or client2.state != AsyncSocket.TcpClient.State.CONNECTED, 1500)
	_check(one_closed, 'the excess connection is closed')
	_check(server.client_count <= 1, 'listener never owns more than its capacity')


func _test_idle_poll_budget() -> void:
	var server := _make_server(4)
	_check(server != null, 'listener started')
	if server == null:
		return
	_track(server)

	var client := AsyncSocket.TcpClient.new()
	_track(client)
	var error: int = await client.connect_to_host('127.0.0.1', server.port, 1000)
	_check(error == OK, 'client connected')
	await _wait_until(func() -> bool: return server.client_count == 1)

	var start := Time.get_ticks_usec()
	client.poll(100)
	var elapsed_ms := (Time.get_ticks_usec() - start) / 1000.0
	_check(elapsed_ms < 80.0, 'idle poll returns before spending its budget')
