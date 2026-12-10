extends CanvasLayer
## 시험용 맵 고르기.
##   - 맵 데이터: data/maps.json(목록과 순서) + data/maps/<id>.json(맵 하나)
##   - 게임 중 M 키: 맵 고르기 창을 열고 닫는다. 창에서 숫자 키나 클릭으로 고르면 그 맵으로 새로 시작.
##   - 고른 맵은 static 변수에 남아서 재시작(씬 다시 불러오기) 뒤에도 유지된다.
## terrain.gd가 이 노드를 만들어 붙이고, 지형을 만들 때 current_map()을 읽는다.

const LIST_PATH := "res://data/maps.json"
const MAP_DIR := "res://data/maps/"

static var current_index := 0

var _panel: Control
var _name_label: Label


# ---------- 데이터 ----------

static func _read_json(path: String) -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("맵 데이터 파일을 읽지 못했습니다: %s" % path)
		return {}
	return parsed


static func map_ids() -> Array:
	return _read_json(LIST_PATH).get("maps", [])


static func load_map(id: String) -> Dictionary:
	return _read_json(MAP_DIR + id + ".json")


## 지금 고른 맵의 데이터. 목록이 비었거나 파일이 없으면 빈 맵(지형 없음).
static func current_map() -> Dictionary:
	var ids := map_ids()
	if ids.is_empty():
		return {}
	current_index = clampi(current_index, 0, ids.size() - 1)
	return load_map(ids[current_index])


# ---------- 화면 ----------

func _ready() -> void:
	layer = 15
	process_mode = Node.PROCESS_MODE_ALWAYS

	_name_label = Label.new()
	_name_label.text = "맵: %s   [M] 맵 바꾸기" % current_map().get("name", "?")
	_name_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_name_label.add_theme_constant_override("outline_size", 5)
	_name_label.add_theme_font_size_override("font_size", 13)
	# 오른쪽 아래 (왼쪽 아래는 지정 버튼 자리)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_name_label.position = Vector2(870, 694)
	_name_label.size = Vector2(400, 20)
	add_child(_name_label)

	_panel = _build_panel()
	add_child(_panel)
	_panel.visible = false


func _build_panel() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	center.add_child(box)

	var title := Label.new()
	title.text = "맵 고르기 (숫자 키 또는 클릭, M·Esc 닫기)"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 26)
	box.add_child(title)

	var ids := map_ids()
	for i in ids.size():
		var m := load_map(ids[i])
		var b := Button.new()
		b.text = "%d. %s%s" % [i + 1, m.get("name", ids[i]), "   (지금 맵)" if i == current_index else ""]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(640, 34)
		b.pressed.connect(_choose.bind(i))
		box.add_child(b)
		var d := Label.new()
		d.text = "    " + str(m.get("test", ""))
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.custom_minimum_size = Vector2(640, 0)
		d.add_theme_font_size_override("font_size", 12)
		d.modulate = Color(1, 1, 1, 0.75)
		box.add_child(d)
	return root


func _open() -> void:
	_panel.visible = true
	get_tree().paused = true


func _close() -> void:
	_panel.visible = false
	get_tree().paused = false


func _choose(i: int) -> void:
	current_index = i
	get_tree().paused = false
	get_tree().reload_current_scene()


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var k: InputEventKey = event
	if _panel.visible:
		# 창이 열려 있으면 키는 모두 여기서 처리 (다시 불러오기 전에 먼저 처리 표시)
		get_viewport().set_input_as_handled()
		if k.keycode == KEY_M or k.keycode == KEY_ESCAPE:
			_close()
		elif k.keycode >= KEY_1 and k.keycode <= KEY_9:
			var i: int = k.keycode - KEY_1
			if i < map_ids().size():
				_choose(i)
	elif k.keycode == KEY_M and not get_tree().paused:
		# 다른 메뉴(일시정지 등)가 열려 있을 때는 열지 않는다
		_open()
		get_viewport().set_input_as_handled()
