extends Node2D
## 병사 한 명. 역할은 탱커 / 공격수 / 힐러 세 가지.
##   탱커   : 네모(방패) — 체력이 높고 앞에서 근접전
##   공격수 : 세모(화살촉) — 원거리에서 점사
##   힐러   : 동그라미 + 흰 십자 — 공격하지 않고 다친 아군 회복

const MAP_SIZE := Vector2(1280, 720)

const GameData := preload("res://game_data.gd")
const ProjectileScript := preload("res://projectile.gd")
const CombatStats := preload("res://combat_stats.gd")
const AI_OWNER := -1             # owner_id가 이 값이면 AI가 조작하는 유닛

# 밸런스 수치는 data/units.json 에서 읽는다 (밸런스 시트와 같은 값)
var _terrain_rules: Dictionary = GameData.units()["terrain"]

var terrain = null               # main.gd가 넣어줌
var team := 0
var kind := "attacker"
var party := 0                   # 0이면 파티 없음 (부대 번호)
var uid := 0                     # 명령에서 유닛을 가리키는 번호 (main.gd가 붙임)
var owner_id := AI_OWNER         # 이 유닛을 조작하는 플레이어 번호, AI_OWNER면 AI
var max_hp := 100.0
var hp := 100.0
var speed := 80.0
var attack_range := 4.0
var aggro_range := 160.0
var damage := 10.0
var cooldown := 1.0
var radius := 10.0
var projectile_speed := 0.0     # 0이면 즉시 명중 (탱커·힐러)
var projectile_radius := 3.0
var projectile_range_mult := 1.2
var velocity := Vector2.ZERO    # 지난 프레임에 실제로 움직인 속도 (적이 예측 조준에 씀)

var selected := false
var dead := false
var move_target := Vector2.ZERO
var has_move_target := false
var forced_move := false      # true면 적을 무시하고 이동만 (일반 이동)
var attack_target = null      # 힐러에게는 '회복 대상'
var facing := Vector2.RIGHT

var _cd := 0.0
var _flash := 0.0
var _shot_to := Vector2.ZERO
var _hurt := 0.0
var _healed := 0.0
var _reveal := 0.0
var _first_hit_t := -1.0       # 이번에 다치기 시작한 시각 (처치 시간 기록용)

var _path := PackedVector2Array()
var _path_i := 0
var _path_goal := Vector2(-9999, -9999)
var _repath_t := 0.0


func setup(p_team: int, p_kind: String) -> void:
	team = p_team
	kind = p_kind
	var k: Dictionary = GameData.units()["kinds"][kind]
	max_hp = float(k["hp"])
	hp = max_hp
	speed = float(k["speed"])
	attack_range = float(k["range"])
	aggro_range = float(k["aggro"])
	damage = float(k["damage"])
	cooldown = float(k["cooldown"])
	radius = float(k["radius"])
	projectile_speed = float(k.get("projectile_speed", 0.0))
	projectile_radius = float(k.get("projectile_radius", 3.0))
	projectile_range_mult = float(k.get("projectile_range_mult", 1.2))
	facing = Vector2.RIGHT if team == 0 else Vector2.LEFT


func _ready() -> void:
	add_to_group("units")
	add_to_group("team%d" % team)
	_cd = randf() * cooldown


func is_healer() -> bool:
	return kind == "healer"


func is_ranged() -> bool:
	return kind == "attacker"


func is_ai() -> bool:
	return owner_id == AI_OWNER


## 상대 팀(viewer_team)에게 안 보이는 상태인지: 수풀 안 + 최근에 공격 안 함 + 가까이 적 없음
func is_hidden_from_team(viewer_team: int) -> bool:
	if viewer_team == team or terrain == null or _reveal > 0.0:
		return false
	if not terrain.in_bush(global_position):
		return false
	for e in get_tree().get_nodes_in_group("team%d" % viewer_team):
		if not e.dead and e.global_position.distance_to(global_position) < float(_terrain_rules["bush_reveal_dist"]):
			return false
	return true


func effective_range() -> float:
	if is_ranged() and terrain != null and terrain.on_hill(global_position):
		return attack_range * float(_terrain_rules["hill_range_mult"])
	return attack_range


# ---------- 명령 ----------

func order_move(p: Vector2, attack_move: bool) -> void:
	move_target = p
	has_move_target = true
	forced_move = not attack_move
	attack_target = null


func order_attack(t) -> void:
	if is_healer():
		order_move(t.global_position, false)   # 힐러는 공격 대신 그쪽으로 이동
		return
	attack_target = t
	has_move_target = false
	forced_move = false


