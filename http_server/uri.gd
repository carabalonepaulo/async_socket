extends RefCounted
class_name Uri

## Minimal RFC 3986-style URI splitter.
## The regex is compiled once and reused by every request.

const PATTERN := "^(([^:/?#]+):)?(//([^/?#]*))?([^?#]*)(\\?([^#]*))?(#(.*))?"

static var _regex: RegEx


var scheme: String
var authority: String
var path: String
var query: String
var fragment: String


func _init(text: String) -> void:
    var result := _compiled_regex().search(text)
    if result == null:
        return

    scheme = result.strings[2]
    authority = result.strings[4]
    path = result.strings[5]
    query = result.strings[7]
    fragment = result.strings[9]


static func _compiled_regex() -> RegEx:
    if _regex == null:
        _regex = RegEx.new()
        _regex.compile(PATTERN)
    return _regex
