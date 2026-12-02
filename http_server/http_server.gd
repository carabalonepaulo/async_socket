extends RefCounted
class_name AsyncHttpServer


signal request_received(request: HttpRequest, response: HttpResponse)


const MAX_LINE := 8192
const MAX_BODY := 8_388_608
const CRLF := '\r\n'
const HEADER_LIMIT := 10_000
const CHUNK_SIZE := 256
const BUFFER_SIZE := 4096


var _socket: AsyncSocket.TcpListener


func _init(port: int, cap := 1024) -> void:
    _socket = AsyncSocket.TcpListener.new('0.0.0.0', port, cap)
    _socket.client_connected.connect(_handle_connect)


func start() -> void:
    assert(_socket.start() == OK)


func stop() -> void:
    _socket.stop()


func poll(timeout_ms: int) -> void:
    _socket.poll(timeout_ms)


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

        if line == '':
            client.disconnect_from_host()
            return false
        elif line != CRLF:
            break
        elif line.length() > MAX_LINE:
            response.send_status(403)
            return false

    # GET /path HTTP/1.1
    parts = line.replace(CRLF, '').split(' ')
    if parts.size() != 3:
        response.send_status(400)
        return true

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

        if line == CRLF:
            break
        elif line.length() > MAX_LINE:
            response.send_status(413)
            return false
        elif line == '':
            return false

        parts = line.split(': ')
        request.headers[parts[0]] = parts[1].replace(CRLF, '')
        count += 1

        if count > HEADER_LIMIT:
            response.send_status(400)
            return false

    # cookies
    if request.headers.has('Cookie'):
        for item in request.headers['Cookie'].split(': '):
            parts = item.split('=')
            if parts.size() != 2:
                response.send_status(400)
                return false
            request.cookies[parts[0]] = parts[1]

    if request.method == 'POST' and request.headers.has('Expect'):
        if request.headers['Expect'].find('100-continue') != -1:
            response.send_status(100)
        else:
            response.send_status(417)

    if request.headers.has('Content-Length'):
        if not request.headers['Content-Length'].is_valid_int():
            response.send_status(400)
            return false

        var content_length: int = request.headers['Content-Length'].to_int()
        if content_length > MAX_BODY:
            response.send_status(413)
            return false

        result = await client.recv(content_length)
        if result[0] != OK:
            response.send_status(400)
            return false
        request.body = result[1]
    elif _has_chunked_encoding(request):
        var size_or_data := 0
        var bytes_to_read := 0
        request.body = PackedByteArray()

        while true:
            if size_or_data % 2 == 0:
                result = await _read_line(client)
                if result[0] != OK:
                    response.send_status(400)
                    return false
                line = result[1].get_string_from_ascii().replace(CRLF, '')
                bytes_to_read = line.hex_to_int()
            else:
                if bytes_to_read == 0:
                    break

                result = await client.recv(bytes_to_read)
                if result[0] != OK:
                    response.send_status(400)
                    return false

                request.body.append_array(result[1])

                result = await client.recv(2)
                if result[0] != OK:
                    response.send_status(400)
                    return false

                var separator = result[1].get_string_from_ascii()
                if separator != CRLF:
                    response.send_status(400)
                    return true
            size_or_data += 1
    elif request.method == 'POST':
        response.send_status(411)
        return true

    request_received.emit(request, response)
    if request.protocol == '1.1' and request.headers.has('Connection') and request.headers['Connection'] == 'close':
        return false
    return true


func _has_chunked_encoding(request: HttpRequest) -> bool:
    if request.headers.has('Transfer-Encoding'):
        if request.headers['Transfer-Encoding'].find('chunked') != -1:
            return request.method == 'POST'
    return false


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