func order_stop() -> void:
	attack_target = null
	has_move_target = false
	forced_move = false


func has_target() -> bool:
	return _valid(attack_target)


# ---------- 로직 ----------

func _physics_process(delta: float) -> void:
	if dead:
		return
	_cd = max(_cd - delta, 0.0)
	_flash = max(_flash - delta, 0.0)
	_hurt = max(_hurt - delta, 0.0)
	_healed = max(_healed - delta, 0.0)
	_reveal = max(_reveal - delta, 0.0)
	_repath_t -= delta

	var vel := _healer_step(delta) if is_healer() else _fighter_step(delta)

	var before := global_position
	global_position += vel * delta
	global_position += _separation() * 0.5
	if terrain != null:
		global_position = terrain.push_out(global_position, radius)
	global_position = global_position.clamp(Vector2(radius, radius), MAP_SIZE - Vector2(radius, radius))
	velocity = (global_position - before) / delta if delta > 0.0 else Vector2.ZERO

	# 수풀: 아군은 반투명으로, 적은 아예 안 보이게
	if team == 1:
		visible = not is_hidden_from_team(0)
	else:
		modulate.a = 0.5 if (terrain != null and terrain.in_bush(global_position)) else 1.0
	queue_redraw()


func _can_hit(t) -> bool:
	var to_t: Vector2 = t.global_position - global_position
	var gap: float = to_t.length() - radius - t.radius
	if gap > effective_range():
		return false
	if terrain == null or kind == "tank":
		return true
	return terrain.fire_clear(global_position, t.global_position)


func _fighter_step(delta: float) -> Vector2:
	if not _valid(attack_target) or attack_target.is_hidden_from_team(team):
		attack_target = null
	if attack_target == null and not forced_move:
		attack_target = find_enemy(aggro_range)

	if attack_target != null:
		var to_t: Vector2 = attack_target.global_position - global_position
		if to_t.length() > 0.01:
			facing = to_t.normalized()
		if not _can_hit(attack_target):
			return _go_toward(attack_target.global_position, delta)
		if _cd <= 0.0:
			_attack(attack_target)
		return Vector2.ZERO
	return _move_step(delta)


func _healer_step(delta: float) -> Vector2:
	# 직접 이동 명령이 있으면 그걸 우선
	if forced_move and has_move_target:
		return _move_step(delta)

	# 회복 대상: 주변에서 체력 비율이 가장 낮은 아군
	if not _valid(attack_target) or attack_target.hp >= attack_target.max_hp:
		attack_target = _find_injured_ally(aggro_range)

	if attack_target != null:
		var to_t: Vector2 = attack_target.global_position - global_position
		if to_t.length() > 0.01:
			facing = to_t.normalized()
		if not _can_hit(attack_target):
			return _go_toward(attack_target.global_position, delta)
		if _cd <= 0.0:
			_heal(attack_target)
		return Vector2.ZERO

	if has_move_target:
		return _move_step(delta)

	# 할 일이 없으면 같은 파티(없으면 가장 가까운) 아군 전투원 뒤를 따라감
	var buddy = _nearest_ally_fighter()
	if buddy != null:
		var back: Vector2 = buddy.global_position - buddy.facing * 60.0
		if global_position.distance_to(back) > 20.0:
			return _go_toward(back, delta)
	return Vector2.ZERO


func _move_step(delta: float) -> Vector2:
	if not has_move_target:
		return Vector2.ZERO
	if global_position.distance_to(move_target) < 6.0:
		has_move_target = false
		forced_move = false
		return Vector2.ZERO
	return _go_toward(move_target, delta)


## 벽을 돌아서 goal로 가는 속도. 곧장 갈 수 있으면 직선, 아니면 길찾기.
func _go_toward(goal: Vector2, delta: float) -> Vector2:
	var spd := speed
	if terrain != null and terrain.in_cover(global_position):
		spd *= float(_terrain_rules["cover_speed_mult"])

	var next := goal
	if terrain != null and not terrain.move_clear(global_position, goal, radius):
		if _path.is_empty() or _repath_t <= 0.0 or _path_goal.distance_to(goal) > 24.0:
			_path = terrain.find_path(global_position, goal)
			_path_goal = goal
			_path_i = 0
			_repath_t = 0.6
		# 이미 지난 지점이나, 다음 지점이 바로 보이면 건너뜀
		while _path_i < _path.size() - 1 and (
				global_position.distance_to(_path[_path_i]) < 10.0
				or terrain.move_clear(global_position, _path[_path_i + 1], radius)):
			_path_i += 1
		if _path_i < _path.size():
			next = _path[_path_i]
	else:
		_path = PackedVector2Array()

	var d := next - global_position
	if d.length() < 0.01:
		return Vector2.ZERO
	facing = d.normalized()
	return facing * min(spd, d.length() / delta)


