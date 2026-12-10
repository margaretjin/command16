extends Node2D
## 16 vs 16 탑뷰 지휘 게임: 입력, 선택, 명령, 적 AI, 승패 처리.

const UnitScript := preload("res://unit.gd")
const TerrainScript := preload("res://terrain.gd")
const MAP_SIZE := Vector2(1280, 720)
const TEAM_SIZE := 16
const FORMATION_SPACING := 28.0

var dragging := false
var drag_start := Vector2.ZERO
var attack_move_mode := false
var control_groups := {}
var ai_timer := -3.0          # 시작 후 약 4초 뒤 적이 진격
var game_over := false
var hud: Label
var result_label: Label
var terrain


func _ready() -> void:
	randomize()
	terrain = TerrainScript.new()
	add_child(terrain)

	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(10, 6)
	hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	hud.add_theme_constant_override("outline_size", 5)
	hud.add_theme_font_size_override("font_size", 13)
	layer.add_child(hud)
	result_label = Label.new()
	result_label.add_theme_font_size_override("font_size", 56)
	result_label.position = Vector2(MAP_SIZE.x / 2.0 - 120.0, MAP_SIZE.y / 2.0 - 50.0)
	layer.add_child(result_label)

	_spawn_team(0, Vector2(200, MAP_SIZE.y / 2.0))
	_spawn_team(1, Vector2(MAP_SIZE.x - 200, MAP_SIZE.y / 2.0))


func _spawn_team(team: int, center: Vector2) -> void:
	var dir := 1.0 if team == 0 else -1.0
	# 앞줄부터: 탱커 4, 공격수 8, 힐러 4 (4열 x 4행 = 16명)
	# 같은 가로줄 4명이 한 파티: 탱커 1 + 공격수 2 + 힐러 1
	var columns := ["tank", "attacker", "attacker", "healer"]
	for i in TEAM_SIZE:
		var col := int(i / 4.0)
		var row := i % 4
		var u := UnitScript.new()
		u.setup(team, columns[col])
		u.terrain = terrain
		u.party = row + 1
		u.position = center + Vector2(dir * (1.5 - col) * 34.0, (row - 1.5) * 42.0)
		add_child(u)
		if team == 0:
			if not control_groups.has(u.party):
				control_groups[u.party] = []
			control_groups[u.party].append(u)


func _process(delta: float) -> void:
	_run_ai(delta)
	_update_hud()
	queue_redraw()


# ---------- 입력 ----------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var p := get_global_mouse_position()
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if attack_move_mode:
					attack_move_mode = false
					_command_move(p, true)
					return
				dragging = true
				drag_start = p
			elif dragging:
				dragging = false
				_select_box(drag_start, p, mb.shift_pressed)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			attack_move_mode = false
			var enemy = _unit_at(p, 1)
			if enemy != null:
				for u in _selected():
					u.order_attack(enemy)
			else:
				_command_move(p, false)

	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_A:
			if not _selected().is_empty():
				attack_move_mode = true
		elif k.keycode == KEY_S:
			for u in _selected():
				u.order_stop()
		elif k.keycode == KEY_R:
			get_tree().reload_current_scene()
		elif k.keycode == KEY_ESCAPE:
			attack_move_mode = false
		elif k.keycode >= KEY_1 and k.keycode <= KEY_9:
			var n: int = k.keycode - KEY_0
			if k.ctrl_pressed:
				control_groups[n] = _selected()
			else:
				_select_group(n)


# ---------- 선택 ----------

func _team_units(team: int) -> Array:
	return get_tree().get_nodes_in_group("team%d" % team)


func _selected() -> Array:
	var out := []
	for u in _team_units(0):
		if u.selected and not u.dead:
			out.append(u)
	return out


func _select_box(a: Vector2, b: Vector2, add: bool) -> void:
	var rect := Rect2(a, b - a).abs()
	if not add:
		for u in _team_units(0):
			u.selected = false
	if rect.size.length() < 6.0:
		var u = _unit_at(b, 0)
		if u != null:
			u.selected = true
	else:
		for u in _team_units(0):
			if rect.has_point(u.global_position):
				u.selected = true


