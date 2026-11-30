extends RefCounted
## Honest odds, shown before every throw. Built from each die's real face distribution
## (dice.gd dist(), measured by stats.gd), so loaded dice and odd faces are reflected.
##
## Single final throws are enumerated exactly. Anything with more tries ahead, Echo runes or
## too many combinations is simulated: the rest of the challenge is played out by the same
## greedy policy the balance bots use.

const Dice := preload("res://scripts/rules/dice.gd")
const S := preload("res://scripts/rules/scoring.gd")
const Challenge := preload("res://scripts/rules/challenge.gd")

const EXACT_LIMIT := 6000
const ECHO_CHAIN := 3


## Throw dice in pure code (fast dice, bots, simulations). Echo faces chain up to 3 times.
static func roll(dice: Array, rng: RandomNumberGenerator) -> Array:
	var ts: Array = []
	for d in dice:
		var t := S.make_thrown(d, Dice.sample(d, rng))
		var face: int = t.face
		var chain := 0
		while Dice.face_rune(d, face) == "echo" and chain < ECHO_CHAIN:
			face = Dice.sample(d, rng)
			t.echo += Dice.face_n(d, face)
			chain += 1
		ts.append(t)
	return ts


## Expected value of a die in a slot of this aspect (for choosing what to throw).
static func expected_in(die: Dictionary, aspect: String) -> float:
	var p := Dice.dist(die)
	var s := 0.0
	for i in die.sides:
		var t := S.make_thrown(die, i)
		s += p[i] * S.slot_value(t, S.face_n(t), aspect)
	return s


static func best_slot_value(die: Dictionary, slots: Array) -> float:
	var b := 0.0
	for sl in slots:
		b = maxf(b, expected_in(die, sl.aspect))
	return b


## Which dice a sensible player throws from this hand. Trials weigh rushing against keeping
## dice back for later tries.
static func pick(hand: Array, slots: Array, n_max: int, run = null) -> Array:
	var ranked := hand.duplicate()
	ranked.sort_custom(func(a, b): return best_slot_value(a, slots) > best_slot_value(b, slots))
	var n := mini(n_max, ranked.size())
	if run != null and run.kind == "trial" and n >= 3:
		var left: int = run.danger_size - run.danger
		var need := S.shortfall(run.progress, run.slots)
		var e_full := 0.0
		for i in n:
			e_full += best_slot_value(ranked[i], slots)
		var e_care := e_full - best_slot_value(ranked[n - 1], slots)
		var careful_total := e_care * left
		var rush_total := e_full * (left / 2) + (e_care if left % 2 == 1 else 0.0)
		# Rush when it gets there faster with the same safety, or when only one tick is left anyway.
		if left > 1 and (careful_total >= rush_total or e_care * mini(left, 2) >= need * 1.1):
			n -= 1
	return ranked.slice(0, n)


# ------------------------------------------------------------------ tests and trials

