extends RefCounted
class_name App


var _http_server: AsyncHttpServer
var _middlewares: Array[Callable]
var _statefull_middlewares: Array[Middleware]


func _init(port: int, cap: int = 4096) -> void:
    _middlewares = []
    _statefull_middlewares = []
    _http_server = AsyncHttpServer.new(port, cap)
    _http_server.request_received.connect(_on_request)


func start() -> void:
    _http_server.start()
    for mid in _statefull_middlewares:
        mid.start()


func stop() -> void:
    for mid in _statefull_middlewares:
        mid.stop()
    _http_server.stop()


func poll(timeout_ms: int = 0) -> void:
    _http_server.poll(timeout_ms)
    for mid in _statefull_middlewares:
        mid.update()


func use(middleware: Variant) -> void:
    if middleware is Middleware:
        _middlewares.push_back(middleware.handle)
        _statefull_middlewares.push_back(middleware)
    elif middleware is Callable:
        _middlewares.push_back(middleware)
    else:
        push_error('invalid middleware')


func _on_request(req: HttpRequest, res: HttpResponse) -> void:
    if _middlewares.size() == 0:
        return
    _run_middlewares(req, res, {}, 0)


func _run_middlewares(req: HttpRequest, res: HttpResponse, state: Dictionary, idx: int) -> void:
    if idx >= _middlewares.size():
        return
    _middlewares[idx].call(req, res, state, func(): _run_middlewares(req, res, state, idx + 1))
