extends Node3D
## The playable table: The Drowned Bell, staged in the tavern. The rules (TaleRunner) decide
## everything; this script only presents what they decide and turns clicks into their calls.
##
## Controls: click the cards and dice. Space throws, Enter confirms or continues,
##           F toggles fast dice (no physics, same odds), Esc quits.
## Command line (after `--`):
##   --new           start a new campaign instead of loading the save
##   --fast          fast dice from the start
##   --seed=<n>      repeatable tale and throws
##   --autoplay      a bot plays through the real UI (physics dice and all); for testing
##   --shots=<dir>   save a screenshot whenever the table changes (needs a renderer)
##   --max-shots=<n> stop after n screenshots (default 40)
##   --quit-at-end   quit when the tale ends
##   --practice      with --autoplay: play the practice table instead of the tale
##   --drag          with --autoplay: throw by simulated mouse drags instead of the button
##   --preview       open the writers' text preview at start
##   --quit-at-scene=<n>  quit (with the tale saved) once n scenes have been visited
##   --continue      with --autoplay: continue the saved tale instead of starting over
##   --screens       screenshot the title, the Chronicle and Options, then quit
##   --quality=<p>   graphics preset for this run: low, medium or high (not saved)
##   --shot-phases=a,b  only screenshot these phases (e.g. foe_throw,ending)
##   --board-test=<scenes>[+flag=value...]  show the tale board after these scenes, screenshot, quit
##   --hub=<place>   screenshot the tavern hub (room, shelf or bench), then quit

const Tavern := preload("res://scripts/tavern.gd")
const Table := preload("res://scripts/game/table.gd")
const UI := preload("res://scripts/game/ui_kit.gd")
const Dice := preload("res://scripts/rules/dice.gd")
const S := preload("res://scripts/rules/scoring.gd")
const Runner := preload("res://scripts/rules/tale_runner.gd")
const Campaign := preload("res://scripts/rules/campaign.gd")
const Tales := preload("res://scripts/rules/tales.gd")
const Practice := preload("res://scripts/tale/practice.gd")
const PracticeLog := preload("res://scripts/game/practice_log.gd")
const Settings := preload("res://scripts/game/settings.gd")
const PreviewPanel := preload("res://scripts/game/preview_panel.gd")
const Mats := preload("res://scripts/materials.gd")
const Odds := preload("res://scripts/rules/odds.gd")
const Manner := preload("res://scripts/rules/manner.gd")
const Combat := preload("res://scripts/rules/combat.gd")
const Contest := preload("res://scripts/rules/contest.gd")
const Bot := preload("res://scripts/rules/bot.gd")
const Pouch := preload("res://scripts/rules/pouch.gd")
const TaleState := preload("res://scripts/rules/tale_state.gd")
const TaleBoard := preload("res://scripts/game/tale_board.gd")
const BoardRules := preload("res://scripts/rules/board.gd")
const Fig := preload("res://scripts/figures.gd")
const Kits := preload("res://scripts/kits.gd")
const Hub := preload("res://scripts/game/tavern_hub.gd")
const Patrons := preload("res://scripts/rules/patrons.gd")
const Mood := preload("res://scripts/rules/mood.gd")
const Controls := preload("res://scripts/game/controls.gd")
const I18n := preload("res://scripts/game/i18n.gd")

const PANEL_W := 392.0
const CARD_W := 856.0

var tavern: Node3D
var camera: Camera3D
var table: Node3D
var campaign
var runner
var rng := RandomNumberGenerator.new()
var fast_dice := false
var busy := false
var phase_serial := 0

# UI
var layer: CanvasLayer
var status_box: VBoxContainer
var grit_bar: ProgressBar
var grit_label: Label
var fate_pips
var info_label: Label
var log_text: RichTextLabel
var card: PanelContainer
var card_box: VBoxContainer
var hand_panel: PanelContainer
var hand_row: HBoxContainer
var hand_info: Label
var banner: Label
var overlay: Control
var fast_toggle: CheckButton
var _type_tween: Tween
var fps_label: Label
var hover_label: Label
var board: Node3D             # the tale board, left of the tray
var cam_mode := "tray"
var _cam_tray := Transform3D()
var _cam_board := Transform3D()
var _cam_tween: Tween
var hub                       # the tavern between tales
var views := {}               # extra camera spots: room, shelf, bench
var foe_figure: Node3D        # the carved figurine of whoever you face, behind the tray
var foe_figure_kind := ""

# A throw in progress
var selected: Array = []
var results: Array = []        # physical results, parallel to runner.thrown
var pending: Array = []        # thrown dice being settled (cocked / echo) before submitting
var assign_arr: Array = []
var read_mode := "expose"
var sel_chip := -1
var odds_widget: Control
var odds_text: Label

# Testing
var opt_autoplay := false
var opt_shots := ""
var opt_max_shots := 40
var opt_quit_at_end := false
var opt_new := false
var opt_practice := false
var opt_preview := false
var opt_continue := false
var opt_screens := false
var opt_quit_at_scene := 0
var opt_quality := ""
var opt_drag := false
var opt_seed := -1
var opt_shot_phases := []        # only screenshot these phases (default: all)
var opt_figures := false          # screenshot every figurine on the table, then quit
var opt_hub := ""                 # room, shelf or bench: screenshot the tavern hub there and quit
var opt_board_test := ""          # scene ids, comma separated (+flag=value): render the board there and quit
var shots_taken := 0
var bot = Bot.new()

# practice table
var practice = null              # PracticeLog while at the practice table
var practice_reason := ""
var home_campaign = null         # the real campaign, set aside during practice
var opt_tale := ""
var opt_night := 0
var night_lines: Array = []      # what happened while the night passed, told back at the tavern


func _ready() -> void:
	_parse_args()
	Settings.load_settings()
	if opt_quality != "":
		Settings.preset = opt_quality
	Settings.apply_engine()
	Controls.apply()
	I18n.setup(Settings.locale)
	get_tree().root.content_scale_factor = Settings.text_size
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	tavern = Tavern.new()
	tavern.map_space = true
	add_child(tavern)
	camera = Camera3D.new()
	add_child(camera)
	var attr := CameraAttributesPractical.new()
	attr.dof_blur_far_enabled = true
	attr.dof_blur_far_distance = 110.0   # the room stays readable behind the table
	attr.dof_blur_far_transition = 120.0
	attr.dof_blur_amount = 0.035
	camera.attributes = attr
	_frame_camera()
	Settings.apply_scene(get_viewport(), tavern, camera)
	table = Table.new()
	table.tavern = tavern
	table.font = UI.font("ui")
	add_child(table)
	board = TaleBoard.new()
	add_child(board)
	if opt_seed >= 0:
		rng.seed = opt_seed
		table.rng.seed = opt_seed + 3
		bot.rng.seed = opt_seed + 5
	else:
		rng.randomize()
		table.rng.randomize()
	campaign = Campaign.new()
	if opt_new or not campaign.load_save():
		campaign.new_campaign()
	if opt_night > 0:
		# For screenshots and testing: jump the calendar (tales that ran out are missed on the way).
		Patrons.pass_nights(campaign, maxi(0, opt_night - campaign.night))
	Mats.set_window_season(campaign.season())
	tavern.set_felt(Mood.FELTS[clampi(campaign.felt, 0, Mood.FELTS.size() - 1)].color)
	_build_ui()
	hub = Hub.new(self)
	_show_title()
	if opt_preview:
		_show_preview()
		if opt_shots != "":
			# Click through a few choices, force a Mixed, and show it (for screenshots).
			var panel = overlay.get_child(0)
			for key in ["1", "2", "1", "1", "m"]:
				await _wait(5)
				panel.p.choose(key)
				panel._refresh()
			panel._say(panel.p.command("flag weather=fog"))
			await _shot("preview")
			get_tree().quit()
		return
	if opt_screens:
		# Title and Chronicle screenshots, then quit.
		await _wait(10)
		await _shot("title")
		_show_chronicle()
		await _shot("chronicle")
		_show_options()
		pad_mode = true   # show the controller's focus highlight
		await _wait(5)
		await _shot("options")
		get_tree().quit()
		return
	if opt_board_test != "":
		await _board_test()
		return
	if opt_figures:
		await _wait(5)
		card.visible = false
		hand_panel.visible = false
		UI.clear(overlay)
		var kinds: Array = Fig.FIGURES
		for i in kinds.size():
			var f := Fig.figurine(kinds[i], i > 0)
			f.position = Vector3(-6.5 + i * 2.6, 0.0, 1.0 + (i % 2) * 2.2)
			f.scale = Vector3.ONE * 1.25
			add_child(f)
		runner = null
		foe_figure_kind = ""
		_place_foe_figure("abbess")
		await _wait(30)
		await _shot("figures")
		get_tree().quit()
		return
	if opt_hub != "":
		await _wait(5)
		_show_tavern()
		if opt_hub == "shelf":
			hub.show_shelf()
		elif opt_hub == "bench":
			hub.sel = campaign.pouch.collection[6]
			hub.sel_face = 7
			campaign.shards.append("Guard")
			hub.show_bench()
		elif opt_hub == "maud":
			campaign.wounds = ["Cracked Ribs", "Arrow in the Shoulder"]
			hub.show_maud()
		await _wait(40)
		await _shot("hub_" + opt_hub)
		get_tree().quit()
		return
	if opt_autoplay:
		await _wait(10)
		if opt_practice:
			_begin_practice()
		elif opt_continue and not _read_tale_save().is_empty():
			print("CONTINUE from ", _read_tale_save().scene)
			_continue_tale(_read_tale_save())
		else:
			_begin_tale(opt_tale_path())


## --tale=bell_market picks a tale by id for autoplay and board tests.
func opt_tale_path() -> String:
	return "res://tales/%s.tale" % opt_tale if opt_tale != "" else ""


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--fast": fast_dice = true
		elif a == "--kits=off": Kits.enabled = false
		elif a == "--kits-look=stock": Kits.stock = true
		elif a == "--kits-normals=off": Kits.normals = false
		elif a.begins_with("--brush="): Mats.brush_px = int(a.substr(8))   # the all-code look, for comparisons
		elif a == "--new": opt_new = true
		elif a == "--autoplay": opt_autoplay = true
		elif a == "--practice": opt_practice = true
		elif a == "--drag": opt_drag = true
		elif a == "--preview": opt_preview = true
		elif a == "--continue": opt_continue = true
		elif a == "--screens": opt_screens = true
		elif a.begins_with("--quit-at-scene="): opt_quit_at_scene = int(a.substr(16))
		elif a.begins_with("--quality="): opt_quality = a.substr(10)
		elif a == "--quit-at-end": opt_quit_at_end = true
		elif a.begins_with("--shots="): opt_shots = a.substr(8)
		elif a.begins_with("--max-shots="): opt_max_shots = int(a.substr(12))
		elif a.begins_with("--seed="): opt_seed = int(a.substr(7))
		elif a.begins_with("--board-test="): opt_board_test = a.substr(13)
		elif a.begins_with("--hub="): opt_hub = a.substr(6)
		elif a.begins_with("--tale="): opt_tale = a.substr(7)
		elif a.begins_with("--night="): opt_night = int(a.substr(8))
		elif a == "--figures": opt_figures = true
		elif a.begins_with("--shot-phases="): opt_shot_phases = Array(a.substr(14).split(","))
	if opt_shots != "":
		DirAccess.make_dir_recursive_absolute(opt_shots)


# ===================================================================== the Chronicle

