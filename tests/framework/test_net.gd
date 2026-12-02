class_name TestNet
extends RefCounted
## Network helpers shared by the test suites.


static func free_port() -> int:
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


static func start_listener(cap: int = 8) -> AsyncSocket.TcpListener:
	var base := randi_range(20000, 40000)

	for i in 50:
		var port := base + i
		if port > 60000:
			port = 20000 + (port % 40000)

		var listener := AsyncSocket.TcpListener.new('127.0.0.1', port, cap)
		if listener.start() == OK:
			return listener

	return null
