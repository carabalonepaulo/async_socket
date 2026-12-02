class_name Headers
extends RefCounted
## Ordered, case-insensitive HTTP headers with duplicate support.


enum AddMode { IF_ABSENT, APPEND, REPLACE }


class Header extends RefCounted:
	var key: String
	var value: String


	func _init(_key: String, _value: String) -> void:
		key = _key
		value = _value


const TOKEN_EXTRA := "!#$%&'*+-.^_`|~"


static func is_valid_name(name: String) -> bool:
	if name.is_empty():
		return false

	for i in name.length():
		var code := name.unicode_at(i)
		var valid := (
			(code >= 48 and code <= 57)
			or (code >= 65 and code <= 90)
			or (code >= 97 and code <= 122)
		)
		if not valid and not TOKEN_EXTRA.contains(name.substr(i, 1)):
			return false

	return true


static func is_valid_value(value: String) -> bool:
	for i in value.length():
		var code := value.unicode_at(i)
		if code == 0 or code == 10 or code == 13:
			return false
		if code < 32 and code != 9:
			return false
		if code == 127:
			return false

	return true


func validate() -> Error:
	for entry in _entries:
		if not is_valid_name(entry.key) or not is_valid_value(entry.value):
			return ERR_INVALID_PARAMETER
	return OK


var _entries: Array[Header] = []


## Returns the first value for [param key], or [param default] if absent.
func get_value(key: String, default := '') -> String:
	var index := _find(key)
	if index == -1:
		return default
	return _entries[index].value


## Returns every value for [param key], in insertion order.
func get_all(key: String) -> PackedStringArray:
	var result := PackedStringArray()
	for entry in _entries:
		if entry.key.nocasecmp_to(key) == 0:
			result.append(entry.value)
	return result


func has(key: String) -> bool:
	return _find(key) != -1


## Replaces every existing occurrence with a single value.
func set_value(key: String, value: String) -> void:
	var first := _find(key)
	if first == -1:
		_entries.append(Header.new(key, value))
		return

	_entries[first].value = value

	for i in range(_entries.size() - 1, first, -1):
		if _entries[i].key.nocasecmp_to(key) == 0:
			_entries.remove_at(i)


## Adds a value. APPEND keeps duplicates; REPLACE behaves like [method set_value].
func add(key: String, value: String, mode := AddMode.APPEND) -> void:
	match mode:
		AddMode.IF_ABSENT:
			if not has(key):
				_entries.append(Header.new(key, value))
		AddMode.REPLACE:
			set_value(key, value)
		_:
			_entries.append(Header.new(key, value))


## Removes every occurrence of [param key].
func remove(key: String) -> void:
	for i in range(_entries.size() - 1, -1, -1):
		if _entries[i].key.nocasecmp_to(key) == 0:
			_entries.remove_at(i)


## Checks a comma-separated token, e.g. Connection: keep-alive, Upgrade.
func has_token(key: String, token: String) -> bool:
	if token.is_empty():
		return false

	for entry in _entries:
		if entry.key.nocasecmp_to(key) != 0:
			continue

		for part in entry.value.split(','):
			if part.strip_edges().nocasecmp_to(token) == 0:
				return true

	return false


func keys() -> PackedStringArray:
	var result := PackedStringArray()
	var seen := {}

	for entry in _entries:
		var lower := entry.key.to_lower()
		if seen.has(lower):
			continue
		seen[lower] = true
		result.append(entry.key)

	return result


## Serializes one "Key: value" line per entry, preserving duplicates.
func to_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	for entry in _entries:
		lines.append('%s: %s' % [entry.key, entry.value])
	return lines


func size() -> int:
	return _entries.size()


func is_empty() -> bool:
	return _entries.is_empty()


func clear() -> void:
	_entries.clear()


func _find(key: String) -> int:
	for i in _entries.size():
		if _entries[i].key.nocasecmp_to(key) == 0:
			return i
	return -1