## The campaign's memory as a book: endings found, Chronicle entries, rumours, standing, and the
## history of every die you own.
func _show_chronicle() -> void:
	UI.clear(overlay)
	var p := UI.panel(UI.PAPER, 18)
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.offset_left = 60
	p.offset_right = -60
	p.offset_top = 30
	p.offset_bottom = -30
	overlay.add_child(p)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	p.add_child(outer)
	var head := HBoxContainer.new()
	outer.add_child(head)
	var t := UI.label("The Chronicle", 26, Color("#6a1010"), "title")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var close := UI.seal_button("Close", 13, Color("#5a4a3a"))
	close.pressed.connect(func():
		UI.clear(overlay)
		_show_title())
	head.add_child(close)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 6)
	sc.add_child(v)
	var c = campaign
	v.add_child(UI.label(tr("%s.   Tales told: %d.   Renown: %d.   Coin: %d.") % [c.calendar_text(), c.tales_played, c.renown, c.coin], 15, UI.INK))
	# Every tale in the two arcs: how it ended, or that it went by.
	var tale_lines: Array = []
	for h in Patrons.catalog():
		var ends := _tale_endings(Tales.load_tale(h.path))
		var names: Array = []
		for en in ends:
			if c.endings_seen.has("%s:%s" % [h.id, en.id]):
				names.append(en.title)
		var status := ""
		if c.missed.has(h.id):
			status = "went by without you"
		elif c.told(h.id):
			status = tr("endings found %d of %d: %s") % [names.size(), ends.size(), ", ".join(names)]
		else:
			status = "not yet told"
		tale_lines.append("%s (%s): %s" % [h.title, Patrons.patron_of(h).get("name", ""), status])
	var sections := [
		["Tales", tale_lines, ""],
		["What the Teller remembers", c.chronicle, "Nothing yet. Tell a tale."],
		["Rumours", c.rumours, "None heard."],
	]
	for sec in sections:
		v.add_child(UI.rule())
		v.add_child(UI.label(sec[0], 17, Color("#6a1010"), "ui"))
		if sec[1].is_empty():
			v.add_child(UI.wrap_label(sec[2], 14, UI.INK_SOFT, "italic"))
		for line in sec[1]:
			v.add_child(UI.wrap_label("· " + str(line), 15, UI.INK, "body"))
	if not c.standing.is_empty():
		v.add_child(UI.rule())
		v.add_child(UI.label("Standing", 17, Color("#6a1010"), "ui"))
		var bits: Array[String] = []
		for k in c.standing:
			bits.append("%s %+d" % [k, int(c.standing[k])])
		v.add_child(UI.wrap_label(", ".join(bits), 15, UI.INK, "body"))
	v.add_child(UI.rule())
	v.add_child(UI.label("Your dice and their stories", 17, Color("#6a1010"), "ui"))
	var dice: Array = c.pouch.collection.duplicate()
	# Dice with a past first.
	dice.sort_custom(func(a, b): return a.history.size() + a.notches > b.history.size() + b.notches)
	for d in dice:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		v.add_child(row)
		var tile = UI.DieTile.new(d, 52.0)
		tile.caption = UI.INK
		row.add_child(tile)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(col)
		var name_line: String = d.name
		if d.get("epithet", "") != "":
			name_line += ", " + d.epithet
		if d.notches > 0:
			name_line += tr("   (%d notch%s)") % [d.notches, "" if d.notches == 1 else "es"]
		if d.get("grudge", "") != "":
			name_line += "   holds a grudge"
		col.add_child(UI.label(name_line, 15, UI.INK, "ui"))
		var hist: Array = d.get("history", [])
		col.add_child(UI.wrap_label(" ".join(hist) if not hist.is_empty() else "No stories yet.", 13, UI.INK_SOFT if hist.is_empty() else UI.INK, "body"))


# ===================================================================== writers' preview

func _show_preview() -> void:
	UI.clear(overlay)
	var panel = PreviewPanel.new()
	panel.closed.connect(func():
		UI.clear(overlay)
		_show_title())
	overlay.add_child(panel)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE


# ===================================================================== graphics quality

## Apply the current preset. Shader quality is baked into the inn when it is built, so a change
## that switches it rebuilds the inn (only offered on the title screen, with no dice out).
func _apply_quality(rebuild: bool) -> void:
	var was_lite: bool = Mats.lite
	Settings.apply_engine()
	if rebuild and was_lite != Mats.lite:
		table.clear_player()
		table.clear_foe()
		tavern.queue_free()
		Mats._cache.clear()
		tavern = Tavern.new()
		tavern.map_space = true
		add_child(tavern)
		move_child(tavern, 0)
		tavern.set_felt(Mood.FELTS[clampi(campaign.felt, 0, Mood.FELTS.size() - 1)].color)
		if runner != null and practice == null and board.has_board():
			_board_setup(runner.tale)
			_refresh_board(false)
		table.tavern = tavern
	Settings.apply_scene(get_viewport(), tavern, camera)


# ===================================================================== camera

var _cam_rest := Transform3D()
var _breath := 0.0
var _magnify := 0.0
const MAGNIFY_AT := Vector3(0.0, 0.0, 0.5)   # the middle of the tray


func _frame_camera() -> void:
	# The tray sits in the upper left, clear of the Teller's parchment and the cards.
	camera.fov = 52
	camera.position = Vector3(7.0, 21.0, 21.0)
	camera.look_at(Vector3(5.6, -5.0, 1.5))
	_cam_tray = camera.transform
	_cam_rest = _cam_tray
	_cam_board = _cam_tray
	var look := func(from: Vector3, to: Vector3) -> Transform3D:
		return Transform3D.IDENTITY.translated(from).looking_at(to, Vector3.UP)
	views.room = look.call(Vector3(-20, 34, 36), Vector3(-84, -14, -140))
	views.shelf = look.call(Tavern.SHELF_TOP + Vector3(6, 12, 30), Tavern.SHELF_TOP + Vector3(5, -9, -2))
	views.bench = look.call(Tavern.BENCH_TOP + Vector3(10, 18, 34), Tavern.BENCH_TOP + Vector3(8, -9, 0))


## The camera glides between the tray (throwing) and the tale board (choosing, travelling).
func _set_view(mode: String, instant := false) -> void:
	if mode == "board" and (not board.has_board() or not board.visible):
		mode = "tray"
	if mode == cam_mode and not instant:
		return
	cam_mode = mode
	# Depth of field softens the room behind the table; away from the table it would blur
	# what you came to look at.
	if camera.attributes is CameraAttributesPractical:
		(camera.attributes as CameraAttributesPractical).dof_blur_far_enabled = mode == "tray" or mode == "board"
	var to: Transform3D = _cam_board if mode == "board" else views.get(mode, _cam_tray)
	if _cam_tween != null:
		_cam_tween.kill()
	if instant or Settings.reduced_motion:
		_cam_rest = to
		return
	var from := _cam_rest
	_cam_tween = create_tween()
	_cam_tween.tween_method(func(t): _cam_rest = from.interpolate_with(to, t), 0.0, 1.0, 0.9) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


## The tavern between tales: the card drops to the bottom of the screen and the Hand goes away.
func _show_tavern() -> void:
	UI.clear(overlay)
	_hub_layout(true)
	hub.show_room()


func _hub_layout(on: bool) -> void:
	hand_panel.visible = not on
	card.offset_bottom = -12 if on else -126
	card.offset_top = card.offset_bottom


## Lay out the board for a tale, on the table left of the tray.
func _board_setup(t: Dictionary) -> void:
	board.clear()
	board.visible = practice == null
	if practice != null:
		_set_view("tray", true)
		return
	board.setup(t, UI.font("title"))
	if not board.has_board():
		return
	# Centre the parchment at a fixed spot left of the tray, turned a little, as if set down by hand.
	var spot := Vector3(-24.2, Tavern.TABLE_TOP + 0.01, 0.6)
	board.rotation = Vector3(0, deg_to_rad(3.0), 0)
	board.position = Vector3.ZERO
	var local_center: Vector3 = board.paper.position
	board.position = spot - board.basis * Vector3(local_center.x, 0, local_center.z)
	# The board view: the parchment fills the space above the cards, with the tray's edge in view.
	var f := spot
	var cam := Transform3D.IDENTITY.translated(f + Vector3(6.6, 19.5, 16.0))
	_cam_board = cam.looking_at(f + Vector3(6.4, -4.6, 1.4), Vector3.UP)


## Foes and rivals stand behind the far wall of the tray as carved wooden figurines.
func _update_foe_figure() -> void:
	var kind := ""
	var a: Dictionary = runner.active if runner != null else {}
	if a.get("type", "") == "combat":
		kind = String(a.run.foe.get("figure", "hooded"))
	elif a.get("type", "") == "contest":
		kind = Fig.OPPONENT_FIGURE.get(String(a.run.opponent.get("id", "")), "hooded")
	_place_foe_figure(kind)