func _select_group(n: int) -> void:
	if not control_groups.has(n):
		return
	for u in _team_units(0):
		u.selected = false
	for u in control_groups[n]:
		if is_instance_valid(u) and not u.dead:
			u.selected = true


func _unit_at(p: Vector2, team: int):
	var best = null
	var best_d := INF
	for u in _team_units(team):
		if not u.visible:
			continue
		var d: float = u.global_position.distance_to(p)
		if d < u.radius + 6.0 and d < best_d:
			best_d = d
			best = u
	return best


# ---------- 명령 ----------

func _command_move(target: Vector2, attack_move: bool) -> void:
	var sel := _selected()
	if sel.is_empty():
		return
	var n := sel.size()
	var cols := int(ceil(sqrt(float(n))))
	var rows := int(ceil(float(n) / cols))
	# 위쪽 병사는 진형 위쪽으로 가도록 정렬 (경로 꼬임 감소)
	sel.sort_custom(func(x, y): return x.global_position.y < y.global_position.y)
	for i in n:
		var r := int(i / float(cols))
		var c := i % cols
		var off := Vector2((c - (cols - 1) / 2.0) * FORMATION_SPACING,
				(r - (rows - 1) / 2.0) * FORMATION_SPACING)
		sel[i].order_move(target + off, attack_move)


# ---------- 적 AI ----------

func _run_ai(delta: float) -> void:
	if game_over:
		return
	ai_timer += delta
	if ai_timer < 1.0:
		return
	ai_timer = 0.0
	for u in _team_units(1):
		if u.dead or u.is_healer() or u.has_target() or u.has_move_target:
			continue
		var e = u.find_enemy(INF)
		if e != null:
			u.order_move(e.global_position, true)   # 가장 가까운 적에게 공격이동


# ---------- UI / 그리기 ----------

func _update_hud() -> void:
	var a := _team_units(0).size()
	var b := _team_units(1).size()
	hud.text = "아군 %d  vs  적군 %d        ■ 탱커(앞줄, 체력 높음)   ▲ 공격수(원거리 점사)   ✚ 힐러(아군 회복)\n" % [a, b] \
		+ "[좌클릭 드래그] 선택  [Shift] 추가선택  [우클릭] 이동 / 적 클릭 시 공격  [A + 좌클릭] 공격이동\n" \
		+ "[1~4] 파티 선택 (탱1·공2·힐1)  [Ctrl+숫자] 부대 다시 지정  [S] 정지  [R] 재시작\n" \
		+ "지형: 회색 벽=통과·사격 불가 | 모래색 엄폐물=원거리 피해 -40%, 느려짐 | 초록 수풀=적에게 안 보임 | 갈색 언덕=공격수 사거리 +40%"
	var sel := _selected()
	if not sel.is_empty():
		var counts := {"tank": 0, "attacker": 0, "healer": 0}
		for u in sel:
			counts[u.kind] += 1
		hud.text += "\n선택: 탱커 %d / 공격수 %d / 힐러 %d" % [counts["tank"], counts["attacker"], counts["healer"]]
	if attack_move_mode:
		hud.text += "\n▶ 공격이동 지점을 클릭하세요 (Esc 취소)"
	if not game_over and (a == 0 or b == 0):
		game_over = true
		result_label.text = "승리!" if b == 0 else "패배..."


func _draw() -> void:
	var gc := Color(1, 1, 1, 0.04)
	for x in range(0, int(MAP_SIZE.x) + 1, 64):
		draw_line(Vector2(x, 0), Vector2(x, MAP_SIZE.y), gc)
	for y in range(0, int(MAP_SIZE.y) + 1, 64):
		draw_line(Vector2(0, y), Vector2(MAP_SIZE.x, y), gc)

	var mouse := get_global_mouse_position()
	if dragging:
		var r := Rect2(drag_start, mouse - drag_start).abs()
		draw_rect(r, Color(0.5, 1, 0.5, 0.15), true)
		draw_rect(r, Color(0.5, 1, 0.5, 0.8), false, 1.0)
	if attack_move_mode:
		draw_arc(mouse, 12.0, 0.0, TAU, 24, Color(1, 0.3, 0.3), 2.0)
