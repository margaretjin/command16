extends CanvasLayer
## Esc 일시정지 메뉴: 계속하기 / 재시작.
## 열려 있는 동안 게임(SceneTree)이 멈추고, 이 메뉴만 계속 입력을 받는다.

var game                      # main.gd가 넣어줌


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP

	var center := CenterContainer.new()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var title := Label.new()
	title.text = "일시정지"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 40)
	box.add_child(title)
	box.add_child(_make_button("계속하기 (Esc)", close))
	box.add_child(_make_button("재시작", _on_restart))
	center.add_child(box)
	center.set_anchors_preset(Control.PRESET_FULL_RECT)

	add_child(dim)
	add_child(center)
	visible = false


func _make_button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(220, 44)
	b.pressed.connect(cb)
	return b


func is_open() -> bool:
	return visible


func open() -> void:
	visible = true
	get_tree().paused = true


func close() -> void:
	visible = false
	get_tree().paused = false


func _on_restart() -> void:
	get_tree().paused = false
	game.restart()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