func _place_foe_figure(kind: String) -> void:
	if kind == foe_figure_kind:
		return
	foe_figure_kind = kind
	if foe_figure != null:
		var old := foe_figure
		var tw := create_tween()
		tw.tween_property(old, "scale", Vector3(2.4, 0.01, 2.4), 0.3).set_ease(Tween.EASE_IN)
		tw.tween_callback(old.queue_free)
		foe_figure = null
	if kind == "":
		return
	foe_figure = Fig.figurine(kind, true)
	foe_figure.position = Vector3(6.5, Tavern.TABLE_TOP, -9.4)
	foe_figure.rotation.y = deg_to_rad(-8.0)
	foe_figure.scale = Vector3(2.4, 0.01, 2.4)
	add_child(foe_figure)
	var tw2 := create_tween()
	tw2.tween_property(foe_figure, "scale", Vector3.ONE * 2.6, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw2.tween_property(foe_figure, "scale", Vector3.ONE * 2.4, 0.12)


## For screenshots and checking layouts: put the figurine somewhere in the tale with some flags
## set, show the board and quit. --board-test=plea,arrival,tolls,fork+climax=freed+gold_taken
func _board_test() -> void:
	_begin_tale(opt_tale_path())
	await _wait(5)
	var parts := opt_board_test.split("+")
	runner.state.visited = Array(parts[0].split(","))
	for f in parts.slice(1):
		var kv := f.split("=")
		runner.state.set_flag(kv[0], (int(kv[1]) if kv[1].is_valid_int() else kv[1]) if kv.size() > 1 else true)
	board.clear()
	_board_setup(runner.tale)
	_refresh_board(false)
	_set_view("board", true)
	card.visible = false
	await _wait(20)
	print("BOARD draw calls: ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	await _shot("board")
	_set_view("tray", true)
	board.visible = false
	await _wait(10)
	print("TRAY (no board) draw calls: ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	get_tree().quit()


func _refresh_board(animate := true) -> void:
	if runner == null or not board.has_board() or practice != null:
		return
	var view := BoardRules.view(runner.tale, runner.state, campaign.map_seen(runner.tale.get("id", "")), runner.ctx())
	board.show_view(view, animate)


func _process(delta: float) -> void:
	if not Settings.reduced_motion:
		_breath += delta
	var off := Vector3(sin(_breath * 0.37) * 0.12, sin(_breath * 0.29 + 1.0) * 0.07, sin(_breath * 0.21) * 0.08)
	var xf := _cam_rest.translated(off).rotated_local(Vector3.FORWARD, sin(_breath * 0.17) * 0.003)
	# Hold to magnify: the camera leans in over the tray.
	var want := 1.0 if (Input.is_action_pressed("magnify") and cam_mode == "tray") else 0.0
	_magnify = want if Settings.reduced_motion else move_toward(_magnify, want, delta * 4.0)
	if _magnify > 0.0:
		var near_pos := xf.origin.lerp(MAGNIFY_AT, 0.55)
		var near := Transform3D.IDENTITY.translated(near_pos).looking_at(MAGNIFY_AT, Vector3.UP)
		xf = xf.interpolate_with(near, smoothstep(0.0, 1.0, _magnify))
	camera.transform = xf
	_process_hold(delta)
	_process_pad(delta)
	if fps_label != null:
		fps_label.visible = Settings.show_fps
		if Settings.show_fps:
			fps_label.text = "%d fps · %s · %d draws" % [Engine.get_frames_per_second(), Settings.NAMES[Settings.preset],
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)]


# ===================================================================== layout

func _build_ui() -> void:
	layer = CanvasLayer.new()
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)

	# --- status, top left
	var sp := UI.panel(Color(0.12, 0.07, 0.04, 0.78), 10)
	sp.position = Vector2(12, 12)
	sp.add_theme_stylebox_override("panel", UI.paper_box(Color(0.12, 0.07, 0.04, 0.8), Color("#8a5a2a"), 8, 10))
	root.add_child(sp)
	status_box = VBoxContainer.new()
	status_box.add_theme_constant_override("separation", 4)
	sp.add_child(status_box)
	var grow := HBoxContainer.new()
	status_box.add_child(grow)
	grit_label = UI.label("Grit 20/20", 14, Color("#f4e4c0"))
	grit_label.custom_minimum_size.x = 92
	grow.add_child(grit_label)
	grit_bar = ProgressBar.new()
	grit_bar.custom_minimum_size = Vector2(150, 14)
	grit_bar.show_percentage = false
	var gb := StyleBoxFlat.new()
	gb.bg_color = Color("#2a1608")
	gb.set_corner_radius_all(3)
	var gf := StyleBoxFlat.new()
	gf.bg_color = Color("#c8462a")
	gf.set_corner_radius_all(3)
	grit_bar.add_theme_stylebox_override("background", gb)
	grit_bar.add_theme_stylebox_override("fill", gf)
	grit_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grow.add_child(grit_bar)
	var frow := HBoxContainer.new()
	status_box.add_child(frow)
	var fl := UI.label("Fate", 14, Color("#f4e4c0"))
	fl.custom_minimum_size.x = 92
	frow.add_child(fl)
	fate_pips = UI.Pips.new(Color("#e8b830"), 7.0)
	frow.add_child(fate_pips)
	info_label = UI.label("", 12, Color("#d8c49a"))
	status_box.add_child(info_label)

	# --- the Teller's parchment, right
	var pp := PanelContainer.new()
	pp.add_theme_stylebox_override("panel", UI.paper_box(UI.PAPER, UI.EDGE, 6, 16))
	pp.anchor_left = 1.0
	pp.anchor_right = 1.0
	pp.anchor_bottom = 1.0
	pp.offset_left = -PANEL_W - 12
	pp.offset_right = -12
	pp.offset_top = 12
	pp.offset_bottom = -12
	root.add_child(pp)
	var pv := VBoxContainer.new()
	pp.add_child(pv)
	var head := HBoxContainer.new()
	pv.add_child(head)
	var tl := UI.label("The Teller", 18, Color("#6a1010"), "title")
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(tl)
	fast_toggle = CheckButton.new()
	fast_toggle.text = "Fast dice"
	fast_toggle.add_theme_font_override("font", UI.font("ui"))
	fast_toggle.add_theme_font_size_override("font_size", 11)
	fast_toggle.add_theme_color_override("font_color", UI.INK_SOFT)
	fast_toggle.add_theme_color_override("font_hover_color", UI.INK)
	fast_toggle.add_theme_color_override("font_pressed_color", UI.INK)
	fast_toggle.tooltip_text = "Skip the physics and show results at once. The odds are identical: results come from each die's measured faces."
	fast_toggle.button_pressed = fast_dice
	fast_toggle.toggled.connect(func(on): fast_dice = on)
	fast_toggle.focus_mode = Control.FOCUS_NONE
	head.add_child(fast_toggle)
	pv.add_child(UI.rule())
	log_text = RichTextLabel.new()
	log_text.bbcode_enabled = true
	log_text.scroll_following = true
	log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_text.add_theme_font_override("normal_font", UI.font("body"))
	log_text.add_theme_font_override("italics_font", UI.font("italic"))
	log_text.add_theme_font_override("bold_font", UI.font("ui"))
	log_text.add_theme_font_override("bold_italics_font", UI.font("italic"))
	log_text.add_theme_font_size_override("normal_font_size", 17)
	log_text.add_theme_font_size_override("italics_font_size", 17)
	log_text.add_theme_font_size_override("bold_font_size", 14)
	log_text.add_theme_color_override("default_color", UI.INK)
	log_text.add_theme_constant_override("line_separation", 2)
	log_text.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:
			_skip_typing())
	pv.add_child(log_text)

	# --- hand, bottom left
	hand_panel = PanelContainer.new()
	hand_panel.add_theme_stylebox_override("panel", UI.paper_box(Color(0.12, 0.07, 0.04, 0.82), Color("#8a5a2a"), 8, 8))
	hand_panel.anchor_top = 1.0
	hand_panel.anchor_bottom = 1.0
	hand_panel.offset_left = 12
	hand_panel.offset_right = 12 + CARD_W
	hand_panel.offset_top = -118
	hand_panel.offset_bottom = -12
	root.add_child(hand_panel)
	var hh := HBoxContainer.new()
	hh.add_theme_constant_override("separation", 10)
	hand_panel.add_child(hh)
	var hv := VBoxContainer.new()
	hv.custom_minimum_size.x = 96
	hh.add_child(hv)
	hv.add_child(UI.label("Hand", 16, Color("#f2c75c")))
	hand_info = UI.label("", 11, Color("#d8c49a"))
	hand_info.autowrap_mode = TextServer.AUTOWRAP_WORD
	hand_info.custom_minimum_size.x = 96
	hv.add_child(hand_info)
	hand_row = HBoxContainer.new()
	hand_row.add_theme_constant_override("separation", 8)
	hh.add_child(hand_row)

	# --- the card in front of the tray
	card = PanelContainer.new()
	card.add_theme_stylebox_override("panel", UI.paper_box(UI.PAPER, UI.EDGE, 6, 12))
	card.anchor_top = 1.0
	card.anchor_bottom = 1.0
	card.offset_left = 12
	card.offset_right = 12 + CARD_W
	card.offset_bottom = -126
	card.offset_top = -126
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(card)
	card_box = VBoxContainer.new()
	card_box.add_theme_constant_override("separation", 6)
	card.add_child(card_box)

	banner = UI.label("", 60, UI.GOLD, "title")
	banner.add_theme_color_override("font_outline_color", Color("#1a0a02"))
	banner.add_theme_constant_override("outline_size", 16)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.position = Vector2(12, 120)
	banner.size = Vector2(CARD_W, 90)
	banner.modulate.a = 0.0
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(banner)

	hover_label = UI.label("", 13, Color("#f4e4c0"), "ui")
	hover_label.add_theme_color_override("font_outline_color", Color("#1a0a02"))
	hover_label.add_theme_constant_override("outline_size", 6)
	hover_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hover_label.visible = false
	root.add_child(hover_label)
	fps_label = UI.label("", 13, Color("#f0e0c0"), "ui")
	fps_label.position = Vector2(300, 8)
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(fps_label)
	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(overlay)
	_refresh_status()


func _card_clear() -> void:
	UI.clear(card_box)
	card.visible = true
	odds_widget = null
	odds_text = null


func _card_title(text: String, sub := "") -> void:
	var row := HBoxContainer.new()
	card_box.add_child(row)
	var t := UI.label(text, 19, Color("#6a1010"), "title")
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(t)
	if sub != "":
		row.add_child(UI.label(sub, 13, UI.INK_SOFT))


func _show_banner(text: String, color: Color) -> void:
	banner.text = text
	banner.add_theme_color_override("font_color", color)
	banner.modulate.a = 0.0
	var tw := create_tween()
	if Settings.reduced_motion:
		# No fading: the banner simply stands, then goes.
		tw.tween_property(banner, "modulate:a", 1.0, 0.0)
		tw.tween_interval(1.8)
		tw.tween_property(banner, "modulate:a", 0.0, 0.0)
		return
	tw.tween_property(banner, "modulate:a", 1.0, 0.15)
	tw.tween_interval(1.6)
	tw.tween_property(banner, "modulate:a", 0.0, 0.6)


# ===================================================================== status

func _refresh_status() -> void:
	if runner == null or runner.state == null:
		grit_label.text = "Grit -"
		grit_bar.max_value = 20
		grit_bar.value = 20
		fate_pips.set_count(0, TaleState.FATE_CAP)
		info_label.text = tr("Coin %d") % campaign.coin
		return
	var st = runner.state
	grit_label.text = tr("Grit %d/%d") % [maxi(0, st.grit), st.grit_max]
	grit_bar.max_value = st.grit_max
	grit_bar.value = maxi(0, st.grit)
	fate_pips.set_count(st.fate, TaleState.FATE_CAP)
	var bits: Array[String] = []
	bits.append(tr("Coin %d") % campaign.coin)
	var p = runner.pouch
	bits.append(tr("Fatigue %d") % p.fatigue)
	if not st.wounds.is_empty():
		bits.append("Wounds: " + ", ".join(st.wounds))
	if st.pity():
		bits.append("The Teller's pity: +1")
	info_label.text = "   ".join(bits)
	info_label.tooltip_text = "\n".join(st.wounds.map(func(w): return "%s: %s" % [w, TaleState.WOUNDS.get(w, "")]))


func _refresh_hand(selectable: bool) -> void:
	UI.clear(hand_row)
	if runner == null:
		hand_info.text = ""
		return
	var p = runner.pouch
	for d in p.hand:
		var tile = UI.DieTile.new(d, 66.0)
		tile.selected = selected.has(d)
		tile.dim = not selectable and runner.phase != "approach"
		if selectable:
			tile.pressed.connect(_toggle_die)
		else:
			tile.focus_mode = Control.FOCUS_NONE
		hand_row.add_child(tile)
	hand_info.text = tr("Pouch %d\nDiscard %d\nHand size %d") % [p.draw_pile.size(), p.discard.size(), p.hand_size()]
	if p.hand.is_empty():
		var l := UI.label("Your Hand is drawn from the Pouch when a challenge begins.", 13, Color("#a8946a"), "italic")
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hand_row.add_child(l)


# ===================================================================== the Teller's parchment

func _on_said(raw_text: String, style: String) -> void:
	var t := _format_said(raw_text, style, true)
	var before := log_text.get_total_character_count()
	log_text.append_text(t + "\n")
	_type_from(before)


## Narration as parchment BBCode. banner: also flash the tier banner (not when replaying a save).
func _format_said(raw_text: String, style: String, banner := false) -> String:
	var text := UI.smart_quotes(raw_text)
	var t := text
	match style:
		"title": t = "[center][font_size=24][color=#6a1010]%s[/color][/font_size][/center]" % text
		"scene": t = "\n[center][b][color=#6a1010]%s[/color][/b][/center]" % text.to_upper()
		"teller": t = "[i][color=#5a3a1c]%s[/color][/i]" % text
		"choice": t = "[color=#8a1e14]» %s[/color]" % text
		"result": t = "[b][color=#3a2210]%s[/color][/b]" % text
		"system": t = "[font_size=14][color=#6a5a40]%s[/color][/font_size]" % text
		"foe": t = "[color=#8a2a1a]%s[/color]" % text
		"gain": t = "[color=#2a6a2a][b]%s[/b][/color]" % text
		"ending": t = "\n[center][font_size=26][color=#6a1010]%s[/color][/font_size][/center]" % text
		_:
			if style.begins_with("tier_"):
				var key := style.substr(5)
				var idx := ["fail", "mixed", "success", "triumph", "caught"].find(key)
				var col: Color = S.TIER_COLORS[mini(idx, 3)] if idx < 4 else Color("#8a1010")
				t = "[center][font_size=22][color=#%s]— %s —[/color][/font_size][/center]" % [col.darkened(0.25).to_html(false), text]
				if banner:
					_show_banner(text, col)
	return t


func _type_from(start: int) -> void:
	var total := log_text.get_total_character_count()
	if _type_tween and _type_tween.is_valid():
		_type_tween.kill()
		start = mini(start, log_text.visible_characters if log_text.visible_characters >= 0 else start)
	log_text.visible_characters = start
	var secs := Settings.type_seconds(total - start)
	if fast_dice or opt_autoplay:
		secs = minf(secs, 0.05)
	if secs <= 0.0:
		log_text.visible_characters = -1
		return
	_type_tween = create_tween()
	_type_tween.tween_property(log_text, "visible_characters", total, secs)
	_type_tween.tween_callback(func(): log_text.visible_characters = -1)


func _skip_typing() -> void:
	if _type_tween and _type_tween.is_valid():
		_type_tween.kill()
	log_text.visible_characters = -1


# ===================================================================== title and flow

