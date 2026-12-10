extends RefCounted
## data/ 폴더의 JSON 수치를 읽어 오는 곳. 수치는 코드가 아니라 데이터 파일에서 고친다.

static var _cache := {}


static func table(path: String) -> Dictionary:
	if _cache.has(path):
		return _cache[path]
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("데이터 파일을 읽지 못했습니다: %s" % path)
		parsed = {}
	_cache[path] = parsed
	return parsed


static func units() -> Dictionary:
	return table("res://data/units.json")


static func match_rules() -> Dictionary:
	return table("res://data/match.json")
