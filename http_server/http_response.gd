class_name HttpResponse
extends RefCounted


signal before_send
signal after_send


const CRLF := "\r\n"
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

var headers: Dictionary
var body: String

var _client: AsyncSocket.TcpClient
var _cookies: Array[Cookie]


func _init(client: AsyncSocket.TcpClient):
    _client = client
    _cookies = []


func add_cookie(cookie: Cookie) -> void:
    _cookies.append(cookie)


func remove_cookie(name: String) -> void:
    var index := -1
    for i in _cookies.size():
        if _cookies[i].name == name:
            index = i
            break

    if index != -1:
        _cookies.remove_at(index)


func send(code := 200) -> void:
    emit_signal("before_send")

    var lines := PackedStringArray()
    lines.append("HTTP/1.1 %d %s" % [code, STATUS[code]])

    for key in headers:
        lines.append("%s: %s" % [key, headers[key]])

    if not headers.has("Content-Length") and body != null:
        lines.append("Content-Length: %d" % body.length())

    for cookie in _cookies:
        lines.append("Set-Cookie: %s" % cookie)

    lines.append(CRLF)

    _client.send(CRLF.join(lines).to_ascii_buffer())

    if body != null:
        _client.send(body.to_ascii_buffer())

    emit_signal("after_send")


func send_status(code: int) -> void:
    var buff := "HTTP/1.1 %d %s%s%s" % [code, STATUS[code], CRLF, CRLF]
    _client.send(buff.to_ascii_buffer())