func _show_title() -> void:
	card.visible = false
	if hub != null:
		hub.close()
	_hub_layout(false)
	UI.clear(overlay)
	var p := UI.panel(UI.PAPER, 24)
	p.custom_minimum_size = Vector2(520, 0)
	p.position = Vector2(170, 150)
	overlay.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	p.add_child(v)
	var t := UI.label("Tales of the Tumbling Dice", 28, Color("#6a1010"), "title")
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var st := UI.label(campaign.calendar_text().capitalize() if campaign.tales_played > 0 else "A year at the tavern", 20, UI.INK, "ui")
	st.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(st)
	v.add_child(UI.rule())
	var intro := "Pull up a stool by the fire. Your dice are yours: what you carry, what you throw, and what they have been through."
	if campaign.tales_played > 0:
		intro = tr("You have told %d tale%s at this table and found %d ending%s. Renown %d.") % [campaign.tales_played,
			"" if campaign.tales_played == 1 else "s", campaign.endings_seen.size(), "" if campaign.endings_seen.size() == 1 else "s", campaign.renown]
	v.add_child(UI.wrap_label(intro, 17))
	if not campaign.chronicle.is_empty():
		var ch := UI.wrap_label("Chronicle: " + " ".join(campaign.chronicle.slice(-3)), 14, UI.INK_SOFT, "italic")
		v.add_child(ch)
	var snap := _read_tale_save()
	if not snap.is_empty():
		var cb := UI.seal_button(tr("Continue the tale: %s") % snap.get("scene_title", ""), 18)
		cb.tooltip_text = tr("Saved %s.") % str(snap.get("saved_at", "")).replace("T", " at ")
		cb.pressed.connect(func(): _continue_tale(snap))
		v.add_child(cb)
	# A new campaign begins with the prologue (it can be skipped: the stranger stays by the hearth).
	var fresh: bool = snap.is_empty() and campaign.tales_played == 0 and not campaign.told(PROLOGUE_ID)
	if fresh:
		var pb0 := UI.seal_button("Begin: The Stranger's Throw", 18)
		pb0.tooltip_text = "The first tale: a storm night, a stranger's borrowed dice, and a girl lost on the moor. It teaches every kind of throw."
		pb0.pressed.connect(func(): _begin_tale(PROLOGUE_PATH))
		v.add_child(pb0)
	var hb := UI.seal_button("Into the tavern" + (" (skip the first tale)" if fresh else ""), 15 if (fresh or not snap.is_empty()) else 18)
	hb.tooltip_text = "The patrons' tables, Hollis's shelf with your dice, old Brannoc the Dicewright, and Sister Maud's corner."
	hb.pressed.connect(_show_tavern)
	v.add_child(hb)
	if not snap.is_empty():
		var b := UI.seal_button("Begin the tale again from the start", 13, Color("#5a4a3a"))
		b.pressed.connect(func(): _begin_tale(str(snap.tale_path)))
		v.add_child(b)
	var pb := UI.seal_button("Practice table: 20 challenges", 14, Color("#2a5a6a"))
	pb.tooltip_text = "No story, no stakes: twenty challenges to learn the dice. Your choices are logged for playtesting."
	pb.pressed.connect(_begin_practice)
	v.add_child(pb)
	if campaign.tales_played > 0:
		var nb := UI.seal_button("Start a new campaign", 13, Color("#5a4a3a"))
		nb.pressed.connect(func():
			campaign.new_campaign()
			campaign.save()
			_show_title())
		v.add_child(nb)
	var chb := UI.seal_button("The Chronicle", 13, Color("#5a4a3a"))
	chb.tooltip_text = "What your tales have left behind: endings, rumours, standing, and the story of every die."
	chb.pressed.connect(_show_chronicle)
	v.add_child(chb)
	var tp := UI.seal_button("Tale preview (text, for writers)", 13, Color("#5a4a3a"))
	tp.tooltip_text = "Play a tale as text with no dice: pick any outcome, jump to scenes, reload after editing the .tale file."
	tp.pressed.connect(_show_preview)
	v.add_child(tp)
	var ob := UI.seal_button("Options: graphics, text, motion, controls, language", 13, Color("#5a4a3a"))
	ob.pressed.connect(_show_options)
	v.add_child(ob)
	var help := UI.wrap_label("Click choices and dice, or use a controller. Space throws, Enter continues, F toggles fast dice, hold Z to look closer. Hover a die to read it.", 13, UI.INK_SOFT, "italic")
	v.add_child(help)


## Options: graphics, the accessibility settings, controls (with remapping) and the language.
func _show_options() -> void:
	UI.clear(overlay)
	var p := UI.panel(UI.PAPER, 20)
	p.custom_minimum_size = Vector2(640, 0)
	p.position = Vector2(140, 24)
	overlay.add_child(p)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(620, 620)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	p.add_child(scroll)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(v)
	v.add_child(UI.label("Options", 26, Color("#6a1010"), "title"))
	var row := func(label: String, value: String, tip: String, act: Callable) -> void:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		v.add_child(h)
		var l := UI.label(label, 15, UI.INK)
		l.custom_minimum_size.x = 200
		h.add_child(l)
		var b := UI.seal_button(value, 14, Color("#5a4a3a"))
		b.tooltip_text = tip
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			act.call()
			Settings.save_settings()
			_show_options())
		h.add_child(b)
	row.call(tr("Graphics"), tr(Settings.NAMES[Settings.preset]),
		tr("Low suits tablets and Chromebooks; High is the full look."),
		func():
			Settings.preset = Settings.next_preset()
			_apply_quality(true))
	row.call(tr("Frame rate"), tr("Shown") if Settings.show_fps else tr("Hidden"), "",
		func(): Settings.show_fps = not Settings.show_fps)
	v.add_child(UI.rule())
	row.call(tr("Text speed"), tr(Settings.TEXT_SPEED_NAMES[Settings.text_speed]),
		tr("How fast the Teller's lines are written out. Click the parchment to show a line at once."),
		func(): Settings.text_speed = Settings.cycle(Settings.TEXT_SPEEDS, Settings.text_speed))
	row.call(tr("Text size"), "%d%%" % roundi(Settings.text_size * 100), tr("Makes every panel and its text larger."),
		func():
			Settings.text_size = Settings.cycle(Settings.TEXT_SIZES, Settings.text_size)
			get_tree().root.content_scale_factor = Settings.text_size)
	row.call(tr("Reduced motion"), tr("On") if Settings.reduced_motion else tr("Off"),
		tr("Stills the camera's slow sway, makes camera moves and banners instant. The dice still tumble: turn on Fast dice to skip that too."),
		func(): Settings.reduced_motion = not Settings.reduced_motion)
	row.call(tr("Fast dice"), tr("On") if fast_dice else tr("Off"),
		tr("Skip the physics and show results at once. The odds are identical."),
		func():
			fast_dice = not fast_dice
			fast_toggle.button_pressed = fast_dice)
	var langs: Array = I18n.loaded.duplicate()
	row.call(tr("Language"), I18n.name_of(I18n.current()) + ("" if Settings.locale != "" else tr(" (system)")),
		tr("Translations live in the locale folder as .po files."),
		func():
			var i := langs.find(I18n.current())
			Settings.locale = langs[(i + 1) % langs.size()] if langs.size() > 1 else ""
			I18n.set_locale(Settings.locale))
	v.add_child(UI.rule())
	v.add_child(UI.label("Controls", 18, Color("#6a1010"), "title"))
	v.add_child(UI.wrap_label("Click an action, then press the key or controller button for it. A key replaces its keys, a button its buttons. Escape cancels. On a controller, the left stick and d-pad move between choices, A chooses, and a flick of the right stick throws the dice.", 13, UI.INK_SOFT, "italic"))
	var labels := Controls.labels()
	for a in Controls.ACTIONS:
		var name: String = a[0]
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		v.add_child(h)
		var l := UI.label(labels[name], 14, UI.INK)
		l.custom_minimum_size.x = 300
		h.add_child(l)
		var b := UI.card_button(tr("Press a key or button...") if _rebinding == name else Controls.describe_action(name), 13, "ui")
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			_rebinding = name
			_show_options())
		h.add_child(b)
	var brow := HBoxContainer.new()
	brow.add_theme_constant_override("separation", 10)
	v.add_child(brow)
	var rb := UI.seal_button("Reset controls", 13, Color("#5a4a3a"))
	rb.pressed.connect(func():
		Controls.reset()
		_show_options())
	brow.add_child(rb)
	var back := UI.seal_button("Back", 15)
	back.pressed.connect(func():
		_rebinding = ""
		_show_title())
	brow.add_child(back)


func _begin_tale(path := "") -> void:
	_clear_tale_save()
	if path == "":
		var offers := Patrons.offers(campaign)
		path = offers[0].path if not offers.is_empty() else Tales.DROWNED_BELL
	tale_path = path
	_start_runner(Tales.load_tale(tale_path))


# ---------------------------------------------------------------- mid-tale saves

const TALE_SAVE := "user://tale_save.json"
const PROLOGUE_ID := "strangers_throw"
const PROLOGUE_PATH := "res://tales/strangers_throw.tale"
var tale_path := ""


func _read_tale_save() -> Dictionary:
	if not FileAccess.file_exists(TALE_SAVE):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(TALE_SAVE))
	if not d is Dictionary or not FileAccess.file_exists(str(d.get("tale_path", ""))):
		return {}
	return d


func _write_tale_save() -> void:
	if practice != null or runner == null or tale_path == "" or not runner.can_snapshot():
		return
	var f := FileAccess.open(TALE_SAVE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(runner.snapshot(tale_path)))


func _clear_tale_save() -> void:
	if FileAccess.file_exists(TALE_SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TALE_SAVE))


func _continue_tale(snap: Dictionary) -> void:
	UI.clear(overlay)
	_hub_layout(false)
	hub.close()
	log_text.clear()
	tale_path = snap.tale_path
	campaign = Campaign.new()
	runner = Runner.new()
	# Replay the parchment as it was, without the typewriter or banners.
	for e in snap.get("transcript", []):
		log_text.append_text(_format_said(e.text, e.style) + "\n")
	runner.said.connect(_on_said)
	runner.changed.connect(_on_changed)
	var t := Tales.load_tale(tale_path)
	_board_setup(t)
	runner.resume(t, campaign, snap)
	_refresh_status()


## The practice table runs on a throwaway campaign, so it never touches your save.
func _begin_practice() -> void:
	home_campaign = campaign
	campaign = Campaign.new()
	campaign.new_campaign()
	practice = PracticeLog.new()
	_start_runner(Practice.tale())


func _start_runner(t: Dictionary) -> void:
	UI.clear(overlay)
	_hub_layout(false)
	hub.close()
	log_text.clear()
	runner = Runner.new()
	runner.said.connect(_on_said)
	runner.changed.connect(_on_changed)
	_board_setup(t)
	runner.start(t, campaign, opt_seed)
	_refresh_status()


func _on_changed() -> void:
	phase_serial += 1
	call_deferred("_on_phase", phase_serial)


func _on_phase(serial: int) -> void:
	if serial != phase_serial or busy:
		return
	_refresh_status()
	var ph: String = runner.phase
	if ph != "throw" and ph != "assign":
		selected.clear()
	_refresh_board(true)
	_update_foe_figure()
	_set_view("board" if ph in ["choose", "outcome", "wager", "cost", "ending"] else "tray")
	match ph:
		"choose":
			_write_tale_save()
			_show_choices()
			if opt_quit_at_scene > 0 and runner.state.visited.size() >= opt_quit_at_scene and practice == null:
				print("QUIT at scene ", runner.scene.id, " grit ", runner.state.grit)
				get_tree().quit()
				return
		"wager": _show_wager()
		"prepare": _show_pouch_screen("prepare")
		"waystone": _show_pouch_screen("waystone")
		"approach": _show_approaches()
		"foe_throw": _foe_throw()
		"throw":
			# At the practice table nothing is pre-picked: the choice has to be the player's own.
			selected = [] if (opt_autoplay or practice != null) else _default_pick()
			practice_reason = ""
			_show_throw()
		"quake": _quake()
		"assign": _show_assign()
		"push": _show_push()
		"defy": _show_defy()
		"cost":
			if practice != null:
				practice.settle(runner.scene.id, runner.tier)
			_show_costs()
		"outcome":
			if practice != null:
				practice.settle(runner.scene.id, runner.tier)
			_show_continue()
		"ending": _show_ending()
	await _shot(ph)
	if opt_autoplay:
		_autoplay_step(serial)


# ===================================================================== choices

func _show_choices() -> void:
	_card_clear()
	_refresh_hand(false)
	table.clear_foe()
	_card_title(runner.scene.title, tr("Act %d") % runner.scene.get("act", 1))
	var opts: Array = runner.visible_options()
	for i in opts.size():
		var o: Dictionary = opts[i]
		var b := UI.card_button(o.text, 17)
		b.pressed.connect(func(): runner.pick(i))
		card_box.add_child(b)


func _show_continue() -> void:
	_card_clear()
	_refresh_hand(false)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	card_box.add_child(row)
	var note := UI.label("The tale goes on.", 15, UI.INK_SOFT, "italic")
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(note)
	var b := UI.seal_button("Continue", 16)
	b.pressed.connect(_continue)
	row.add_child(b)


func _continue() -> void:
	table.clear_player()
	table.clear_foe()
	runner.next()