func find_enemy(max_dist: float):
	var best = null
	var best_d := max_dist
	for e in get_tree().get_nodes_in_group("team%d" % (1 - team)):
		if e.dead or e.is_hidden_from_team(team):
			continue
		var d: float = global_position.distance_to(e.global_position)
		if d < best_d:
			best_d = d
			best = e
	return best


func _find_injured_ally(max_dist: float):
	var best = null
	var best_ratio := 0.95
	for a in get_tree().get_nodes_in_group("team%d" % team):
		if a.dead:
			continue
		if global_position.distance_to(a.global_position) > max_dist:
			continue
		var r: float = a.hp / a.max_hp
		if r < best_ratio:
			best_ratio = r
			best = a
	return best


func _nearest_ally_fighter():
	var best = null
	var best_d := INF
	for a in get_tree().get_nodes_in_group("team%d" % team):
		if a == self or a.dead or a.is_healer():
			continue
		var d: float = global_position.distance_to(a.global_position)
		if party != 0 and a.party == party:
			d -= 10000.0   # 같은 파티를 우선
		if d < best_d:
			best_d = d
			best = a
	return best


## ranged: 화살에 맞았는지. 쏜 유닛이 이미 쓰러졌어도 엄폐물 감소가 적용되도록 따로 받는다.
func take_damage(amount: float, from, ranged := false) -> void:
	if dead:
		return
	var ranged_hit: bool = ranged or (is_instance_valid(from) and from.is_ranged())
	if ranged_hit and terrain != null and terrain.in_cover(global_position):
		amount *= float(_terrain_rules["cover_damage_mult"])
	if _first_hit_t < 0.0:
		_first_hit_t = CombatStats.clock
	hp -= amount
	_hurt = 0.15
	if hp <= 0.0:
		CombatStats.add_kill(kind, CombatStats.clock - _first_hit_t)
		_die()
		return
	# 맞으면 반격 (힐러 제외, 일반 이동 중이 아니고 할 일이 없을 때)
	if not is_healer() and attack_target == null and not forced_move and _valid(from):
		attack_target = from


func receive_heal(amount: float) -> void:
	if dead:
		return
	hp = min(hp + amount, max_hp)
	if hp >= max_hp:
		_first_hit_t = -1.0
	_healed = 0.3


func _attack(t) -> void:
	_cd = cooldown
	_flash = 0.12
	_reveal = float(_terrain_rules["reveal_time"])
	_shot_to = t.global_position - global_position
	if projectile_speed > 0.0:
		_fire_projectile(t)
	else:
		t.take_damage(damage, self)


## 예측 조준: 대상이 지금 속도 그대로 움직인다고 보고, 화살이 닿는 시점의 위치로 쏜다.
## 쏜 뒤 대상이 방향을 바꾸면 빗나간다.
func _fire_projectile(t) -> void:
	var muzzle := global_position + _shot_to.normalized() * (radius + 2.0)
	var aim: Vector2 = t.global_position
	var lead_t := _intercept_time(t.global_position - muzzle, t.velocity, projectile_speed)
	if lead_t > 0.0:
		aim = t.global_position + t.velocity * lead_t
	var dir := (aim - muzzle).normalized()
	if dir == Vector2.ZERO:
		dir = facing
	facing = dir
	var p := ProjectileScript.new()
	p.team = team
	p.shooter = self
	p.damage = damage
	p.velocity = dir * projectile_speed
	p.hit_radius = projectile_radius
	p.max_dist = effective_range() * projectile_range_mult
	p.terrain = terrain
	p.position = muzzle
	get_parent().add_child(p)
	CombatStats.shots[team] += 1


## |d + v·t| = s·t 를 만족하는 가장 이른 양수 t. 따라잡을 수 없으면 -1.
static func _intercept_time(d: Vector2, v: Vector2, s: float) -> float:
	var a := v.dot(v) - s * s
	var b := 2.0 * d.dot(v)
	var c := d.dot(d)
	if absf(a) < 0.0001:
		return -c / b if b < 0.0 else -1.0
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return -1.0
	var r := sqrt(disc)
	var t1 := (-b - r) / (2.0 * a)
	var t2 := (-b + r) / (2.0 * a)
	var best := INF
	for x in [t1, t2]:
		if x > 0.0 and x < best:
			best = x
	return best if best < INF else -1.0