## Chance of each tier if these dice are thrown now. ctx: kind, pity, shaking.
## pouch (optional) lets later tries draw realistically; otherwise later tries reuse the hand.
static func challenge_odds(run, dice: Array, ctx: Dictionary, hand: Array = [], pouch = null, samples := 500,
		rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.seed = 7
	var tiers := [0.0, 0.0, 0.0, 0.0]
	if dice.is_empty():
		tiers[run.tier()] = 1.0
		return {"tiers": tiers, "exact": true}
	var final: bool = run.is_final(dice.size())
	var has_echo := dice.any(func(d): return d.faces.any(func(f): return f.rune == "echo"))
	var combos := 1
	for d in dice:
		combos *= int(d.sides)
	if final and not has_echo and combos <= EXACT_LIMIT:
		return _exact(run, dice, ctx)
	var hand_n: int = pouch.hand_size() if pouch != null else hand.size()
	for k in samples:
		var pool: Array = pouch.draw_pile.duplicate() if pouch != null else []
		pool.shuffle()
		var spare := hand.filter(func(d): return not dice.has(d))
		tiers[_playout(run, dice, ctx, spare, pool, hand_n, rng)] += 1.0
	for i in 4:
		tiers[i] /= samples
	return {"tiers": tiers, "exact": false}


## Play one throw of `dice`, then the rest of the challenge by the greedy policy, drawing later
## Hands from `pool`. Returns the tier reached.
static func _playout(run, dice: Array, ctx: Dictionary, spare: Array, pool: Array, hand_n: int,
		rng: RandomNumberGenerator) -> int:
	var sim = clone(run)
	var ts := roll(dice, rng)
	var ev := S.evaluate(ts, ctx)
	var best := S.best_assignment(ts, ev, sim.slots, sim.progress, sim.is_final(ts.size()))
	sim.apply(ts, ev, best)
	if not sim.over and sim.is_met():
		sim.stop()  # a cautious player takes the Success
	var c2 := ctx.duplicate()
	c2.pity = false
	while not sim.over:
		while spare.size() < hand_n and not pool.is_empty():
			spare.append(pool.pop_back())
		if spare.is_empty():
			spare = dice.duplicate()
		var p2 := pick(spare, sim.slots, sim.effort, sim)
		var ts2 := roll(p2, rng)
		var ev2 := S.evaluate(ts2, c2)
		var b2 := S.best_assignment(ts2, ev2, sim.slots, sim.progress, sim.is_final(ts2.size()))
		sim.apply(ts2, ev2, b2)
		for d in p2:
			spare.erase(d)
		if not sim.over and sim.is_met():
			sim.stop()
	return sim.tier()


static func _exact(run, dice: Array, ctx: Dictionary) -> Dictionary:
	var tiers := [0.0, 0.0, 0.0, 0.0]
	var dists: Array = []
	for d in dice:
		dists.append(Dice.dist(d))
	var n := dice.size()
	var idx: Array = []
	idx.resize(n)
	idx.fill(0)
	while true:
		var p := 1.0
		var ts: Array = []
		for i in n:
			p *= dists[i][idx[i]]
			ts.append(S.make_thrown(dice[i], idx[i]))
		var ev := S.evaluate(ts, ctx)
		var best := S.best_assignment(ts, ev, run.slots, run.progress, true)
		var prog: Array = []
		for k in run.slots.size():
			prog.append(int(run.progress[k]) + best.totals[k])
		var t := S.tier_of(prog, run.slots, run.high_table_hit or ev.combos.high_table, run.triple_hit or ev.combos.triple)
		tiers[t] += p
		# next combination
		var k2 := 0
		while k2 < n:
			idx[k2] += 1
			if idx[k2] < dice[k2].sides:
				break
			idx[k2] = 0
			k2 += 1
		if k2 == n:
			break
	return {"tiers": tiers, "exact": true}


static func clone(run):
	var c = Challenge.new()
	c.kind = run.kind
	c.title = run.title
	c.slots = run.slots
	c.progress = run.progress.duplicate()
	c.effort = run.effort
	c.tries_total = run.tries_total
	c.tries_used = run.tries_used
	c.danger_size = run.danger_size
	c.danger = run.danger
	c.triple_hit = run.triple_hit
	c.high_table_hit = run.high_table_hit
	c.over = run.over
	return c


## Odds for an approach before the Hand is drawn: Hands are dealt at random from what the
## Pouch would draw (the dice already in hand, topped up from the draw pile), and each is played
## out to the end by the greedy policy. Shown to the player only as a coarse word (manner.gd).
static func approach_odds(def: Dictionary, aspect: String, pouch, ctx: Dictionary, samples := 300,
		rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.seed = 5
	var run = Challenge.create(def, aspect)
	var tiers := [0.0, 0.0, 0.0, 0.0]
	var hand_n: int = pouch.hand_size()
	for k in samples:
		var deal := _deal(pouch, hand_n, rng)
		var dice := pick(deal.hand, run.slots, run.effort, run)
		if dice.is_empty():
			tiers[S.FAIL] += 1.0
			continue
		var spare: Array = deal.hand.filter(func(d): return not dice.has(d))
		tiers[_playout(run, dice, ctx, spare, deal.pool, hand_n, rng)] += 1.0
	for i in 4:
		tiers[i] /= samples
	return {"tiers": tiers, "exact": false, "chance": tiers[2] + tiers[3]}


## A Hand as the Pouch would deal it now, and what is left to draw after it.
static func _deal(pouch, hand_n: int, rng: RandomNumberGenerator) -> Dictionary:
	var hand: Array = pouch.hand.duplicate()
	var pool: Array = pouch.draw_pile.duplicate()
	_shuffle(pool, rng)
	if pool.size() < hand_n - hand.size():
		var more: Array = pouch.discard.duplicate()
		_shuffle(more, rng)
		pool = more + pool
	while hand.size() < hand_n and not pool.is_empty():
		hand.append(pool.pop_back())
	return {"hand": hand, "pool": pool}


static func _shuffle(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = arr[i]
		arr[i] = arr[j]
		arr[j] = t


## A contest approach before the Hand is drawn: whole contests played out by the greedy policy
## with Hands dealt at random from the Pouch.
static func contest_approach(contest, pouch, samples := 200, rng: RandomNumberGenerator = null) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.seed = 5
	var hand_n: int = pouch.hand_size()
	var tiers := [0.0, 0.0, 0.0, 0.0]
	var e := 0.0
	var caught := 0.0
	var Contest = load("res://scripts/rules/contest.gd")
	for k in samples:
		var deal := _deal(pouch, hand_n, rng)
		var hand: Array = deal.hand
		var pool: Array = deal.pool
		var sim = Contest.create(contest.opponent, contest.aspect)
		sim.resolve_start = contest.resolve_start
		sim.resolve = contest.resolve
		while not sim.over:
			var vals: Array = []
			for d in sim.begin_round():
				vals.append(rng.randi_range(1, int(d.sides)))
			sim.set_opponent_throw(vals)
			while hand.size() < hand_n and not pool.is_empty():
				hand.append(pool.pop_back())
			var dice := pick(hand, [{"aspect": sim.aspect}], sim.effort)
			if dice.is_empty():
				break
			if sim.round_no == 1:
				for d in dice:
					e += expected_in(d, sim.aspect)
				caught += sim.catch_odds(dice)
			var ts := roll(dice, rng)
			var ev := S.evaluate(ts, {"kind": "contest"})
			var b: Dictionary = sim.best_assignment(ts, ev)
			sim.resolve_round(ts, ev, b.assign, b.pair_pick, rng)
			for d in dice:
				hand.erase(d)
		tiers[sim.tier()] += 1.0
	for i in 4:
		tiers[i] /= samples
	return {"tiers": tiers, "expected": e / samples, "resolve": contest.resolve, "catch": caught / samples,
		"chance": tiers[2] + tiers[3]}


# ------------------------------------------------------------------ contests and combat

## This round of a contest, with the opponent's throw already on the table.
static func contest_round(contest, dice: Array, ctx: Dictionary, samples := 400) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var broke := 0.0
	var taken := 0.0
	var press := 0.0
	for k in samples:
		var ts := roll(dice, rng)
		var ev := S.evaluate(ts, ctx)
		var b: Dictionary = contest.best_assignment(ts, ev)
		var r: Dictionary = contest.simulate(ts, ev, b.assign, b.pair_pick)
		broke += 1.0 if r.broken else 0.0
		taken += r.taken
		press += r.press
	return {"break": broke / samples, "taken": taken / samples, "press": press / samples,
		"caught": contest.catch_odds(dice)}


## This round of combat, with the foe's throw already frozen in the tray.
static func combat_round(combat, dice: Array, ctx: Dictionary, grit: int, samples := 300) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	var kill := 0.0
	var taken := 0.0
	var dealt := 0.0
	for k in samples:
		var ts := roll(dice, rng)
		var ev := S.evaluate(ts, ctx)
		var b: Dictionary = combat.best_assignment(ts, ev, grit)
		var r: Dictionary = combat.simulate(ts, ev, b.assign, b.read_mode, b.pair_pick)
		kill += 1.0 if r.killed else 0.0
		taken += r.taken
		dealt += r.total_dealt
	return {"kill": kill / samples, "taken": taken / samples, "dealt": dealt / samples}


## The spread of a foe's next throw (Elven Jade's Clarity shows this).
static func foe_throw_odds(foe_dice: Array) -> String:
	var parts: Array[String] = []
	for d in foe_dice:
		parts.append("%s d%d (avg %.1f)" % [d.name, d.sides, (d.sides + 1) / 2.0])
	return ", ".join(parts)