func _show_wager() -> void:
	_card_clear()
	_card_title("Stake a die", "it stays with the tale if you are lost")
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 6)
	card_box.add_child(grid)
	for d in runner.pouch.collection:
		var tile = UI.DieTile.new(d, 58.0)
		tile.caption = UI.INK
		tile.pressed.connect(func(t): runner.pick_wager(t.die))
		grid.add_child(tile)
	var b := UI.seal_button("On second thought, no wager", 13, Color("#5a4a3a"))
	b.pressed.connect(func(): runner.pick_wager(null))
	card_box.add_child(b)


func _show_costs() -> void:
	_card_clear()
	_card_title("Mixed: choose the price")
	var cs: Array = runner.costs()
	for i in cs.size():
		var b := UI.card_button(cs[i].label, 16)
		b.pressed.connect(func(): runner.pick_cost(i))
		card_box.add_child(b)


func _show_push() -> void:
	_card_clear()
	var run = runner.active.run
	_card_title("Done, with tries to spare", "%s" % _slots_text(run))
	card_box.add_child(UI.wrap_label("Every slot is met: that is a Success. Throw again for a Triumph (6 over in total), or take it. Pushing costs dice from your Pouch.", 15))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card_box.add_child(row)
	var a := UI.seal_button("Take the Success", 15, Color("#3f6a2a"))
	a.pressed.connect(func(): runner.stop())
	row.add_child(a)
	var b := UI.seal_button("Push for a Triumph", 15)
	b.pressed.connect(func(): runner.push())
	row.add_child(b)


func _show_defy() -> void:
	_card_clear()
	_card_title("A Fail", "once per tale")
	var dcost: int = Mood.defy_cost(campaign)
	card_box.add_child(UI.wrap_label((tr("You may Defy it: spend %d Fate to turn this Fail into a Mixed. The Teller will remember.") % dcost) if dcost > 0 else "Story mode: you may Defy it for free, and turn this Fail into a Mixed.", 15))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card_box.add_child(row)
	var a := UI.seal_button(tr("Defy (%d Fate)") % dcost if dcost > 0 else "Defy", 15)
	a.pressed.connect(func(): runner.defy(true))
	row.add_child(a)
	var b := UI.seal_button("Let it stand", 15, Color("#5a4a3a"))
	b.pressed.connect(func(): runner.defy(false))
	row.add_child(b)


# ===================================================================== approaches

func _show_approaches() -> void:
	_card_clear()
	_refresh_hand(false)
	var o: Dictionary = runner.option
	var info := ""
	if o.has("challenge"):
		var def: Dictionary = runner.challenge_def(runner.approaches()[0])
		info = tr("Trial: clock %d") % def.get("danger", 3) if def.get("kind", "test") == "trial" else (tr("Test, %d tr%s") % [def.get("tries", 1), "y" if def.get("tries", 1) == 1 else "ies"])
	else:
		info = "Contest"
	_card_title(o.challenge.get("title", "") if o.has("challenge") else o.contest.get("title", ""), info)
	card_box.add_child(UI.label("How do you go about it? Your Hand is drawn once you choose.", 13, UI.INK_SOFT, "italic"))
	var aps: Array = runner.approaches()
	for i in aps.size():
		var ap: Dictionary = aps[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		card_box.add_child(row)
		var b := UI.card_button("[%s]  %s" % [Dice.ASPECT_NAMES[ap.aspect], ap.text], 16)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func(): runner.pick_approach(i))
		row.add_child(b)
		# A word for how it suits your Pouch, never a percentage: the Hand isn't drawn yet.
		var odds: Dictionary = runner.approach_odds(i)
		var ri := Manner.read_index(odds.chance)
		var vb := VBoxContainer.new()
		vb.custom_minimum_size.x = 270
		vb.add_theme_constant_override("separation", 0)
		row.add_child(vb)
		var head := tr(Manner.READS[ri].label)
		if o.has("challenge"):
			var def2: Dictionary = runner.challenge_def(ap)
			head += "   " + (tr("%s %d") % [Dice.ASPECT_NAMES[ap.aspect], def2.target]) + (tr("  (clock %d)") % def2.danger if def2.get("kind", "") == "trial" else "")
		elif odds.get("catch", 0.0) > 0.05:
			head += "   " + tr("loaded dice may be caught")
		vb.add_child(UI.label(head, 13, Manner.READ_COLORS[ri]))
		var gift: Dictionary = Manner.gift(ap)
		var price: Dictionary = Manner.price(ap)
		var tip := tr(Manner.name_of(ap.aspect))
		if not gift.is_empty():
			vb.add_child(UI.label(tr("Win: %s") % tr(gift.label), 11, UI.INK_SOFT))
		if not price.is_empty():
			vb.add_child(UI.label(tr("Fail: %s") % tr(price.label), 11, UI.INK_SOFT))
		elif not tip.is_empty():
			vb.add_child(UI.label(tr("Fail: nothing more than the fall itself"), 11, UI.INK_SOFT))
		b.tooltip_text = tip


# ===================================================================== throwing

func _toggle_die(tile) -> void:
	if runner.phase != "throw" or busy:
		return
	var d: Dictionary = tile.die
	if selected.has(d):
		selected.erase(d)
	elif selected.size() < runner.max_dice():
		selected.append(d)
	_show_throw()


func _show_throw() -> void:
	_card_clear()
	var a: Dictionary = runner.active
	var max_n: int = runner.max_dice()
	if a.type == "laststand":
		selected = runner.pouch.hand.duplicate()
	else:
		selected = selected.filter(func(d): return runner.pouch.hand.has(d))
	_refresh_hand(a.type != "laststand")
	match a.type:
		"challenge", "laststand", "flee":
			var run = a.run
			var sub := ""
			if run.kind == "trial":
				sub = tr("Danger %d of %d: %s") % [run.danger, run.danger_size, run.danger_text]
			elif run.tries_total > 1:
				sub = tr("Try %d of %d") % [run.tries_used + 1, run.tries_total]
			_card_title(run.title if run.title != "" else "Challenge", sub)
			_slot_rows(run, [])
		"contest":
			var c = a.run
			_card_title(c.opponent.name, tr("Round %d of %d") % [c.round_no, c.rounds_max])
			card_box.add_child(UI.label(tr("Their Resolve %d. Your Nerve %d of %d. They push with %d this round: Hold blocks it, Press wears them down.") % [maxi(0, c.resolve), c.nerve, Contest.NERVE, c.pressure], 14))
		"combat":
			var c = a.run
			var sub2 := tr("Round %d") % c.round_no
			if c.danger_size > 0:
				sub2 += ", %s %d of %d" % [c.danger_text, c.danger, c.danger_size]
			_card_title(tr("%s  (Resolve %d)") % [c.foe.name, maxi(0, c.resolve)], sub2)
			card_box.add_child(UI.label(tr("It throws: %s.") % c.intent_text(), 15, Color("#8a2a1a")))
			if runner.pouch.hand.any(func(d): return Dice.trait_of(d) == "clarity"):
				card_box.add_child(UI.label(tr("Clarity (Elven Jade): next round it throws %s.") % Odds.foe_throw_odds(c.phase().dice), 12, UI.INK_SOFT, "italic"))
	if practice != null and a.type != "laststand":
		var rrow := HBoxContainer.new()
		rrow.add_theme_constant_override("separation", 6)
		card_box.add_child(rrow)
		rrow.add_child(UI.label("Why these dice? (optional)", 12, UI.INK_SOFT, "italic"))
		for r in PracticeLog.REASONS:
			var rb := UI.seal_button(r, 11, Color("#1f4a5a") if practice_reason == r else Color("#7a6a5a"))
			rb.pressed.connect(func():
				practice_reason = "" if practice_reason == r else r
				_show_throw())
			rrow.add_child(rb)
	# odds
	var orow := HBoxContainer.new()
	orow.add_theme_constant_override("separation", 12)
	card_box.add_child(orow)
	var lbl := UI.label(tr("Throw %d of up to %d") % [selected.size(), max_n], 14, UI.INK)
	lbl.custom_minimum_size.x = 150
	orow.add_child(lbl)
	if a.type in ["challenge", "laststand", "flee"]:
		odds_widget = UI.OddsBar.new()
		odds_widget.custom_minimum_size = Vector2(330, 30)
		orow.add_child(odds_widget)
	odds_text = UI.label("", 13, UI.INK)
	odds_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	odds_text.autowrap_mode = TextServer.AUTOWRAP_WORD
	orow.add_child(odds_text)
	_update_odds()
	var brow := HBoxContainer.new()
	brow.alignment = BoxContainer.ALIGNMENT_END
	brow.add_theme_constant_override("separation", 10)
	card_box.add_child(brow)
	var hint := UI.label(("Pick dice from your Hand, then drag across the tray and let go, or press Throw." if a.type != "laststand" else "Last Stand: everything you have. Drag across the tray, or press Throw."), 13, UI.INK_SOFT, "italic")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brow.add_child(hint)
	if runner.can_flee():
		var fb := UI.seal_button("Flee", 14, Color("#5a4a3a"))
		fb.tooltip_text = tr("A Grace Test against its speed (%d). Escaping routes the tale differently.") % a.run.foe.speed
		fb.pressed.connect(func(): runner.flee())
		brow.add_child(fb)
	var tb := UI.seal_button("Throw", 17)
	tb.disabled = selected.is_empty()
	tb.pressed.connect(_do_throw)
	brow.add_child(tb)


## What a sensible player would pick (pre-selected; the player can change it).
func _default_pick() -> Array:
	return bot.choose_dice(runner)


func _update_odds() -> void:
	if odds_text == null:
		return
	var a: Dictionary = runner.active
	var ctx: Dictionary = runner.throw_ctx()
	if selected.is_empty():
		odds_text.text = ""
		if odds_widget:
			odds_widget.set_tiers([0, 0, 0, 0])
		return
	match a.type:
		"challenge", "laststand", "flee":
			var o := Odds.challenge_odds(a.run, selected, ctx, runner.pouch.hand, runner.pouch, 300)
			odds_widget.set_tiers(o.tiers, o.exact)
			var notes: Array[String] = []
			if a.run.is_rushing(selected.size()):
				notes.append("Rushing: the clock ticks twice.")
			if ctx.pity:
				notes.append("The Teller's pity: +1 to your highest die.")
			odds_text.text = " ".join(notes)
		"contest":
			var o := Odds.contest_round(a.run, selected, ctx, 300)
			var t := tr("Break them this round: %d%%. Nerve lost: about %.1f.") % [roundi(o["break"] * 100), o.taken]
			if o.caught > 0.0:
				t += tr(" Chance she spots your loaded die: %d%%.") % roundi(o.caught * 100)
			odds_text.text = t
		"combat":
			var o := Odds.combat_round(a.run, selected, ctx, runner.state.grit, 250)
			odds_text.text = tr("Finish it this round: %d%%. Damage dealt about %.1f, taken about %.1f (of %d coming).") % [roundi(o.kill * 100), o.dealt, o.taken, a.run.incoming()]


## Throw the selected dice. With `release` (a velocity from a drag), the dice already held over
## the tray are let go along it; without, they are tossed in from your side of the table.
func _do_throw(release = null) -> void:
	if busy or selected.is_empty() or runner.phase != "throw":
		return
	if release == null and table.is_holding():
		release = Vector3.ZERO
	var dice := selected.duplicate()
	if practice != null:
		var how := "fast" if fast_dice else ("drag" if release != null else "button")
		practice.record(runner, dice, bot.choose_dice(runner), practice_reason, how)
		practice_reason = ""
	selected.clear()
	busy = true
	_card_clear()
	card_box.add_child(UI.label("The dice tumble...", 16, UI.INK_SOFT, "italic"))
	var ts: Array = []
	if fast_dice:
		table.clear_player()
		ts = Odds.roll(dice, rng)
		results = []
	else:
		var res: Array
		if release != null:
			res = await table.release(release)
		else:
			res = await table.throw_player(dice)
		results = res
		for i in dice.size():
			var t := S.make_thrown(dice[i], res[i].value - 1)
			t.cocked = res[i].cocked
			t.alt = res[i].alt - 1
			ts.append(t)
		await _echoes(ts)
	busy = false
	pending = ts
	_settle_cocked()


