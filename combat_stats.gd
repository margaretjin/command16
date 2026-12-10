extends RefCounted
## 플레이테스트용 전투 기록: 팀별 쏜 화살·맞힌 화살, 처치마다 걸린 시간.
## 판이 끝나면 main.gd가 summary()를 화면과 출력 창에 보여 준다.

static var clock := 0.0          # 판이 시작된 뒤 흐른 시간 (일시정지 중에는 멈춤)
static var shots := [0, 0]       # 팀별 쏜 화살 수
static var hits := [0, 0]        # 팀별 적 몸에 맞은 화살 수
static var kill_times := {}      # 역할 → 처치 시간 목록 (첫 피해부터 쓰러질 때까지, 중간에 다 회복하면 다시 잼)


static func reset() -> void:
	clock = 0.0
	shots = [0, 0]
	hits = [0, 0]
	kill_times = {}


static func add_kill(kind: String, seconds: float) -> void:
	if not kill_times.has(kind):
		kill_times[kind] = []
	kill_times[kind].append(seconds)


static func hit_rate(team: int) -> float:
	return float(hits[team]) / shots[team] if shots[team] > 0 else 0.0


static func summary() -> String:
	var lines := []
	lines.append("명중률  아군 %d%% (%d/%d)   적군 %d%% (%d/%d)" % [
			roundi(hit_rate(0) * 100.0), hits[0], shots[0],
			roundi(hit_rate(1) * 100.0), hits[1], shots[1]])
	var names := {"tank": "탱커", "attacker": "공격수", "healer": "힐러"}
	var parts := []
	for kind in ["tank", "attacker", "healer"]:
		if kill_times.has(kind):
			var arr: Array = kill_times[kind]
			var total := 0.0
			for t in arr:
				total += t
			parts.append("%s %.1f초(%d명)" % [names[kind], total / arr.size(), arr.size()])
	if not parts.is_empty():
		lines.append("평균 처치 시간  " + "  ".join(parts))
	lines.append("한 판 길이 %.0f초" % clock)
	return "\n".join(lines)