func _heal(t) -> void:
	_cd = cooldown
	_flash = 0.25
	_reveal = float(_terrain_rules["reveal_time"])
	_shot_to = t.global_position - global_position
	t.receive_heal(damage)


func _die() -> void:
	dead = true
	selected = false
	remove_from_group("units")
	remove_from_group("team%d" % team)
	queue_free()


func _separation() -> Vector2:
	var push := Vector2.ZERO
	for o in get_tree().get_nodes_in_group("units"):
		if o == self:
			continue
		var diff: Vector2 = global_position - o.global_position
		var min_d: float = radius + o.radius + 2.0
		var d := diff.length()
		if d < 0.01:
			push += Vector2(randf() - 0.5, randf() - 0.5)
		elif d < min_d:
			push += diff / d * (min_d - d)
	return push


func _valid(t) -> bool:
	return is_instance_valid(t) and not t.dead


# ---------- 그리기 ----------

func _draw() -> void:
	var base := Color(0.35, 0.6, 1.0) if team == 0 else Color(1.0, 0.4, 0.35)
	if _hurt > 0.0:
		base = base.lerp(Color.WHITE, 0.6)
	elif _healed > 0.0:
		base = base.lerp(Color(0.4, 1.0, 0.4), 0.5)
	var outline := Color(0, 0, 0, 0.7)

	if selected:
		draw_arc(Vector2.ZERO, radius + 5.0, 0.0, TAU, 28, Color(0.5, 1.0, 0.5), 2.0)

	match kind:
		"tank":
			# 두꺼운 테두리의 네모 = 방패
			var r := Rect2(-radius, -radius, radius * 2.0, radius * 2.0)
			draw_rect(r, base)
			draw_rect(r, Color(0.95, 0.95, 0.95), false, 3.0)
		"attacker":
			# 바라보는 방향을 가리키는 세모 = 화살촉
			var f := facing
			var side := Vector2(-f.y, f.x)
			var pts := PackedVector2Array([
				f * (radius + 4.0),
				-f * radius + side * radius,
				-f * radius - side * radius])
			draw_colored_polygon(pts, base)
			pts.append(pts[0])
			draw_polyline(pts, outline, 1.5)
		"healer":
			# 동그라미 + 흰 십자
			draw_circle(Vector2.ZERO, radius, base)
			draw_arc(Vector2.ZERO, radius, 0.0, TAU, 24, outline, 1.5)
			var s := radius * 0.65
			draw_line(Vector2(-s, 0), Vector2(s, 0), Color.WHITE, 3.0)
			draw_line(Vector2(0, -s), Vector2(0, s), Color.WHITE, 3.0)

	# 체력바
	var w := 24.0
	var top := -radius - 9.0
	var ratio := hp / max_hp
	draw_rect(Rect2(-w / 2.0, top, w, 3.0), Color(0, 0, 0, 0.6))
	draw_rect(Rect2(-w / 2.0, top, w * ratio, 3.0), Color(0.3, 1, 0.3) if ratio > 0.4 else Color(1, 0.8, 0.2))

	# 부대 번호 (플레이어가 조작하는 부대는 금색으로 표시)
	if party != 0:
		var label_color := Color(1, 1, 1, 0.85) if is_ai() else Color(1.0, 0.85, 0.3)
		draw_string(ThemeDB.fallback_font, Vector2(w / 2.0 + 2.0, top + 4.0), str(party),
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)
	if not is_ai():
		# 내 부대 표시: 발밑의 금색 점 (언덕 표시·선택 표시와 겹치지 않게)
		draw_circle(Vector2(0, radius + 8.0), 2.5, Color(1.0, 0.85, 0.3))

	# 언덕 위 공격수 표시 (사거리 증가 중)
	if is_ranged() and terrain != null and terrain.on_hill(global_position):
		draw_arc(Vector2.ZERO, radius + 2.0, 0.0, TAU, 20, Color(1.0, 0.85, 0.3, 0.8), 1.5)

	# 공격 / 회복 이펙트
	if _flash > 0.0:
		if is_healer():
			draw_line(Vector2.ZERO, _shot_to, Color(0.4, 1.0, 0.5, _flash / 0.25), 3.0)
		elif projectile_speed <= 0.0:
			var c := Color(1, 1, 0.6, _flash / 0.12)
			draw_line(Vector2.ZERO, _shot_to, c, 1.5 if kind == "attacker" else 3.0)
