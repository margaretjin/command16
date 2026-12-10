extends Node2D
## 한 판의 게임 로직: 부대 배치, 명령 처리, AI, 승패.
## 입력은 player_input.gd가 명령으로 바꿔 submit_command()로 넘긴다.
## 플레이어는 자기 부대(owner_id가 자기 번호인 유닛)에만 명령할 수 있고, 나머지 부대는 모두 AI가 움직인다.

const UnitScript := preload("res://unit.gd")
const TerrainScript := preload("res://terrain.gd")
const PlayerInputScript := preload("res://player_input.gd")
const GameData := preload("res://game_data.gd")
const PauseMenuScript := preload("res://pause_menu.gd")
const CombatStats := preload("res://combat_stats.gd")
const MAP_SIZE := Vector2(1280, 720)
const LOCAL_PLAYER := 0       # 이 컴퓨터의 플레이어 번호 (지금은 혼자 + AI)

var rules: Dictionary = GameData.match_rules()
var ai_timer := 0.0
var game_over := false
var hud: Label
var result_label: Label
var terrain
var player_input
var pause_menu
var _units_by_uid := {}
var _next_uid := 1


func _ready() -> void:
	randomize()
	CombatStats.reset()
	ai_timer = float(rules["ai_think_interval"]) - float(rules["ai_start_delay"])   # 시작 후 ai_start_delay초 뒤 AI가 진격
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

	player_input = PlayerInputScript.new()
	player_input.game = self
	player_input.player_id = LOCAL_PLAYER
	add_child(player_input)
	player_input.select_all_mine()

	pause_menu = PauseMenuScript.new()
	pause_menu.game = self
	add_child(pause_menu)


func _spawn_team(team: int, center: Vector2) -> void:
	var dir := 1.0 if team == 0 else -1.0
	# 부대 하나 = 같은 가로줄. 앞줄부터 squad_layout 순서대로 선다.
	var layout: Array = rules["squad_layout"]
	var squads := int(rules["squads_per_team"])
	for col in layout.size():
		for row in squads:
			var u := UnitScript.new()
			u.setup(team, layout[col])
			u.terrain = terrain
			u.party = row + 1
			u.uid = _next_uid
			_next_uid += 1
			if team == team_of_player(LOCAL_PLAYER) and u.party == int(rules["player_squad"]):
				u.owner_id = LOCAL_PLAYER
			u.position = center + Vector2(dir * ((layout.size() - 1) / 2.0 - col) * 34.0,
					(row - (squads - 1) / 2.0) * 42.0)
			add_child(u)
			_units_by_uid[u.uid] = u


func _process(delta: float) -> void:
	if not game_over:
		CombatStats.clock += delta
	_run_ai(delta)
	_update_hud()
	queue_redraw()


func restart() -> void:
	get_tree().reload_current_scene()


# ---------- 조회 ----------

func team_of_player(_player_id: int) -> int:
	return 0   # 지금은 플레이어가 항상 파랑 팀


func team_units(team: int) -> Array:
	return get_tree().get_nodes_in_group("team%d" % team)


func units_of_player(player_id: int) -> Array:
	var out := []
	for u in team_units(team_of_player(player_id)):
		if u.owner_id == player_id and not u.dead:
			out.append(u)
	return out


func unit_by_uid(uid: int):
	var u = _units_by_uid.get(uid)
	if is_instance_valid(u) and not u.dead:
		return u
	return null


func unit_at(p: Vector2, team: int):
	var best = null
	var best_d := INF
	for u in team_units(team):
		if not u.visible:
			continue
		var d: float = u.global_position.distance_to(p)
		if d < u.radius + 6.0 and d < best_d:
			best_d = d
			best = u
	return best


# ---------- 명령 처리 (판정은 여기서만) ----------

func submit_command(player_id: int, cmd: Dictionary) -> void:
	if game_over:
		return
	# 자기 부대 유닛만 골라낸다. 남의 부대·AI 유닛에 대한 명령은 무시한다.
	var units := []
	for id in cmd.get("units", []):
		var u = unit_by_uid(int(id))
		if u != null and u.owner_id == player_id:
			units.append(u)
	if units.is_empty():
		return

	match cmd.get("type", ""):
		"move":
			_command_move(units, cmd["target"], bool(cmd.get("attack_move", false)))
		"attack":
			var target = unit_by_uid(int(cmd["target"]))
			if target != null and target.team != units[0].team \
					and not target.is_hidden_from_team(units[0].team):
				for u in units:
					u.order_attack(target)
		"stop":
			for u in units:
				u.order_stop()


