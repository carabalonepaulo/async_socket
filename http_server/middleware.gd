extends RefCounted
class_name Middleware


func start() -> void:
    pass


func stop() -> void:
    pass


func update() -> void:
    pass


func handle(_req: HttpRequest, _res: HttpResponse, _state: Dictionary, next: Callable) -> void:
    next.call()