## Echo faces: the die is thrown again and the new number added (up to three times).
func _echoes(ts: Array) -> void:
	for chain in Odds.ECHO_CHAIN:
		var idx: Array = []
		for i in ts.size():
			var t: Dictionary = ts[i]
			if not t.cocked and t.get("echo_face", t.face) >= 0 and Dice.face_rune(t.die, t.get("echo_face", t.face)) == "echo":
				idx.append(i)
		if idx.is_empty():
			return
		var nodes: Array = idx.map(func(i): return results[i].node)
		_on_said(runner.teller.line("echo", {"die": ts[idx[0]].die.name}), "teller")
		var res: Array = await table.rethrow(nodes)
		for k in idx.size():
			var t: Dictionary = ts[idx[k]]
			var nf: int = res[k].value - 1
			t.echo += Dice.face_n(t.die, nf)
			t.echo_face = nf if not res[k].cocked else -1
			table.show_tag(results[idx[k]].node, S.raw(t), false, t.die)


## Cocked dice must be decided before the throw counts: take either leaning face (1 Fate,
## free for Bone), or throw it again alone for free.
func _settle_cocked() -> void:
	var idx := -1
	for i in pending.size():
		if pending[i].cocked:
			idx = i
			break
	if idx < 0:
		var ts := pending
		pending = []
		for t in ts:
			t.erase("echo_face")
		runner.submit_throw(ts)
		return
	var t: Dictionary = pending[idx]
	if opt_autoplay:
		_rethrow_cocked(idx)
		return
	_card_clear()
	_card_title(tr("Cocked: %s") % t.die.name, "it leans between two faces")
	card_box.add_child(UI.label(runner.teller.line("cocked", {"die": t.die.name}), 15, UI.INK_SOFT, "italic"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card_box.add_child(row)
	var cost: int = runner.steady_cost(t)
	for f in [t.face, t.alt]:
		var n := Dice.face_n(t.die, f)
		var b := UI.seal_button(tr("Take %d (%s)") % [n, "free" if cost == 0 else "1 Fate"], 15)
		b.disabled = cost > runner.state.fate
		b.pressed.connect(func():
			if runner.pay_steady(t):
				t.face = f
				t.cocked = false
				if results.size() > idx:
					await table.turn_to(results[idx].node, f + 1)
				_refresh_status()
				_settle_cocked())
		row.add_child(b)
	var rb := UI.seal_button("Throw it again (free)", 15, Color("#5a4a3a"))
	rb.pressed.connect(func(): _rethrow_cocked(idx))
	row.add_child(rb)


func _rethrow_cocked(idx: int) -> void:
	busy = true
	var t: Dictionary = pending[idx]
	if results.size() > idx:
		var res: Array = await table.rethrow([results[idx].node])
		t.face = res[0].value - 1
		t.alt = res[0].alt - 1
		t.cocked = res[0].cocked
	else:
		t.face = Dice.sample(t.die, rng)
		t.cocked = false
	busy = false
	_settle_cocked()


func _foe_throw() -> void:
	_card_clear()
	var a: Dictionary = runner.active
	var who: String = a.run.foe.name if a.type == "combat" else a.run.opponent.name
	_card_title(who, "throws first")
	card_box.add_child(UI.label("Watch the tray.", 15, UI.INK_SOFT, "italic"))
	_refresh_hand(false)
	busy = true
	table.clear_player()
	var vals: Array = []
	if fast_dice:
		table.clear_foe()
		for d in runner.foe_dice:
			vals.append(rng.randi_range(1, int(d.sides)))
	else:
		vals = await table.throw_foe(runner.foe_dice)
	busy = false
	runner.set_foe_values(vals)


func _quake() -> void:
	busy = true
	var idx: Array = runner.quake_targets()
	var map := {}
	if fast_dice or results.is_empty():
		for i in idx:
			map[i] = Odds.roll([runner.thrown[i].die], rng)[0]
	else:
		var nodes: Array = idx.map(func(i): return results[i].node)
		var res: Array = await table.rethrow(nodes)
		for k in idx.size():
			var t := S.make_thrown(runner.thrown[idx[k]].die, res[k].value - 1)
			map[idx[k]] = t
	busy = false
	runner.apply_rethrow(map)


# ===================================================================== assigning

func _slot_names() -> Array:
	var a: Dictionary = runner.active
	match a.type:
		"combat":
			return Combat.STANCES.map(func(s): return Combat.STANCE_NAMES[s])
		"contest":
			return ["Press", "Hold"]
	return a.run.slots.map(func(s): return s.get("label", "") if s.get("label", "") != "" else Dice.ASPECT_NAMES[s.aspect])


func _slot_aspects() -> Array:
	var a: Dictionary = runner.active
	match a.type:
		"combat":
			return Combat.STANCES.map(func(s): return Combat.STANCE_ASPECT[s])
		"contest":
			return [a.run.aspect, a.run.aspect]
	return a.run.slots.map(func(s): return s.aspect)


func _show_assign() -> void:
	var a: Dictionary = runner.active
	assign_arr = runner.suggestion.assign.duplicate()
	read_mode = runner.suggestion.get("read_mode", "expose")
	sel_chip = -1
	_render_assign()


func _render_assign() -> void:
	_card_clear()
	_refresh_hand(false)
	var a: Dictionary = runner.active
	var thrown: Array = runner.thrown
	var title := "Place your dice"
	match a.type:
		"combat": title = tr("%s: Resolve %d, %s") % [a.run.foe.name, maxi(0, a.run.resolve), a.run.intent_text()]
		"contest": title = tr("%s: Resolve %d, pushing %d") % [a.run.opponent.name, maxi(0, a.run.resolve), a.run.pressure]
		_: title = a.run.title if a.run.title != "" else "Place your dice"
	_card_title(title)
	# combos and notes
	var notes: Array = runner.ev.notes
	if not notes.is_empty():
		card_box.add_child(UI.label(" · ".join(notes), 12, Color("#2a6a2a")))
	# chips
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 8)
	card_box.add_child(chips)
	chips.add_child(UI.label("Dice:", 13, UI.INK_SOFT))
	for i in thrown.size():
		var t: Dictionary = thrown[i]
		var tile = UI.DieTile.new(t.die, 52.0)
		tile.caption = UI.INK
		tile.big = str(S.raw(t)) + (("" if S.rune(t) == "" else Dice.RUNE_GLYPH[S.rune(t)]))
		tile.selected = sel_chip == i
		tile.badge = _slot_names()[assign_arr[i]] if assign_arr[i] >= 0 else "-"
		tile.tooltip_text = Dice.tooltip(t.die) + (tr("\nThis face: %s") % Dice.RUNES.get(S.rune(t), "") if S.rune(t) != "" else "")
		tile.pressed.connect(func(_t): _select_chip(i))
		chips.add_child(tile)
	# slots
	var names := _slot_names()
	var aspects := _slot_aspects()
	var prev: Dictionary = runner.preview(assign_arr, _pair_pick(), read_mode)
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 6)
	card_box.add_child(srow)
	for s in names.size():
		var b := UI.card_button("", 13, "ui")
		b.custom_minimum_size = Vector2(0, 52)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		var placed: Array = []
		for i in thrown.size():
			if assign_arr[i] == s:
				placed.append(str(S.raw(thrown[i])))
		var line2 := ""
		match a.type:
			"challenge", "laststand", "flee":
				var sl: Dictionary = a.run.slots[s]
				line2 = "%d / %d  (+%d)" % [prev.progress[s], sl.target, prev.totals[s]]
			"contest":
				line2 = "%d" % (prev.press if s == 0 else prev.hold)
			"combat":
				line2 = Combat.STANCE_TEXT[Combat.STANCES[s]].left(30)
		b.text = "%s [%s]\n%s" % [names[s], Dice.ASPECT_GLYPH[aspects[s]], line2]
		b.tooltip_text = Combat.STANCE_TEXT.get(Combat.STANCES[s] if a.type == "combat" else "", "") + (tr("\nFull value for %s dice, half for others.") % Dice.ASPECT_NAMES[aspects[s]] if aspects[s] != "any" else "\nEvery die counts in full.")
		b.pressed.connect(func(): _place(s))
		srow.add_child(b)
	# preview line
	var pl := UI.label(_preview_text(prev), 14, UI.INK)
	pl.autowrap_mode = TextServer.AUTOWRAP_WORD
	card_box.add_child(pl)
	# actions
	var arow := HBoxContainer.new()
	arow.add_theme_constant_override("separation", 6)
	card_box.add_child(arow)
	var fl := UI.label(tr("Fate %d:") % runner.state.fate, 13, UI.INK)
	arow.add_child(fl)
	var has_sel := sel_chip >= 0
	var nd := UI.seal_button("Nudge -1", 12, Color("#7a5a1a"))
	nd.disabled = not has_sel or runner.state.fate < 1 or (has_sel and thrown[sel_chip].face <= 0)
	nd.tooltip_text = "Turn the selected die one face down (1 Fate)."
	nd.pressed.connect(func(): _nudge(-1))
	arow.add_child(nd)
	var nu := UI.seal_button("Nudge +1", 12, Color("#7a5a1a"))
	nu.disabled = not has_sel or runner.state.fate < 1 or (has_sel and thrown[sel_chip].face >= thrown[sel_chip].die.sides - 1)
	nu.tooltip_text = "Turn the selected die one face up (1 Fate)."
	nu.pressed.connect(func(): _nudge(1))
	arow.add_child(nu)
	var rr := UI.seal_button("Reroll", 12, Color("#7a5a1a"))
	rr.disabled = not has_sel or runner.state.fate < 1
	rr.tooltip_text = "Throw the selected die again; you keep the new result (1 Fate)."
	rr.pressed.connect(_reroll)
	arow.add_child(rr)
	var bp := UI.seal_button("Bump table", 12, Color("#7a5a1a"))
	bp.disabled = runner.state.fate < 2 or runner.bump_targets().is_empty()
	bp.tooltip_text = "Re-throw every die showing its lowest face (2 Fate)."
	bp.pressed.connect(_bump)
	arow.add_child(bp)
	if not runner.bell_targets().is_empty():
		var bell := UI.seal_button("Wren's bell", 12, Color("#2a5a6a"))
		bell.tooltip_text = "Once in the climax: re-throw every die showing 1."
		bell.pressed.connect(_bell)
		arow.add_child(bell)
	if a.type == "combat":
		var rm := UI.seal_button(tr("Read: %s") % read_mode.capitalize(), 12, Color("#1f5a3a"))
		rm.tooltip_text = "What a Read die (3 or more) does: Expose (+50% damage) or Silence one trait."
		rm.pressed.connect(func():
			read_mode = "silence" if read_mode == "expose" else "expose"
			_render_assign())
		arow.add_child(rm)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arow.add_child(sp)
	# A single goal takes every die, so there is nothing to place: only Fate to spend, or not.
	var one_goal: bool = a.type in ["challenge", "laststand", "flee"] and a.run.slots.size() == 1
	if not one_goal:
		var best := UI.seal_button("Best", 13, Color("#5a4a3a"))
		best.tooltip_text = "Place every die where it does the most good."
		best.pressed.connect(func():
			assign_arr = runner.suggestion.assign.duplicate()
			read_mode = runner.suggestion.get("read_mode", "expose")
			_render_assign())
		arow.add_child(best)
	var ok := UI.seal_button("Take it" if one_goal else "Confirm", 16)
	ok.pressed.connect(_confirm)
	arow.add_child(ok)
	for i in results.size():
		if is_instance_valid(results[i].node):
			table.highlight(results[i].node, i == sel_chip)


func _pair_pick() -> int:
	if runner.ev.combos.pair.is_empty():
		return 0
	var a: Dictionary = runner.active
	var best := 0
	var best_v := -INF
	for pp in [0, 1]:
		var p: Dictionary = runner.preview(assign_arr, pp, read_mode)
		var v := 0.0
		match a.type:
			"challenge", "laststand", "flee":
				v = p.totals.reduce(func(x, y): return x + y, 0) + p.tier * 100.0
			"contest":
				v = p.press + p.hold - p.taken * 0.5
			"combat":
				v = p.total_dealt - p.taken * 1.2
		if v > best_v:
			best_v = v
			best = pp
	return best