func _command_move(units: Array, target: Vector2, attack_move: bool) -> void:
	var spacing := float(rules["formation_spacing"])
	var n := units.size()
	var cols := int(ceil(sqrt(float(n))))
	var rows := int(ceil(float(n) / cols))
	# 위쪽 병사는 진형 위쪽으로 가도록 정렬 (경로 꼬임 감소)
	units.sort_custom(func(x, y): return x.global_position.y < y.global_position.y)
	for i in n:
		var r := int(i / float(cols))
		var c := i % cols
		var off := Vector2((c - (cols - 1) / 2.0) * spacing, (r - (rows - 1) / 2.0) * spacing)
		units[i].order_move(target + off, attack_move)


# ---------- AI (적 부대 + 플레이어가 없는 아군 부대) ----------

func _run_ai(delta: float) -> void:
	if game_over:
		return
	ai_timer += delta
	if ai_timer < float(rules["ai_think_interval"]):
		return
	ai_timer = 0.0
	for u in get_tree().get_nodes_in_group("units"):
		if not u.is_ai() or u.dead or u.is_healer() or u.has_target() or u.has_move_target:
			continue
		var e = u.find_enemy(INF)
		if e != null:
			u.order_move(e.global_position, true)   # 가장 가까운 적에게 공격이동


# ---------- UI ----------

func _update_hud() -> void:
	var a := team_units(0).size()
	var b := team_units(1).size()
	var mine := units_of_player(LOCAL_PLAYER).size()
	hud.text = "아군 %d (내 부대 %d)  vs  적군 %d        ■ 탱커   ▲ 공격수   ✚ 힐러   발밑 금색 점 = 내 부대\n" % [a, mine, b] \
		+ "[좌클릭 드래그] 내 유닛 선택  [Shift] 추가선택  [우클릭] 이동 / 적 클릭 시 점사  [A + 좌클릭] 공격이동\n" \
		+ "[G 또는 지정 버튼 → 1~5] 선택한 유닛을 그 번호 무리로 지정  [1~5] 무리 선택  [S] 정지  [Esc] 일시정지·재시작   (다른 아군 부대는 AI가 움직입니다)\n" \
		+ "지형: 회색 벽=통과·사격 불가 | 모래색 엄폐물=원거리 피해 -40%, 느려짐 | 초록 수풀=적에게 안 보임 | 갈색 언덕=공격수 사거리 +40%"
	var sel: Array = player_input.selected()
	if not sel.is_empty():
		var counts := {"tank": 0, "attacker": 0, "healer": 0}
		for u in sel:
			counts[u.kind] += 1
		hud.text += "\n선택: 탱커 %d / 공격수 %d / 힐러 %d" % [counts["tank"], counts["attacker"], counts["healer"]]
	var groups: String = player_input.group_summary()
	if groups != "":
		hud.text += "\n무리: " + groups
	if player_input.assign_mode:
		hud.text += "\n▶ 지정할 번호(1~%d)를 누르세요 (Esc 취소)" % player_input.group_slots
	if player_input.attack_move_mode:
		hud.text += "\n▶ 공격이동 지점을 클릭하세요 (Esc 취소)"
	if not game_over and (a == 0 or b == 0):
		game_over = true
		result_label.text = ("승리!" if b == 0 else "패배...") + "\n[Esc] 재시작"
		print("[전투 기록]\n" + CombatStats.summary())
	if game_over:
		hud.text += "\n" + CombatStats.summary()
	elif mine == 0:
		hud.text += "\n내 부대가 전멸했습니다. 아군 AI가 계속 싸웁니다. [Esc] 일시정지·재시작"


func _draw() -> void:
	var gc := Color(1, 1, 1, 0.04)
	for x in range(0, int(MAP_SIZE.x) + 1, 64):
		draw_line(Vector2(x, 0), Vector2(x, MAP_SIZE.y), gc)
	for y in range(0, int(MAP_SIZE.y) + 1, 64):
		draw_line(Vector2(0, y), Vector2(MAP_SIZE.x, y), gc)
