extends Middleware
class_name Router


var _routes: Array[Route]


func start() -> void:
    for r in _routes:
        if r.handler is Middleware:
            r.handler.start()


func stop() -> void:
    for r in _routes:
        if r.handler is Middleware:
            r.handler.stop()


func handle(req: HttpRequest, res: HttpResponse, state: Dictionary, next: Callable) -> void:
    if !state.has('router/path'):
        var _path := req.uri.path
        if !_path.ends_with('/'):
            _path = _path + '/'
        state['router/path'] = _path

    var path := state['router/path'] as String
    for r in _routes:
        var result := r.regex.search(path)
        if result == null:
            continue

        var params := {}
        for key in result.names:
            params[key] = result.strings[result.names[key]]
        state['params'] = params

        var sub_path = path.substr(result.get_end(), path.length())
        state['router/path'] = sub_path

        await r.fn.call(req, res, state, next)
        return

    await next.call()


func use(path: String, handler: Variant) -> void:
    var fn: Callable
    if handler is Middleware:
        fn = handler.handle
    elif handler is Callable:
        fn = handler
    else:
        push_error('invalid middleware')
        return
    _routes.push_back(Route.new(path, handler, fn))


class Route extends RefCounted:
    var path: String
    var handler: Variant
    var fn: Callable
    var regex: RegEx


    func _init(_path: String, _handler: Variant, _fn: Callable) -> void:
        path = _path
        handler = _handler
        fn = _fn
        regex = _create_regex()


    func _create_regex() -> RegEx:
        var pattern = r':(\w+)'
        var rgx = RegEx.new()
        rgx.compile(pattern)

        var result := path
        var matches = rgx.search_all(path)

        matches.reverse()
        for m in matches:
            var n = m.get_string(1)
            result = result.substr(0, m.get_start()) + '(?<' + n + '>[^/]+)' + result.substr(m.get_end())

        var final_regex = RegEx.new()
        final_regex.compile(result)
        return final_regex
