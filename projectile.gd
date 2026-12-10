extends Node2D
## 날아가는 화살. 쏜 뒤에는 정해진 방향으로 곧게 날아가고,
## 경로에서 처음 닿는 적 몸이나 벽에 막힌다. 아군은 통과한다.
## 대상이 이미 쓰러졌어도 최대 비행 거리까지 계속 날아가 뒤에 있는 적을 맞힐 수 있다.

const CombatStats := preload("res://combat_stats.gd")

var team := 0
var shooter = null               # 쏜 유닛 (쓰러졌을 수 있음)
var damage := 0.0
var velocity := Vector2.ZERO
var hit_radius := 3.0
var max_dist := 200.0
var terrain = null

var _travelled := 0.0


func _ready() -> void:
	add_to_group("projectiles")
	z_index = 1


func _physics_process(delta: float) -> void:
	var from := global_position
	var step := velocity * delta
	var step_len := step.length()
	if _travelled + step_len > max_dist:
		step = step * ((max_dist - _travelled) / step_len) if step_len > 0.0 else Vector2.ZERO
		step_len = step.length()
	var to := from + step

	# 이번 프레임에 지나간 선분에서 가장 먼저 닿는 적
	var best = null
	var best_t := INF
	for e in get_tree().get_nodes_in_group("team%d" % (1 - team)):
		if e.dead:
			continue
		var t := _hit_time(from, step, e.global_position, e.radius + hit_radius)
		if t >= 0.0 and t < best_t:
			best_t = t
			best = e

	# 벽이 적보다 앞에 있으면 벽에 막힘
	var hit_point: Vector2 = to if best == null else from + step * best_t
	if terrain != null and not terrain.fire_clear(from, hit_point):
		queue_free()
		return

	if best != null:
		CombatStats.hits[team] += 1
		best.take_damage(damage, shooter, true)
		queue_free()
		return

	global_position = to
	_travelled += step_len
	if _travelled >= max_dist - 0.01:
		queue_free()
		return
	queue_redraw()


## 선분 from→from+step 위에서 center와의 거리가 r 이하가 되는 가장 이른 비율(0~1). 없으면 -1.
func _hit_time(from: Vector2, step: Vector2, center: Vector2, r: float) -> float:
	var f := from - center
	if f.length_squared() <= r * r:
		return 0.0
	var a := step.dot(step)
	if a < 0.0001:
		return -1.0
	var b := 2.0 * f.dot(step)
	var c := f.dot(f) - r * r
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return -1.0
	var t := (-b - sqrt(disc)) / (2.0 * a)
	return t if t >= 0.0 and t <= 1.0 else -1.0


func _draw() -> void:
	var col := Color(0.75, 0.9, 1.0) if team == 0 else Color(1.0, 0.8, 0.6)
	var dir := velocity.normalized()
	draw_line(-dir * 10.0, Vector2.ZERO, Color(col, 0.5), 2.0)
	draw_circle(Vector2.ZERO, hit_radius, col)
