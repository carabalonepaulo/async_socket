class_name TestRunner
extends Node
## Small async test harness shared by the core and HTTP suites.


var _targets: Array = []
var _failures := 0
var _checks := 0
var _current := ''
var _watchdog: SceneTreeTimer


func _ready() -> void:
	randomize()

	_watchdog = get_tree().create_timer(20.0)
	_watchdog.timeout.connect(_on_timeout)

	await _run_all()

	_watchdog.timeout.disconnect(_on_timeout)

	print('')
	print('checks: %d, failures: %d' % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


## Implemented by each suite.
func _run_all() -> void:
	_fail('TestRunner._run_all() is not implemented')


## Optional hook before every test.
func _before_test() -> void:
	pass


## Optional hook after every test. Override and call super when needed.
func _cleanup() -> void:
	await _cleanup_targets()


func _test(name: String, fn: Callable) -> void:
	_current = name
	print('--- %s' % name)

	await _before_test()
	await fn.call()
	await _cleanup()


func _check(condition: bool, message: String) -> void:
	_checks += 1

	if condition:
		print('  ok: %s' % message)
	else:
		_failures += 1
		print('  FAIL: %s' % message)
		push_error('FAIL [%s]: %s' % [_current, message])


func _fail(message: String) -> void:
	_check(false, message)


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


func _pump(frames: int = 1) -> void:
	for i in frames:
		await get_tree().process_frame


func _process(_delta: float) -> void:
	for i in _targets.size():
		if i >= _targets.size():
			break

		var target = _targets[i]
		if is_instance_valid(target) and target.has_method('poll'):
			target.poll(0)


func _cleanup_targets() -> void:
	for target in _targets:
		if not is_instance_valid(target):
			continue

		if target.has_method('disconnect_from_host'):
			target.disconnect_from_host()
		elif target.has_method('stop'):
			target.stop()

	await _pump(2)
	_targets.clear()
	await _pump(1)


func _on_timeout() -> void:
	push_error('TESTS TIMED OUT')
	print('TESTS TIMED OUT')
	get_tree().quit(2)