func _preview_text(p: Dictionary) -> String:
	var a: Dictionary = runner.active
	match a.type:
		"challenge", "laststand", "flee":
			if p.final:
				return tr("This is the last throw: it will be a %s.") % S.TIER_NAMES[p.tier]
			return "Progress carries over to the next try."
		"contest":
			var t := tr("Press %d against Resolve %d. Hold %d against their %d: you lose %d Nerve.") % [p.press, maxi(0, a.run.resolve), p.hold, a.run.pressure, p.taken]
			if p.broken:
				t += " They break!"
			return t
		"combat":
			var bits: Array[String] = [tr("You deal %d%s") % [p.total_dealt, tr(" (fire %d)") % p.burn if p.burn > 0 else ""]]
			if p.evaded > 0:
				bits.append(tr("dodge %d") % p.evaded)
			if p.blocked > 0:
				bits.append(tr("block %d") % p.blocked)
			if p.tricked > 0:
				bits.append(tr("trick off %d") % p.tricked)
			if p.exposed:
				bits.append("exposed")
			if p.silenced != "":
				bits.append(tr("silence %s") % p.silenced)
			var t := ", ".join(bits) + tr(". You take %d.") % p.taken
			if p.hamstrung:
				t += " Hamstrung!"
			if p.killed:
				t += " It falls!"
			return t
	return ""


func _select_chip(i: int) -> void:
	sel_chip = -1 if sel_chip == i else i
	_render_assign()


func _place(s: int) -> void:
	if sel_chip < 0:
		# No die selected: cycle the first die that isn't here yet into this slot.
		for i in assign_arr.size():
			if assign_arr[i] != s:
				assign_arr[i] = s
				break
	else:
		assign_arr[sel_chip] = s
		sel_chip = -1
	_render_assign()


func _nudge(dir: int) -> void:
	var i := sel_chip
	if i < 0:
		return
	var keep := assign_arr.duplicate()
	if runner.nudge(i, dir):
		if results.size() > i:
			await table.turn_to(results[i].node, runner.thrown[i].face + 1)
		_refresh_status()
		assign_arr = keep
		sel_chip = i
		_render_assign()


func _reroll() -> void:
	var i := sel_chip
	if i < 0 or not runner.pay_reroll(i):
		return
	await _rethrow_indices([i])


func _bump() -> void:
	if not runner.pay_bump():
		return
	await _rethrow_indices(runner.bump_targets())


func _bell() -> void:
	var idx: Array = runner.bell_targets()
	runner.use_bell()
	await _rethrow_indices(idx)


func _rethrow_indices(idx: Array) -> void:
	busy = true
	var map := {}
	if fast_dice or results.is_empty():
		for i in idx:
			map[i] = Odds.roll([runner.thrown[i].die], rng)[0]
	else:
		var res: Array = await table.rethrow(idx.map(func(i): return results[i].node))
		for k in idx.size():
			var t := S.make_thrown(runner.thrown[idx[k]].die, res[k].value - 1)
			if res[k].cocked:
				# Settle a cocked re-throw on the lower face; no second prompt mid-assignment.
				t.face = mini(res[k].value, res[k].alt) - 1
			map[idx[k]] = t
	busy = false
	_refresh_status()
	runner.apply_rethrow(map)


func _confirm() -> void:
	if busy:
		return
	for i in results.size():
		if is_instance_valid(results[i].node):
			table.highlight(results[i].node, false)
	runner.assign(assign_arr.duplicate(), _pair_pick(), read_mode)


func _slots_text(run) -> String:
	var parts: Array[String] = []
	for k in run.slots.size():
		parts.append("%s %d/%d" % [Dice.ASPECT_NAMES[run.slots[k].aspect], run.progress[k], run.slots[k].target])
	return ", ".join(parts)


func _slot_rows(run, _unused) -> void:
	for k in run.slots.size():
		var sl: Dictionary = run.slots[k]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		card_box.add_child(row)
		var name_l := UI.label("%s [%s]" % [Dice.ASPECT_NAMES[sl.aspect] if sl.aspect != "any" else "Stand", Dice.ASPECT_GLYPH[sl.aspect]], 15, Dice.ASPECT_COLOR[sl.aspect].darkened(0.3))
		name_l.custom_minimum_size.x = 110
		row.add_child(name_l)
		var bar := ProgressBar.new()
		bar.max_value = sl.target
		bar.value = mini(run.progress[k], sl.target)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(380, 16)
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color("#2a1608")
		var fg := StyleBoxFlat.new()
		fg.bg_color = Dice.ASPECT_COLOR[sl.aspect]
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fg)
		row.add_child(bar)
		row.add_child(UI.label(tr("%d of %d   (Mixed from %d, Triumph at %d)") % [run.progress[k], sl.target, maxi(0, sl.target - S.MIXED_WINDOW), sl.target + S.TRIUMPH_SURPLUS], 13, UI.INK))


# ===================================================================== the Pouch

var _pouch_mode := ""
var _prefilled := false
var _detail: Label


func _show_pouch_screen(mode: String) -> void:
	_pouch_mode = mode
	card.visible = false
	_refresh_hand(false)
	UI.clear(overlay)
	var p := UI.panel(UI.PAPER, 16)
	p.position = Vector2(12, 60)
	p.custom_minimum_size = Vector2(CARD_W, 0)
	overlay.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	var pouch = runner.pouch
	if mode == "prepare" and pouch.pouch.is_empty() and campaign.tales_played == 0 and not _prefilled:
		# A first-timer gets a sensible Pouch to start from; every die can be swapped.
		_prefilled = true
		bot.pack(campaign, "balanced")
	if mode == "prepare":
		v.add_child(UI.label("Packing the Pouch", 22, Color("#6a1010"), "title"))
		v.add_child(UI.wrap_label("Click a die on the shelf to pack it; click a packed die to put it back. The Pouch is your deck for the whole tale; the Saddlebag waits at the Waystone, where you may swap up to 2 dice.", 15))
	else:
		v.add_child(UI.label("The Waystone", 22, Color("#6a1010"), "title"))
		v.add_child(UI.wrap_label(tr("Swaps left: %d. Click a die to move it between Pouch and Saddlebag. Cursed dice cannot leave the Pouch.") % pouch.swaps_left, 15))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	v.add_child(cols)
	if mode == "prepare":
		_pouch_column(cols, "Shelf", pouch.shelf(), "shelf", -1, -1)
	_pouch_column(cols, "Pouch", pouch.pouch, "pouch", pouch.weight(), pouch.weight_limit)
	_pouch_column(cols, "Saddlebag", pouch.saddlebag, "bag", Pouch.weight_of(pouch.saddlebag), pouch.saddle_limit)
	_detail = UI.wrap_label("Hover a die to read it.", 14, UI.INK_SOFT, "body")
	_detail.custom_minimum_size = Vector2(CARD_W - 40, 66)
	v.add_child(_detail)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(row)
	var ok := UI.seal_button("Set out" if mode == "prepare" else "Rest is over", 16)
	ok.disabled = pouch.pouch.is_empty()
	ok.pressed.connect(func():
		UI.clear(overlay)
		if mode == "prepare":
			runner.done_prepare()
		else:
			runner.done_waystone())
	row.add_child(ok)


func _pouch_column(parent: Control, title: String, dice: Array, where: String, w: int, limit: int) -> void:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(col)
	var head := title
	if limit > 0:
		head += tr("   weight %d / %d") % [w, limit]
	col.add_child(UI.label(head, 15, UI.INK))
	var bg := PanelContainer.new()
	bg.add_theme_stylebox_override("panel", UI.paper_box(Color(0.15, 0.09, 0.05, 0.9), Color("#8a5a2a"), 6, 6))
	bg.custom_minimum_size = Vector2(0, 210)
	col.add_child(bg)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	bg.add_child(flow)
	for d in dice:
		var tile = UI.DieTile.new(d, 52.0)
		tile.mouse_entered.connect(func(): _detail.text = Dice.tooltip(d).replace("\n", "   "))
		tile.pressed.connect(func(_t): _move_die(d, where))
		flow.add_child(tile)


func _move_die(d: Dictionary, where: String) -> void:
	var pouch = runner.pouch
	if _pouch_mode == "prepare":
		match where:
			"shelf":
				if not pouch.add(d) and not pouch.bag(d):
					_detail.text = tr("No room for the %s: the Pouch holds weight %d and the Saddlebag %d.") % [d.name, pouch.weight_limit, pouch.saddle_limit]
					return
			"pouch":
				if not pouch.remove(d):
					_detail.text = tr("The %s is cursed. It will not leave your Pouch.") % d.name
					return
			"bag":
				pouch.unbag(d)
	else:
		if not pouch.waystone_swap(d):
			_detail.text = "You can't move that: no swaps left, no room, or it is cursed."
			return
	_show_pouch_screen(_pouch_mode)


# ===================================================================== ending

func _show_ending() -> void:
	card.visible = false
	_refresh_hand(false)
	table.clear_player()
	table.clear_foe()
	if practice != null:
		_show_practice_summary()
		return
	# The tale took the night.
	night_lines = Patrons.pass_nights(campaign, 1)
	campaign.save()
	_clear_tale_save()
	UI.clear(overlay)
	var st = runner.state
	var p := UI.panel(UI.PAPER, 18)
	# At the bottom, so the finished tale board stays in view above it.
	p.anchor_top = 1.0
	p.anchor_bottom = 1.0
	p.offset_left = 12
	p.offset_right = 12 + CARD_W
	p.offset_bottom = -12
	p.offset_top = -12
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	overlay.add_child(p)
	hand_panel.visible = false
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	p.add_child(v)
	var all_endings: Array = _tale_endings(runner.tale)
	var etitle: String = st.ending
	for en in all_endings:
		if en.id == st.ending:
			etitle = en.title
	var tid: String = runner.tale.get("id", "")
	var found: int = campaign.endings_seen.filter(func(e): return String(e).begins_with(tid + ":")).size()
	v.add_child(UI.label(tr("Ending: %s") % etitle, 26, Color("#6a1010"), "title"))
	v.add_child(UI.label(tr("Endings found in %s: %d of %d   ·   Renown %d   ·   Coin %d") % [runner.tale.get("title", ""), found, all_endings.size(), campaign.renown, campaign.coin], 14, UI.INK_SOFT))
	if not campaign.wounds.is_empty():
		v.add_child(UI.wrap_label(tr("You carry home: %s. Sister Maud can treat them.") % ", ".join(campaign.wounds), 14, Color("#8a2a1a")))
	if not st.gained.is_empty():
		v.add_child(UI.label("Dice you came home with", 15, UI.INK))
		var row := HBoxContainer.new()
		v.add_child(row)
		for d in st.gained:
			var t = UI.DieTile.new(d, 58.0)
			t.caption = UI.INK
			t.dim = d.ally
			row.add_child(t)
	if not st.lost.is_empty():
		v.add_child(UI.label("Lost: " + ", ".join(st.lost.map(func(d): return d.name)), 14, Color("#8a2a1a")))
	for c in st.chronicle:
		v.add_child(UI.wrap_label("Chronicle: " + c, 15, UI.INK, "italic"))
	var ep: String = st.epithet()
	if ep != "":
		v.add_child(UI.wrap_label(tr("The Teller will remember you as the %s traveller.") % ep, 15, UI.INK_SOFT, "italic"))
	var row2 := HBoxContainer.new()
	row2.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(row2)
	var b := UI.seal_button("Back to the tavern", 16)
	b.pressed.connect(func():
		runner = null
		_refresh_status()
		_refresh_hand(false)
		_show_tavern())
	row2.add_child(b)
	if opt_quit_at_end:
		print("ENDING: ", st.ending, "  throws: ", st.throws, "  scenes: ", st.visited.size())
		await _wait(20)
		await _shot("ending_final")
		get_tree().quit()


static func _tale_endings(t: Dictionary) -> Array:
	for id in t.get("scenes", {}):
		if t.scenes[id].get("type", "") == "ending":
			return t.scenes[id].get("endings", [])
	return []


