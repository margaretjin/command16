extends Node2D
## 플레이어 한 명의 입력을 명령(Dictionary)으로 바꿔 game.submit_command()로 보낸다.
## 게임 상태(유닛 위치·체력 등)는 여기서 바꾸지 않는다. 선택 상자·부대 지정 같은 화면 쪽 상태만 들고 있다.
## 나중에 온라인이 되면 submit_command 대신 같은 명령을 서버로 보내면 된다.
##
## 명령 형식
##   {"type": "move",   "units": [uid...], "target": Vector2, "attack_move": bool}
##   {"type": "attack", "units": [uid...], "target": 적 uid}
##   {"type": "stop",   "units": [uid...]}

var game                      # main.gd가 넣어줌
var player_id := 0

var dragging := false
var drag_start := Vector2.ZERO
var attack_move_mode := false
var assign_mode := false      # true면 다음 숫자키로 지금 선택한 유닛을 그 번호 무리로 지정
var control_groups := {}      # 번호 → 유닛 배열
var group_slots := 5
var assign_button: Button


func _ready() -> void:
	z_index = 10
	group_slots = int(game.rules.get("group_slots", 5))
	var layer := CanvasLayer.new()
	add_child(layer)
	assign_button = Button.new()
	assign_button.text = "지정 (G)"
	assign_button.toggle_mode = true
	assign_button.focus_mode = Control.FOCUS_NONE   # 키보드 입력을 버튼이 가로채지 않게
	assign_button.position = Vector2(10, 680)
	assign_button.pressed.connect(toggle_assign_mode)
	layer.add_child(assign_button)


func _process(_delta: float) -> void:
	assign_button.button_pressed = assign_mode
	queue_redraw()


# ---------- 내 부대 / 선택 ----------

func my_units() -> Array:
	return game.units_of_player(player_id)


func selected() -> Array:
	var out := []
	for u in my_units():
		if u.selected:
			out.append(u)
	return out


func select_all_mine() -> void:
	for u in my_units():
		u.selected = true


func _uids(units: Array) -> Array:
	var out := []
	for u in units:
		out.append(u.uid)
	return out


func _select_box(a: Vector2, b: Vector2, add: bool) -> void:
	var rect := Rect2(a, b - a).abs()
	if not add:
		for u in my_units():
			u.selected = false
	if rect.size.length() < 6.0:
		var u = game.unit_at(b, game.team_of_player(player_id))
		if u != null and u.owner_id == player_id:
			u.selected = true
	else:
		for u in my_units():
			if rect.has_point(u.global_position):
				u.selected = true


## 지정 모드 켜기/끄기. 켠 뒤 숫자키(1~group_slots)를 누르면 지금 선택한 유닛이 그 번호 무리가 된다.
func toggle_assign_mode() -> void:
	if assign_mode:
		assign_mode = false
	elif not selected().is_empty():
		assign_mode = true
		attack_move_mode = false


func _assign_group(n: int) -> void:
	control_groups[n] = selected()
	assign_mode = false


func group_summary() -> String:
	var parts := []
	for n in range(1, group_slots + 1):
		if not control_groups.has(n):
			continue
		var alive := 0
		for u in control_groups[n]:
			if is_instance_valid(u) and not u.dead:
				alive += 1
		if alive > 0:
			parts.append("%d번(%d명)" % [n, alive])
	return "  ".join(parts)


func _select_group(n: int) -> void:
	if not control_groups.has(n):
		return
	for u in my_units():
		u.selected = false
	for u in control_groups[n]:
		if is_instance_valid(u) and not u.dead:
			u.selected = true


# ---------- 입력 → 명령 ----------

func _send(cmd: Dictionary) -> void:
	if cmd.get("units", []).is_empty():
		return
	game.submit_command(player_id, cmd)


func _unhandled_input(event: InputEvent) -> void:
	# Esc: 공격이동·지정 중이면 취소, 아니면 일시정지 메뉴 (판이 끝난 뒤에도 열 수 있음)
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if attack_move_mode or assign_mode:
			attack_move_mode = false
			assign_mode = false
		else:
			dragging = false
			game.pause_menu.open()
		get_viewport().set_input_as_handled()
		return
	if game.game_over:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var p := get_global_mouse_position()
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				assign_mode = false
				if attack_move_mode:
					attack_move_mode = false
					_send({"type": "move", "units": _uids(selected()), "target": p, "attack_move": true})
					return
				dragging = true
				drag_start = p
			elif dragging:
				dragging = false
				_select_box(drag_start, p, mb.shift_pressed)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			attack_move_mode = false
			var enemy = game.unit_at(p, 1 - game.team_of_player(player_id))
			if enemy != null:
				_send({"type": "attack", "units": _uids(selected()), "target": enemy.uid})
			else:
				_send({"type": "move", "units": _uids(selected()), "target": p, "attack_move": false})

	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_A:
			if not selected().is_empty():
				attack_move_mode = true
				assign_mode = false
		elif k.keycode == KEY_S:
			_send({"type": "stop", "units": _uids(selected())})
		elif k.keycode == KEY_G:
			toggle_assign_mode()
		elif k.keycode >= KEY_1 and k.keycode < KEY_1 + group_slots:
			var n: int = k.keycode - KEY_0
			if assign_mode:
				_assign_group(n)
			else:
				_select_group(n)


# ---------- 그리기 ----------

func _draw() -> void:
	var mouse := get_global_mouse_position()
	if dragging:
		var r := Rect2(drag_start, mouse - drag_start).abs()
		draw_rect(r, Color(0.5, 1, 0.5, 0.15), true)
		draw_rect(r, Color(0.5, 1, 0.5, 0.8), false, 1.0)
	if attack_move_mode:
		draw_arc(mouse, 12.0, 0.0, TAU, 24, Color(1, 0.3, 0.3), 2.0)
