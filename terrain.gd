extends Node2D
## 지형: 벽, 엄폐물, 수풀, 언덕 + 길찾기(AStarGrid2D).
## 맵은 좌우 대칭이라 양 팀이 같은 조건에서 싸운다.
##
##   벽(회색)       : 지나갈 수 없고, 화살과 힐도 막는다
##   엄폐물(모래색) : 안에 있으면 원거리 피해 40% 감소, 대신 이동속도 30% 감소
##   수풀(초록)     : 안에 있으면 적에게 안 보인다 (적이 아주 가까이 오거나, 내가 공격하면 들킴)
##   언덕(갈색)     : 위에 선 공격수는 사거리 +40%

const MAP_SIZE := Vector2(1280, 720)
const CELL := 16
const BUSH_REVEAL_DIST := 70.0

var walls := []
var covers := []
var bushes := []
var hills := []
var astar := AStarGrid2D.new()


func _ready() -> void:
	z_index = -1
	_build_layout()
	_build_grid()


# ---------- 맵 배치 (왼쪽 절반을 적으면 오른쪽은 자동 대칭) ----------

func _build_layout() -> void:
	# 벽
	_add_mirrored(walls, Rect2(360, 150, 30, 140))
	_add_mirrored(walls, Rect2(360, 430, 30, 140))
	_add_mirrored(walls, Rect2(610, 90, 60, 150))    # 가운데 위 (자체 대칭)
	_add_mirrored(walls, Rect2(610, 480, 60, 150))   # 가운데 아래
	# 언덕: 정중앙, 서로 차지하려고 싸우는 곳
	_add_mirrored(hills, Rect2(580, 300, 120, 120))
	# 엄폐물
	_add_mirrored(covers, Rect2(300, 330, 24, 60))   # 출발 지점 앞
	_add_mirrored(covers, Rect2(500, 250, 26, 50))   # 언덕 앞 위
	_add_mirrored(covers, Rect2(500, 420, 26, 50))   # 언덕 앞 아래
	# 수풀: 위·아래 우회로
	_add_mirrored(bushes, Rect2(440, 20, 140, 100))
	_add_mirrored(bushes, Rect2(440, 600, 140, 100))


func _add_mirrored(arr: Array, r: Rect2) -> void:
	arr.append(r)
	var m := Rect2(MAP_SIZE.x - r.position.x - r.size.x, r.position.y, r.size.x, r.size.y)
	if not m.is_equal_approx(r):
		arr.append(m)


# ---------- 길찾기 ----------

func _build_grid() -> void:
	var cols := int(MAP_SIZE.x / CELL)
	var rows := int(MAP_SIZE.y / CELL)
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(CELL, CELL)
	astar.offset = Vector2(CELL / 2.0, CELL / 2.0)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for x in cols:
		for y in rows:
			var cell_rect := Rect2(x * CELL, y * CELL, CELL, CELL)
			for w in walls:
				if cell_rect.intersects(w.grow(10.0)):
					astar.set_point_solid(Vector2i(x, y), true)
					break


func _cell_of(p: Vector2) -> Vector2i:
	var c := Vector2i(int(p.x / CELL), int(p.y / CELL))
	c.x = clampi(c.x, 0, astar.region.size.x - 1)
	c.y = clampi(c.y, 0, astar.region.size.y - 1)
	return c


func _nearest_open(c: Vector2i) -> Vector2i:
	if not astar.is_point_solid(c):
		return c
	for r in range(1, 8):
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				var n := c + Vector2i(dx, dy)
				if astar.is_in_boundsv(n) and not astar.is_point_solid(n):
					return n
	return c


func find_path(from: Vector2, to: Vector2) -> PackedVector2Array:
	var a := _nearest_open(_cell_of(from))
	var b := _nearest_open(_cell_of(to))
	var path := astar.get_point_path(a, b)
	if path.size() > 0 and not in_wall(to, 0.0):
		path[path.size() - 1] = to
	return path


# ---------- 판정 ----------

static func segment_hits_rect(a: Vector2, b: Vector2, r: Rect2) -> bool:
	if r.has_point(a) or r.has_point(b):
		return true
	var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		if Geometry2D.segment_intersects_segment(a, b, c[i], c[(i + 1) % 4]) != null:
			return true
	return false


## 몸 크기(radius)를 고려해 a→b로 곧장 걸어갈 수 있는지
func move_clear(a: Vector2, b: Vector2, radius: float) -> bool:
	for w in walls:
		if segment_hits_rect(a, b, w.grow(radius)):
			return false
	return true


## 화살/힐이 벽에 막히지 않는지
func fire_clear(a: Vector2, b: Vector2) -> bool:
	for w in walls:
		if segment_hits_rect(a, b, w):
			return false
	return true


func in_wall(p: Vector2, radius: float) -> bool:
	for w in walls:
		if w.grow(radius).has_point(p):
			return true
	return false


func in_cover(p: Vector2) -> bool:
	return _in_any(covers, p)


func in_bush(p: Vector2) -> bool:
	return _in_any(bushes, p)


func on_hill(p: Vector2) -> bool:
	return _in_any(hills, p)


func _in_any(arr: Array, p: Vector2) -> bool:
	for r in arr:
		if r.has_point(p):
			return true
	return false


## 벽 안으로 파고든 유닛을 가장 가까운 벽 바깥으로 밀어냄
func push_out(p: Vector2, radius: float) -> Vector2:
	for w in walls:
		var g: Rect2 = w.grow(radius)
		if g.has_point(p):
			var left := p.x - g.position.x
			var right := g.end.x - p.x
			var top := p.y - g.position.y
			var bottom := g.end.y - p.y
			var m: float = min(min(left, right), min(top, bottom))
			if m == left:
				p.x = g.position.x - 0.1
			elif m == right:
				p.x = g.end.x + 0.1
			elif m == top:
				p.y = g.position.y - 0.1
			else:
				p.y = g.end.y + 0.1
	return p


# ---------- 그리기 ----------

func _draw() -> void:
	for r in hills:
		draw_rect(r, Color(0.55, 0.45, 0.28, 0.55))
		draw_rect(r, Color(0.75, 0.62, 0.38, 0.9), false, 2.0)
	for r in covers:
		draw_rect(r, Color(0.78, 0.68, 0.45))
		draw_rect(r, Color(0.35, 0.28, 0.15), false, 2.0)
	for r in bushes:
		draw_rect(r, Color(0.15, 0.45, 0.18, 0.6))
		draw_rect(r, Color(0.1, 0.3, 0.12, 0.9), false, 2.0)
	for r in walls:
		draw_rect(r, Color(0.32, 0.33, 0.35))
		draw_rect(r, Color(0.15, 0.15, 0.17), false, 2.0)