func _show_practice_summary() -> void:
	UI.clear(overlay)
	var sm: Dictionary = practice.summary()
	var path: String = practice.save()
	var p := UI.panel(UI.PAPER, 18)
	p.position = Vector2(12, 60)
	p.custom_minimum_size = Vector2(CARD_W, 0)
	overlay.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	v.add_child(UI.label("Practice done", 26, Color("#6a1010"), "title"))
	var tiers: Dictionary = sm.tiers
	var tl: Array[String] = []
	for t in S.TIER_NAMES:
		tl.append("%s %d" % [t, int(tiers.get(t, 0))])
	v.add_child(UI.label(tr("%d challenges, %d throws.   %s") % [sm.challenges, sm.throws, "   ".join(tl)], 15, UI.INK))
	v.add_child(UI.wrap_label(tr("You picked the same dice as the table's own suggestion %d times out of %d, and beat its odds %d times. On average your picks gave up %d points of odds against it.") % [sm.same, sm.throws, sm.better, roundi(sm.given_up * 100)], 15, UI.INK))
	var rl: Array[String] = []
	for r in sm.reasons:
		rl.append("%s %d" % [r, sm.reasons[r]])
	v.add_child(UI.wrap_label("Your reasons: " + ", ".join(rl), 14, UI.INK_SOFT, "italic"))
	if path != "":
		v.add_child(UI.wrap_label(tr("The full log is saved at %s") % path, 12, UI.INK_SOFT))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(row)
	var b := UI.seal_button("Back to the tavern", 16)
	b.pressed.connect(func():
		campaign = home_campaign
		home_campaign = null
		practice = null
		log_text.clear()
		runner = null
		_refresh_status()
		_refresh_hand(false)
		_show_title())
	row.add_child(b)
	if opt_quit_at_end:
		print("PRACTICE: ", JSON.stringify(sm), "  log: ", path)
		await _wait(20)
		await _shot("practice_final")
		get_tree().quit()


# ===================================================================== input

func _input(event: InputEvent) -> void:
	# Which hands are on the game: a controller or the arrow keys bring back focus highlights,
	# the mouse puts them away.
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		pad_mode = true
	elif event is InputEventKey and event.pressed and event.keycode in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_TAB]:
		pad_mode = true
	elif event is InputEventMouseButton and event.pressed:
		pad_mode = false
	if _rebinding != "":
		var code := Controls.code_of(event)
		if code != "" and event.is_pressed() and not event.is_echo():
			if code != "key:%d" % KEY_ESCAPE:
				Controls.rebind(_rebinding, code)
			_rebinding = ""
			get_viewport().set_input_as_handled()
			_show_options()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and cam_mode == "board" and not dragging:
		var txt: String = board.hover_text(event.position, camera)
		hover_label.visible = txt != ""
		hover_label.text = txt
		hover_label.position = event.position + Vector2(16, 10)
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		_tray_mouse(event)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if runner and runner.phase == "assign" and not busy and event.keycode >= KEY_1 and event.keycode <= KEY_9:
			var i: int = event.keycode - KEY_1
			if i < runner.thrown.size():
				_select_chip(i)
			return
		if event.keycode == KEY_F4:
			Settings.show_fps = not Settings.show_fps
			Settings.save_settings()
			return
	if event.is_echo() or not event.is_pressed():
		return
	if event.is_action_pressed("quit"):
		get_tree().quit()
	elif event.is_action_pressed("fast_dice"):
		fast_dice = not fast_dice
		fast_toggle.button_pressed = fast_dice
	elif event.is_action_pressed("view"):
		if runner != null:
			_set_view("tray" if cam_mode == "board" else "board")
	elif event.is_action_pressed("best"):
		if runner and runner.phase == "assign" and not busy:
			assign_arr = runner.suggestion.assign.duplicate()
			read_mode = runner.suggestion.get("read_mode", "expose")
			_render_assign()
	elif event.is_action_pressed("throw"):
		if runner and runner.phase == "throw":
			_do_throw()
	elif event.is_action_pressed("confirm"):
		if runner == null:
			return
		match runner.phase:
			"outcome": _continue()
			"assign": _confirm()
			"throw": _do_throw()


# ===================================================================== controller

var pad_mode := false
var _focus_key := []             # where focus was, as [container, index], to restore it after a redraw
var _stick_peak := Vector2.ZERO  # the right stick's furthest push in the current flick
var _rebinding := ""             # the action waiting for a key or button on the Options screen


func _on_focus_changed(c: Control) -> void:
	if c == null:
		return
	var box := _focus_box()
	if box != null:
		var list := _focusables(box)
		_focus_key = [box, list.find(c)]


## The panel focus belongs in: an open overlay (title, Options, Chronicle), else the card.
func _focus_box() -> Control:
	if overlay != null and overlay.get_child_count() > 0:
		return overlay
	if card != null and card.visible:
		return card
	return null


func _focusables(box: Node) -> Array:
	var out: Array = []
	var stack: Array = [box]
	if box == card and hand_panel.visible:
		stack = [card, hand_panel]   # the Hand's dice are picked alongside the card
	while not stack.is_empty():
		var n: Node = stack.pop_front()
		if n is Control and not (n as Control).is_visible_in_tree():
			continue
		if n != box and n != hand_panel and n is Control and (n as Control).focus_mode == Control.FOCUS_ALL \
				and not (n is BaseButton and (n as BaseButton).disabled) and not n is ScrollContainer:
			out.append(n)
		stack = n.get_children() + stack   # depth first, in reading order
	return out


func _process_pad(delta: float) -> void:
	# Keep something focused while a controller is in use: after a card is redrawn, focus goes back
	# to the same place in it (or the first thing that can be chosen).
	if pad_mode and get_viewport().gui_get_focus_owner() == null:
		var box := _focus_box()
		if box != null:
			var list := _focusables(box)
			if not list.is_empty():
				var i := 0
				if _focus_key.size() == 2 and _focus_key[0] == box:
					i = clampi(int(_focus_key[1]), 0, list.size() - 1)
				(list[i] as Control).grab_focus()
	# The Teller's lines scroll on the triggers (or Page Up / Page Down).
	var sc := Input.get_action_strength("log_down") - Input.get_action_strength("log_up")
	if absf(sc) > 0.1 and log_text != null:
		var bar := log_text.get_v_scroll_bar()
		bar.value += sc * delta * 600.0
	# Throwing with the right stick: push to pick the dice up over the tray, flick and let the
	# stick spring back to throw. Held still at the edge and released gently, they drop.
	if runner == null or runner.phase != "throw" or busy or selected.is_empty():
		_stick_peak = Vector2.ZERO
		return
	var stick := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if stick.length() > Controls.STICK_DEADZONE:
		if not table.is_holding():
			table.hold_player(selected, Table.clamp_hold(MAGNIFY_AT))
			pad_holding = true
		if stick.length() >= _stick_peak.length():
			_stick_peak = stick
		var right := Vector3(camera.basis.x.x, 0, camera.basis.x.z).normalized()
		var away := Vector3(-camera.basis.z.x, 0, -camera.basis.z.z).normalized()
		table.move_hold(Table.clamp_hold(MAGNIFY_AT + (right * stick.x - away * stick.y) * 2.5), delta)
	elif pad_holding:
		pad_holding = false
		var vel := Controls.stick_velocity(_stick_peak, camera.basis, Table.MAX_THROW)
		_stick_peak = Vector2.ZERO
		_do_throw(vel)


var pad_holding := false


# ===================================================================== hands on the tray

var dragging := false
var drag_samples: Array = []     # [[time, world point]]
const DRAG_WINDOW := 0.12        # seconds of motion that set the throw's velocity
const DRAG_GAIN := 1.15


## Mouse on the tray: drag to throw in the throw phase, click a die to pick it when placing.
func _tray_mouse(event: InputEvent) -> void:
	if runner == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if runner.phase == "throw" and not busy and not selected.is_empty():
				_drag_start(event.position)
			elif runner.phase == "assign" and not busy:
				var n = table.node_at(camera, event.position)
				if n != null:
					for i in results.size():
						if results[i].node == n:
							_select_chip(i)
		elif dragging:
			_drag_end(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and dragging:
		# Right click while holding: put the dice back in the Hand.
		dragging = false
		table.cancel_hold()
		_show_throw()
	elif event is InputEventMouseMotion and dragging:
		# Held dice hover under the cursor: intersect the plane they float in, not the felt.
		var p = Table.table_point(camera, event.position, Table.HOLD_HEIGHT)
		if p != null:
			drag_samples.append([Time.get_ticks_msec() / 1000.0, Table.clamp_hold(p)])
			while drag_samples.size() > 40:
				drag_samples.pop_front()


func _drag_start(screen: Vector2) -> void:
	var p = Table.table_point(camera, screen)
	if p == null:
		return
	# Only over the tray itself (with a little slack), so clicks elsewhere don't pick up dice.
	if absf(p.x) > Tavern.TRAY.x / 2 + 2.0 or absf(p.z) > Tavern.TRAY.y / 2 + 2.0:
		return
	if fast_dice:
		_do_throw()
		return
	dragging = true
	var hp = Table.table_point(camera, screen, Table.HOLD_HEIGHT)
	if hp != null:
		p = hp
	drag_samples = [[Time.get_ticks_msec() / 1000.0, Table.clamp_hold(p)]]
	table.hold_player(selected, p)
	_card_clear()
	card_box.add_child(UI.label("Shake them... and let go. Flick to throw hard. Right-click to put them back.", 15, UI.INK_SOFT, "italic"))


func _drag_end(screen: Vector2) -> void:
	dragging = false
	var p = Table.table_point(camera, screen, Table.HOLD_HEIGHT)
	var now := Time.get_ticks_msec() / 1000.0
	if p != null:
		drag_samples.append([now, Table.clamp_hold(p)])
	# Velocity from the last moment of the gesture (a flick), not the whole drag.
	var vel := Vector3.ZERO
	var last: Array = drag_samples[-1]
	for k in range(drag_samples.size() - 1, -1, -1):
		var s: Array = drag_samples[k]
		if last[0] - s[0] >= DRAG_WINDOW or k == 0:
			var dt: float = maxf(0.016, last[0] - s[0])
			vel = (last[1] - s[1]) / dt * DRAG_GAIN
			break
	if now - last[0] > 0.15:
		vel = Vector3.ZERO   # held still before letting go: a drop
	_do_throw(vel)


func _process_hold(delta: float) -> void:
	if dragging and table.is_holding() and not drag_samples.is_empty():
		table.move_hold(drag_samples[-1][1], delta)


# ===================================================================== testing

func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _shot(tag: String) -> void:
	if opt_shots == "" or shots_taken >= opt_max_shots or DisplayServer.get_name() == "headless":
		return
	if not opt_shot_phases.is_empty() and not tag in opt_shot_phases:
		return
	await _wait(8)
	var guard := 0
	while (board._moving or (_cam_tween != null and _cam_tween.is_running())) and guard < 240:
		await get_tree().process_frame
		guard += 1
	if guard > 0:
		await _wait(12)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	shots_taken += 1
	var path := tr("%s/%02d_%s.png") % [opt_shots, shots_taken, tag]
	img.save_png(path)
	print("shot ", path)


## A simulated mouse gesture across the tray, through the same input handler a player uses.
func _autoplay_drag() -> void:
	var a := camera.unproject_position(Vector3(rng.randf_range(-6, -3), 0, rng.randf_range(-2, 3)))
	var b := camera.unproject_position(Vector3(rng.randf_range(2, 6), 0, rng.randf_range(-3, 2)))
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = a
	_tray_mouse(down)
	var steps := 12
	for k in steps + 1:
		var m := InputEventMouseMotion.new()
		m.position = a.lerp(b, float(k) / steps)
		_tray_mouse(m)
		await get_tree().process_frame
		if k == steps / 2:
			await _shot("drag")
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = b
	_tray_mouse(up)


## A bot plays through the real UI: the same buttons a player presses.
func _autoplay_step(serial: int) -> void:
	await _wait(6)
	if serial != phase_serial or busy or runner == null:
		return
	bot.archetype = "balanced"
	match runner.phase:
		"choose":
			var n: int = runner.visible_options().size()
			runner.pick(bot.rng.randi_range(0, n - 1))
		"wager":
			runner.pick_wager(null)
		"prepare":
			bot.pack(campaign, "balanced")
			UI.clear(overlay)
			runner.done_prepare()
		"waystone":
			UI.clear(overlay)
			runner.done_waystone()
		"approach":
			runner.pick_approach(bot.best_approach(runner))
		"throw":
			selected = bot.choose_dice(runner)
			if opt_drag and not fast_dice:
				await _autoplay_drag()
			else:
				_do_throw()
		"assign":
			if not runner.bell_targets().is_empty():
				_bell()
				return
			if opt_drag and not results.is_empty() and is_instance_valid(results[0].node):
				# Click the first die in the tray, as a player would, and check it gets picked.
				var click := InputEventMouseButton.new()
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = true
				click.position = camera.unproject_position(results[0].node.global_position)
				var before := sel_chip
				_tray_mouse(click)
				print("TRAYCLICK ", "ok" if sel_chip != before else "missed")
				sel_chip = -1
			_confirm()
		"push":
			runner.stop()
		"defy":
			runner.defy(true)
		"cost":
			runner.pick_cost(0)
		"outcome":
			_continue()
