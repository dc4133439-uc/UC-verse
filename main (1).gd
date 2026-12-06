extends Node
# Our World - a tiny shared 3D world for two. Everything is built in code.

const SEND_INTERVAL := 0.1
const SPEED := 4.5
const JUMP_SPEED := 6.5
const GRAVITY := 18.0
const SPAWN := Vector3(0, 0.2, 8)
const EMOTE_NAMES := ["Emote", "Wave", "Dance", "Cheer"]
const WARDROBE_POS := Vector3(-4.0, 0.0, 1.2)

# top / bottom colours, long = long sleeves and trousers, skirt = skirt (female only)
var OUTFITS := [
	{"name": "Basic wear", "top": Color(0.92, 0.92, 0.92), "bottom": Color(0.45, 0.45, 0.5), "long": false, "skirt": false},
	{"name": "T-shirt & jeans", "top": Color(0.2, 0.5, 0.8), "bottom": Color(0.15, 0.2, 0.4), "long": true, "skirt": false},
	{"name": "Hoodie", "top": Color(0.55, 0.55, 0.6), "bottom": Color(0.2, 0.2, 0.22), "long": true, "skirt": false},
	{"name": "Formal", "top": Color(0.12, 0.12, 0.15), "bottom": Color(0.1, 0.1, 0.12), "long": true, "skirt": false},
	{"name": "Summer outfit", "top": Color(0.9, 0.35, 0.45), "bottom": Color(0.9, 0.35, 0.45), "long": false, "skirt": true},
	{"name": "Sports", "top": Color(0.95, 0.6, 0.1), "bottom": Color(0.1, 0.1, 0.1), "long": false, "skirt": false},
	{"name": "Pajamas", "top": Color(0.6, 0.75, 0.95), "bottom": Color(0.6, 0.75, 0.95), "long": true, "skirt": false},
]

var font: SystemFont

# --- network ---
var ws: WebSocketPeer = null
var join_sent := false
var connect_started := 0.0
var in_world := false
var my_id := 0
var room_code := ""
var my_name := ""
var notice := ""
var peers := {}
var send_timer := 0.0
var idle_timer := 0.0
var last_pos := Vector3(1e9, 1e9, 1e9)
var last_rot := 0.0
var last_emote := -1

# --- world ---
var player: CharacterBody3D
var avatar: Node3D
var spring: SpringArm3D
var cam_pivot: Node3D
var sun: DirectionalLight3D
var env: Environment
var house_light: OmniLight3D
var yaw := 0.0
var pitch := -0.3
var emote := 0
var jump_requested := false
var t_anim := 0.0

# --- touch controls ---
var move_touch := -1
var look_touch := -1
var move_origin := Vector2.ZERO
var move_vec := Vector2.ZERO

# --- ui ---
var ui_layer: CanvasLayer
var menu_root: Control
var hud_root: Control
var server_edit: LineEdit
var room_edit: LineEdit
var name_edit: LineEdit
var join_btn: Button
var status_label: Label
var chat_label: Label
var chat_row: HBoxContainer
var chat_edit: LineEdit
var clock_label: Label
var emote_btn: Button
var stick_base: Panel
var stick_knob: Panel
var ui_blockers: Array[Control] = []
var chat_lines := PackedStringArray()

# --- character / wardrobe ---
var my_gender := "m"
var my_outfit := 0
var my_color := Color.WHITE
var pending_req := {}
var near_peer: int = 0
var wardrobe_target: int = 0
var male_btn: Button
var female_btn: Button
var wardrobe_btn: Button
var dress_btn: Button
var wardrobe_root: Control
var wardrobe_panel: PanelContainer
var wardrobe_title: Label
var req_panel: PanelContainer
var req_label: Label


func _ready() -> void:
	DisplayServer.screen_set_keep_on(true)
	font = SystemFont.new()
	font.font_names = PackedStringArray(["Noto Sans Bengali", "Noto Sans", "sans-serif"])
	font.allow_system_fallback = true
	_build_world()
	_build_ui()
	_load_config()
	_show_menu("")


# ============================================================ WORLD

func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	return m


func _box(pos: Vector3, size: Vector3, color: Color, collide := true) -> Node3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _mat(color)
	var node: Node3D
	if collide:
		var sb := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shp := BoxShape3D.new()
		shp.size = size
		cs.shape = shp
		sb.add_child(cs)
		sb.add_child(mi)
		node = sb
	else:
		node = mi
	node.position = pos
	add_child(node)
	return node


func _tree(pos: Vector3) -> void:
	var sb := StaticBody3D.new()
	sb.position = pos
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.4
	cyl.height = 3.0
	cs.shape = cyl
	cs.position = Vector3(0, 1.5, 0)
	sb.add_child(cs)
	var trunk := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.25
	cm.bottom_radius = 0.4
	cm.height = 3.0
	trunk.mesh = cm
	trunk.position = Vector3(0, 1.5, 0)
	trunk.material_override = _mat(Color(0.4, 0.26, 0.13))
	sb.add_child(trunk)
	var crown := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 2.0
	sm.height = 4.0
	crown.mesh = sm
	crown.position = Vector3(0, 4.2, 0)
	crown.material_override = _mat(Color(0.15, 0.5, 0.2))
	sb.add_child(crown)
	add_child(sb)


func _build_world() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	add_child(sun)

	# ground and path
	_box(Vector3(0, -0.5, 0), Vector3(140, 1, 140), Color(0.30, 0.55, 0.25))
	_box(Vector3(0, 0.01, 12), Vector3(2.4, 0.02, 14), Color(0.65, 0.6, 0.5), false)

	# house (10 x 10, door on the +z side)
	var wall := Color(0.93, 0.89, 0.8)
	_box(Vector3(0, 0.01, 0), Vector3(10, 0.02, 10), Color(0.6, 0.42, 0.25), false)
	_box(Vector3(-3, 1.5, 5), Vector3(4, 3, 0.3), wall)
	_box(Vector3(3, 1.5, 5), Vector3(4, 3, 0.3), wall)
	_box(Vector3(0, 2.6, 5), Vector3(2, 0.8, 0.3), wall)
	_box(Vector3(0, 1.5, -5), Vector3(10, 3, 0.3), wall)
	_box(Vector3(-5, 1.5, 0), Vector3(0.3, 3, 10), wall)
	_box(Vector3(5, 1.5, 0), Vector3(0.3, 3, 10), wall)
	_box(Vector3(0, 3.15, 0), Vector3(10.8, 0.3, 10.8), Color(0.55, 0.2, 0.18))

	# furniture
	_box(Vector3(-3.4, 0.35, -3.8), Vector3(3, 0.7, 1.1), Color(0.3, 0.4, 0.65))
	_box(Vector3(-3.4, 0.9, -4.3), Vector3(3, 0.8, 0.2), Color(0.25, 0.35, 0.6))
	_box(Vector3(0, 1.4, -4.8), Vector3(3, 1.6, 0.1), Color(0.05, 0.05, 0.07))
	_box(Vector3(0, 0.3, -4.5), Vector3(3.2, 0.6, 0.6), Color(0.35, 0.25, 0.15))
	_box(Vector3(3.4, 0.3, -3.2), Vector3(2.2, 0.6, 3.6), Color(0.85, 0.85, 0.9))
	_box(Vector3(3.4, 0.7, -4.5), Vector3(1.6, 0.2, 0.7), Color(1, 1, 1))
	_box(Vector3(2.2, 0.8, 1.8), Vector3(2, 0.1, 1.2), Color(0.5, 0.33, 0.18))
	for lx in [-0.85, 0.85]:
		for lz in [-0.45, 0.45]:
			_box(Vector3(2.2 + lx, 0.38, 1.8 + lz), Vector3(0.1, 0.76, 0.1), Color(0.4, 0.27, 0.15))
	_box(Vector3(-1.5, 0.02, 0.5), Vector3(3.5, 0.03, 2.5), Color(0.75, 0.3, 0.3), false)
	_box(Vector3(-4.5, 1.1, 1.2), Vector3(0.6, 2.2, 1.6), Color(0.45, 0.3, 0.18))
	_box(Vector3(-4.17, 1.1, 1.2), Vector3(0.04, 2.0, 0.05), Color(0.2, 0.12, 0.07), false)
	var wl := Label3D.new()
	wl.text = "Wardrobe"
	wl.font = font
	wl.font_size = 48
	wl.pixel_size = 0.005
	wl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	wl.no_depth_test = true
	wl.position = Vector3(-4.4, 2.6, 1.2)
	add_child(wl)

	house_light = OmniLight3D.new()
	house_light.position = Vector3(0, 2.6, 0)
	house_light.omni_range = 12.0
	house_light.light_color = Color(1.0, 0.9, 0.75)
	add_child(house_light)

	# trees around
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var placed := 0
	while placed < 34:
		var a := rng.randf() * TAU
		var d := rng.randf_range(12.0, 55.0)
		var p := Vector3(cos(a) * d, 0, sin(a) * d)
		if absf(p.x) < 4.0 and p.z > 4.0:
			continue
		_tree(p)
		placed += 1

	# bench outside
	_box(Vector3(-5, 0.45, 12), Vector3(2, 0.15, 0.6), Color(0.45, 0.3, 0.15))
	_box(Vector3(-5, 0.2, 12), Vector3(1.8, 0.4, 0.4), Color(0.35, 0.23, 0.12))

	# player
	player = CharacterBody3D.new()
	var pcs := CollisionShape3D.new()
	var pcap := CapsuleShape3D.new()
	pcap.radius = 0.3
	pcap.height = 1.8
	pcs.shape = pcap
	pcs.position = Vector3(0, 0.9, 0)
	player.add_child(pcs)
	avatar = _make_avatar("", "m", 0, Color.WHITE)
	player.add_child(avatar)
	player.position = SPAWN
	add_child(player)

	cam_pivot = Node3D.new()
	add_child(cam_pivot)
	spring = SpringArm3D.new()
	spring.spring_length = 16.0
	spring.margin = 0.3
	spring.collision_mask = 0
	spring.add_excluded_object(player.get_rid())
	cam_pivot.add_child(spring)
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.current = true
	spring.add_child(cam)


func _part(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = _mat(color)
	parent.add_child(mi)
	return mi


func _make_avatar(nm: String, gender: String, outfit: int, accent: Color) -> Node3D:
	var o: Dictionary = OUTFITS[clampi(outfit, 0, OUTFITS.size() - 1)]
	var female := gender == "f"
	var skin := Color(0.93, 0.76, 0.62)
	var top: Color = o["top"]
	var bottom: Color = o["bottom"]
	var long_wear: bool = o["long"]
	var skirt: bool = female and bool(o["skirt"])
	var root := Node3D.new()
	var model := Node3D.new()
	model.name = "Model"
	root.add_child(model)

	# torso and hips (different proportions for male / female)
	var tw := 0.45 if female else 0.56
	var td := 0.26 if female else 0.3
	_part(model, Vector3(tw, 0.62, td), Vector3(0, 1.02, 0), top)
	if skirt:
		var sk := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.24
		cm.bottom_radius = 0.36
		cm.height = 0.5
		sk.mesh = cm
		sk.position = Vector3(0, 0.58, 0)
		sk.material_override = _mat(bottom)
		model.add_child(sk)
	else:
		var hw := 0.5 if female else 0.46
		_part(model, Vector3(hw, 0.2, td + 0.02), Vector3(0, 0.66, 0), bottom)

	# legs
	var lx := 0.11 if female else 0.13
	for side in [["LegR", lx], ["LegL", -lx]]:
		var lp := Node3D.new()
		lp.name = side[0]
		lp.position = Vector3(side[1], 0.76, 0)
		var upper_col := skin if skirt else bottom
		var lower_col := bottom if (long_wear and not skirt) else skin
		_part(lp, Vector3(0.17, 0.4, 0.2), Vector3(0, -0.2, 0), upper_col)
		_part(lp, Vector3(0.15, 0.36, 0.18), Vector3(0, -0.58, 0), lower_col)
		_part(lp, Vector3(0.17, 0.08, 0.3), Vector3(0, -0.72, -0.05), Color(0.12, 0.12, 0.14))
		model.add_child(lp)

	# arms
	var ax := 0.33 if female else 0.4
	for side in [["ArmR", ax], ["ArmL", -ax]]:
		var ap := Node3D.new()
		ap.name = side[0]
		ap.position = Vector3(side[1], 1.28, 0)
		_part(ap, Vector3(0.12, 0.3, 0.12), Vector3(0, -0.15, 0), top)
		_part(ap, Vector3(0.1, 0.3, 0.1), Vector3(0, -0.45, 0), top if long_wear else skin)
		model.add_child(ap)

	# head, hair, eyes
	var head := MeshInstance3D.new()
	var hs := SphereMesh.new()
	hs.radius = 0.2
	hs.height = 0.4
	head.mesh = hs
	head.position = Vector3(0, 1.6, 0)
	head.material_override = _mat(skin)
	model.add_child(head)
	var hair_col := Color(0.1, 0.07, 0.06)
	_part(model, Vector3(0.4, 0.14, 0.4), Vector3(0, 1.76, 0.01), hair_col)
	if female:
		_part(model, Vector3(0.42, 0.55, 0.12), Vector3(0, 1.5, 0.19), hair_col)
	for ex in [-0.07, 0.07]:
		var eye := MeshInstance3D.new()
		var es := SphereMesh.new()
		es.radius = 0.03
		es.height = 0.06
		eye.mesh = es
		eye.position = Vector3(ex, 1.62, -0.18)
		eye.material_override = _mat(Color(0.05, 0.05, 0.05))
		model.add_child(eye)

	if nm != "":
		var lbl := Label3D.new()
		lbl.text = nm
		lbl.font = font
		lbl.font_size = 48
		lbl.pixel_size = 0.005
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.no_depth_test = true
		lbl.modulate = accent
		lbl.position = Vector3(0, 2.15, 0)
		root.add_child(lbl)
	return root


func _animate(av: Node3D, moving: bool, em: int) -> void:
	var model := av.get_node("Model") as Node3D
	var ar := model.get_node("ArmR") as Node3D
	var al := model.get_node("ArmL") as Node3D
	var lr := model.get_node("LegR") as Node3D
	var ll := model.get_node("LegL") as Node3D
	var t := t_anim
	var swing := 0.0
	var by := 0.0
	var rz_r := 0.0
	var rz_l := 0.0
	var spin := 0.0
	if moving:
		swing = sin(t * 10.0) * 0.7
		by = absf(sin(t * 10.0)) * 0.04
	elif em == 1:
		rz_r = deg_to_rad(150.0 + sin(t * 9.0) * 20.0)
	elif em == 2:
		by = absf(sin(t * 7.0)) * 0.18
		rz_r = deg_to_rad(130.0 + sin(t * 7.0) * 25.0)
		rz_l = -deg_to_rad(130.0 - sin(t * 7.0) * 25.0)
		spin = t * 2.5
	elif em == 3:
		by = absf(sin(t * 6.0)) * 0.3
		rz_r = deg_to_rad(165.0)
		rz_l = -deg_to_rad(165.0)
	ar.rotation = Vector3(swing, 0, rz_r)
	al.rotation = Vector3(-swing, 0, rz_l)
	lr.rotation = Vector3(-swing * 0.9, 0, 0)
	ll.rotation = Vector3(swing * 0.9, 0, 0)
	model.position = Vector3(0, by, 0)
	model.rotation = Vector3(0, spin, 0)


func _update_day_night() -> void:
	# Uses the phone's real clock, so both of you see the same time of day.
	var td := Time.get_time_dict_from_system()
	var hours := float(td["hour"]) + float(td["minute"]) / 60.0
	var day_t := fmod((hours - 6.0) / 24.0 + 1.0, 1.0)
	var daylight := maxf(sin(day_t * TAU), 0.0)
	sun.rotation_degrees = Vector3(-day_t * 360.0, -30.0, 0.0)
	sun.visible = daylight > 0.02
	sun.light_energy = daylight
	sun.light_color = Color(1.0, 0.8, 0.6).lerp(Color(1.0, 1.0, 0.95), clampf(daylight * 2.0, 0.0, 1.0))
	var night_bg := Color(0.02, 0.03, 0.09)
	var day_bg := Color(0.5, 0.72, 0.95)
	env.background_color = night_bg.lerp(day_bg, clampf(daylight * 1.5, 0.0, 1.0))
	env.ambient_light_color = Color(0.4, 0.45, 0.75).lerp(Color(1, 1, 1), clampf(daylight * 1.5, 0.0, 1.0))
	env.ambient_light_energy = 0.35 + 0.5 * daylight
	house_light.light_energy = 0.3 + 1.6 * (1.0 - daylight)
	if clock_label != null:
		clock_label.text = "%02d:%02d" % [int(td["hour"]), int(td["minute"])]


# ============================================================ UI

func _circle(diameter: float, col: Color) -> Panel:
	var p := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(diameter / 2.0))
	p.add_theme_stylebox_override("panel", sb)
	p.size = Vector2(diameter, diameter)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _mk_button(txt: String, min_size := Vector2(120, 64)) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = min_size
	return b


func _mk_edit(placeholder: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.custom_minimum_size = Vector2(0, 60)
	return e


func _build_ui() -> void:
	var th := Theme.new()
	th.default_font = font
	th.default_font_size = 28

	ui_layer = CanvasLayer.new()
	add_child(ui_layer)
	var root := Control.new()
	root.theme = th
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(root)

	# ---- menu (top aligned so the keyboard doesn't cover it) ----
	var mv := VBoxContainer.new()
	mv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(mv)
	menu_root = mv
	var cc := CenterContainer.new()
	cc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mv.add_child(cc)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(820, 0)
	cc.add_child(panel)
	var mg := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		mg.add_theme_constant_override(side, 14)
	panel.add_child(mg)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	mg.add_child(vb)

	var title := Label.new()
	title.text = "Our World"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	server_edit = _mk_edit("Server address (wss://...)")
	vb.add_child(server_edit)
	room_edit = _mk_edit("Room code (same on both phones)")
	vb.add_child(room_edit)
	name_edit = _mk_edit("Your name")
	vb.add_child(name_edit)
	var grow := HBoxContainer.new()
	grow.add_theme_constant_override("separation", 10)
	vb.add_child(grow)
	var glabel := Label.new()
	glabel.text = "Character:"
	grow.add_child(glabel)
	var grp := ButtonGroup.new()
	male_btn = _mk_button("Male", Vector2(160, 60))
	male_btn.toggle_mode = true
	male_btn.button_group = grp
	male_btn.button_pressed = true
	grow.add_child(male_btn)
	female_btn = _mk_button("Female", Vector2(160, 60))
	female_btn.toggle_mode = true
	female_btn.button_group = grp
	grow.add_child(female_btn)
	join_btn = _mk_button("Join", Vector2(0, 68))
	join_btn.pressed.connect(_on_join_pressed)
	vb.add_child(join_btn)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(780, 0)
	vb.add_child(status_label)

	# ---- HUD ----
	hud_root = Control.new()
	hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hud_root)

	chat_label = Label.new()
	chat_label.position = Vector2(16, 100)
	chat_label.custom_minimum_size = Vector2(620, 0)
	chat_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	chat_label.add_theme_color_override("font_outline_color", Color.BLACK)
	chat_label.add_theme_constant_override("outline_size", 8)
	chat_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud_root.add_child(chat_label)

	chat_row = HBoxContainer.new()
	chat_row.position = Vector2(16, 16)
	chat_row.visible = false
	hud_root.add_child(chat_row)
	chat_edit = _mk_edit("Type a message")
	chat_edit.custom_minimum_size = Vector2(520, 64)
	chat_edit.text_submitted.connect(func(_t: String) -> void: _on_send())
	chat_row.add_child(chat_edit)
	var send_btn := _mk_button("Send", Vector2(110, 64))
	send_btn.pressed.connect(_on_send)
	chat_row.add_child(send_btn)
	ui_blockers.append(chat_row)

	var tr := HBoxContainer.new()
	tr.anchor_left = 1.0
	tr.anchor_right = 1.0
	tr.anchor_top = 0.0
	tr.anchor_bottom = 0.0
	tr.offset_left = -12.0
	tr.offset_right = -12.0
	tr.offset_top = 12.0
	tr.offset_bottom = 12.0
	tr.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tr.add_theme_constant_override("separation", 8)
	hud_root.add_child(tr)
	clock_label = Label.new()
	clock_label.add_theme_color_override("font_outline_color", Color.BLACK)
	clock_label.add_theme_constant_override("outline_size", 8)
	tr.add_child(clock_label)
	var chat_btn := _mk_button("Chat")
	chat_btn.pressed.connect(func() -> void:
		chat_row.visible = not chat_row.visible
		if chat_row.visible:
			chat_edit.grab_focus())
	tr.add_child(chat_btn)
	emote_btn = _mk_button("Emote", Vector2(140, 64))
	emote_btn.pressed.connect(func() -> void:
		emote = (emote + 1) % EMOTE_NAMES.size()
		emote_btn.text = EMOTE_NAMES[emote])
	tr.add_child(emote_btn)
	var leave_btn := _mk_button("Leave")
	leave_btn.pressed.connect(func() -> void: _disconnect("You left the world"))
	tr.add_child(leave_btn)
	ui_blockers.append(tr)

	var tr2 := HBoxContainer.new()
	tr2.anchor_left = 1.0
	tr2.anchor_right = 1.0
	tr2.anchor_top = 0.0
	tr2.anchor_bottom = 0.0
	tr2.offset_left = -12.0
	tr2.offset_right = -12.0
	tr2.offset_top = 90.0
	tr2.offset_bottom = 90.0
	tr2.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tr2.add_theme_constant_override("separation", 8)
	hud_root.add_child(tr2)
	wardrobe_btn = _mk_button("Wardrobe", Vector2(170, 64))
	wardrobe_btn.visible = false
	wardrobe_btn.pressed.connect(func() -> void: _open_wardrobe(0))
	tr2.add_child(wardrobe_btn)
	dress_btn = _mk_button("Dress", Vector2(200, 64))
	dress_btn.visible = false
	dress_btn.pressed.connect(func() -> void:
		if near_peer != 0:
			_open_wardrobe(near_peer))
	tr2.add_child(dress_btn)
	ui_blockers.append(tr2)

	wardrobe_root = Control.new()
	wardrobe_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	wardrobe_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wardrobe_root.visible = false
	hud_root.add_child(wardrobe_root)
	var wcc := CenterContainer.new()
	wcc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	wcc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wardrobe_root.add_child(wcc)
	wardrobe_panel = PanelContainer.new()
	wcc.add_child(wardrobe_panel)
	var wmg := MarginContainer.new()
	for side2 in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		wmg.add_theme_constant_override(side2, 14)
	wardrobe_panel.add_child(wmg)
	var wvb := VBoxContainer.new()
	wvb.add_theme_constant_override("separation", 10)
	wmg.add_child(wvb)
	wardrobe_title = Label.new()
	wardrobe_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wvb.add_child(wardrobe_title)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	wvb.add_child(grid)
	for i in OUTFITS.size():
		var ob := _mk_button(str(OUTFITS[i]["name"]), Vector2(260, 70))
		ob.pressed.connect(_on_outfit_picked.bind(i))
		grid.add_child(ob)
	var wclose := _mk_button("Close", Vector2(0, 64))
	wclose.pressed.connect(func() -> void: wardrobe_root.visible = false)
	wvb.add_child(wclose)
	ui_blockers.append(wardrobe_panel)

	req_panel = PanelContainer.new()
	req_panel.anchor_left = 0.5
	req_panel.anchor_right = 0.5
	req_panel.anchor_top = 0.0
	req_panel.anchor_bottom = 0.0
	req_panel.offset_left = 0.0
	req_panel.offset_right = 0.0
	req_panel.offset_top = 170.0
	req_panel.offset_bottom = 170.0
	req_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var rvb := VBoxContainer.new()
	req_panel.add_child(rvb)
	req_label = Label.new()
	req_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	req_label.custom_minimum_size = Vector2(560, 0)
	rvb.add_child(req_label)
	var rrow := HBoxContainer.new()
	rvb.add_child(rrow)
	var yes_btn := _mk_button("Accept", Vector2(200, 64))
	yes_btn.pressed.connect(_on_req_answer.bind(true))
	rrow.add_child(yes_btn)
	var no_btn := _mk_button("Decline", Vector2(200, 64))
	no_btn.pressed.connect(_on_req_answer.bind(false))
	rrow.add_child(no_btn)
	req_panel.visible = false
	hud_root.add_child(req_panel)
	ui_blockers.append(req_panel)

	var jump_btn := _mk_button("Jump", Vector2(160, 160))
	jump_btn.anchor_left = 1.0
	jump_btn.anchor_right = 1.0
	jump_btn.anchor_top = 1.0
	jump_btn.anchor_bottom = 1.0
	jump_btn.offset_left = -24.0
	jump_btn.offset_right = -24.0
	jump_btn.offset_top = -24.0
	jump_btn.offset_bottom = -24.0
	jump_btn.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	jump_btn.grow_vertical = Control.GROW_DIRECTION_BEGIN
	jump_btn.button_down.connect(func() -> void: jump_requested = true)
	hud_root.add_child(jump_btn)
	ui_blockers.append(jump_btn)

	stick_base = _circle(160.0, Color(1, 1, 1, 0.18))
	stick_knob = _circle(70.0, Color(1, 1, 1, 0.45))
	stick_base.visible = false
	stick_knob.visible = false
	hud_root.add_child(stick_base)
	hud_root.add_child(stick_knob)

	hud_root.visible = false


func _show_menu(msg: String) -> void:
	menu_root.visible = true
	hud_root.visible = false
	join_btn.disabled = false
	status_label.text = msg
	spring.spring_length = 16.0
	spring.collision_mask = 0


func _over_ui(pos: Vector2) -> bool:
	for c in ui_blockers:
		if c.is_visible_in_tree() and c.get_global_rect().has_point(pos):
			return true
	return false


func _add_chat(who: String, text: String) -> void:
	chat_lines.append(who + ": " + text if who != "" else text)
	while chat_lines.size() > 6:
		chat_lines.remove_at(0)
	chat_label.text = "\n".join(chat_lines)


func _on_send() -> void:
	var txt := chat_edit.text.strip_edges()
	if txt != "":
		_send({"t": "chat", "text": txt})
	chat_edit.text = ""
	chat_row.visible = false


# ============================================================ CONFIG

func _load_config() -> void:
	var cf := ConfigFile.new()
	if cf.load("user://settings.cfg") == OK:
		server_edit.text = str(cf.get_value("net", "server", ""))
		room_edit.text = str(cf.get_value("net", "room", ""))
		name_edit.text = str(cf.get_value("net", "name", ""))
		my_gender = "f" if str(cf.get_value("me", "gender", "m")) == "f" else "m"
		female_btn.button_pressed = my_gender == "f"
		male_btn.button_pressed = my_gender != "f"
		my_outfit = clampi(int(cf.get_value("me", "outfit", 0)), 0, OUTFITS.size() - 1)


func _save_config() -> void:
	var cf := ConfigFile.new()
	cf.set_value("net", "server", server_edit.text.strip_edges())
	cf.set_value("net", "room", room_edit.text.strip_edges())
	cf.set_value("net", "name", name_edit.text.strip_edges())
	cf.set_value("me", "gender", my_gender)
	cf.set_value("me", "outfit", my_outfit)
	cf.save("user://settings.cfg")


# ============================================================ NETWORK

func _on_join_pressed() -> void:
	var url := server_edit.text.strip_edges()
	var room := room_edit.text.strip_edges().to_lower()
	var nm := name_edit.text.strip_edges()
	if url == "" or room == "" or nm == "":
		status_label.text = "Please fill in all three fields."
		return
	url = url.replace("https://", "wss://").replace("http://", "ws://")
	if not (url.begins_with("wss://") or url.begins_with("ws://")):
		url = "wss://" + url
	my_gender = "f" if female_btn.button_pressed else "m"
	_save_config()
	room_code = room
	my_name = nm
	ws = WebSocketPeer.new()
	var err := ws.connect_to_url(url)
	if err != OK:
		ws = null
		status_label.text = "That server address doesn't look right."
		return
	join_sent = false
	notice = ""
	connect_started = Time.get_ticks_msec() / 1000.0
	join_btn.disabled = true
	status_label.text = "Connecting... a free server can take up to a minute to wake up."


func _disconnect(msg: String) -> void:
	if ws != null:
		ws.close()
	ws = null
	for id in peers.keys():
		(peers[id]["node"] as Node).queue_free()
	peers.clear()
	in_world = false
	move_touch = -1
	look_touch = -1
	move_vec = Vector2.ZERO
	chat_lines.clear()
	chat_label.text = ""
	wardrobe_root.visible = false
	req_panel.visible = false
	pending_req = {}
	player.position = SPAWN
	player.velocity = Vector3.ZERO
	_show_menu(msg)


func _send(d: Dictionary) -> void:
	if ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		ws.send_text(JSON.stringify(d))


func _poll_net() -> void:
	if ws == null:
		return
	ws.poll()
	var st := ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if not join_sent:
			join_sent = true
			_send({"t": "join", "room": room_code, "name": my_name, "gender": my_gender, "outfit": my_outfit})
		while ws != null and ws.get_available_packet_count() > 0:
			var txt := ws.get_packet().get_string_from_utf8()
			var m = JSON.parse_string(txt)
			if typeof(m) == TYPE_DICTIONARY:
				_handle(m)
	elif st == WebSocketPeer.STATE_CLOSED:
		var why := notice if notice != "" else "Disconnected from server."
		notice = ""
		_disconnect(why)
	elif st == WebSocketPeer.STATE_CONNECTING:
		if Time.get_ticks_msec() / 1000.0 - connect_started > 90.0:
			_disconnect("Could not reach the server (timeout).")


func _handle(m: Dictionary) -> void:
	var kind := str(m.get("t", ""))
	if kind == "welcome":
		my_id = int(m["id"])
		my_color = Color(str(m["color"]))
		_set_my_avatar()
		for p in m["players"]:
			_add_peer(int(p["id"]), str(p["name"]), Color(str(p["color"])), str(p.get("gender", "m")), int(p.get("outfit", 0)), false)
		_enter_world()
		_send({"t": "outfit", "o": my_outfit})
	elif kind == "join":
		_add_peer(int(m["id"]), str(m["name"]), Color(str(m["color"])), str(m.get("gender", "m")), int(m.get("outfit", 0)), true)
	elif kind == "leave":
		var id := int(m["id"])
		if peers.has(id):
			_add_chat("", str(peers[id]["name"]) + " left")
			(peers[id]["node"] as Node).queue_free()
			peers.erase(id)
	elif kind == "state":
		var id2 := int(m["id"])
		if peers.has(id2):
			var pp: Array = m["p"]
			peers[id2]["tpos"] = Vector3(float(pp[0]), float(pp[1]), float(pp[2]))
			peers[id2]["trot"] = float(m["r"])
			peers[id2]["emote"] = int(m["e"])
	elif kind == "outfit":
		var oid := int(m["id"])
		if peers.has(oid):
			peers[oid]["outfit"] = clampi(int(m["o"]), 0, OUTFITS.size() - 1)
			_rebuild_peer(oid)
	elif kind == "dress_req":
		var fid := int(m["from"])
		if peers.has(fid):
			var oi := clampi(int(m["o"]), 0, OUTFITS.size() - 1)
			pending_req = {"from": fid, "o": oi}
			req_label.text = "%s wants you to wear: %s" % [str(peers[fid]["name"]), str(OUTFITS[oi]["name"])]
			req_panel.visible = true
	elif kind == "dress_reply":
		var rid := int(m["from"])
		if peers.has(rid):
			var verb := "accepted" if bool(m["ok"]) else "declined"
			_add_chat("", str(peers[rid]["name"]) + " " + verb + " the outfit change")
	elif kind == "chat":
		_add_chat(str(m["name"]), str(m["text"]))
	elif kind == "error":
		notice = str(m.get("msg", "Error"))


func _add_peer(id: int, nm: String, col: Color, gender: String, outfit: int, announce: bool) -> void:
	if peers.has(id):
		return
	var oi := clampi(outfit, 0, OUTFITS.size() - 1)
	var node := _make_avatar(nm, gender, oi, col)
	node.position = SPAWN
	add_child(node)
	peers[id] = {"node": node, "tpos": SPAWN, "trot": 0.0, "emote": 0, "name": nm, "gender": gender, "outfit": oi, "color": col}
	if announce:
		_add_chat("", nm + " joined")


func _rebuild_peer(id: int) -> void:
	var pr: Dictionary = peers[id]
	var old := pr["node"] as Node3D
	var nn := _make_avatar(str(pr["name"]), str(pr["gender"]), int(pr["outfit"]), pr["color"])
	nn.position = old.position
	nn.rotation = old.rotation
	add_child(nn)
	old.queue_free()
	pr["node"] = nn


func _set_my_avatar() -> void:
	var old_rot := avatar.rotation.y
	avatar.queue_free()
	avatar = _make_avatar(my_name, my_gender, my_outfit, my_color)
	avatar.rotation.y = old_rot
	player.add_child(avatar)


func _open_wardrobe(target: int) -> void:
	wardrobe_target = target
	if target == 0:
		wardrobe_title.text = "Wardrobe"
	elif peers.has(target):
		wardrobe_title.text = "Choose an outfit for " + str(peers[target]["name"])
	else:
		return
	wardrobe_root.visible = true


func _on_outfit_picked(idx: int) -> void:
	wardrobe_root.visible = false
	if wardrobe_target == 0:
		my_outfit = idx
		_set_my_avatar()
		_send({"t": "outfit", "o": idx})
		_save_config()
	elif peers.has(wardrobe_target):
		_send({"t": "dress_req", "to": wardrobe_target, "o": idx})
		_add_chat("", "Request sent to " + str(peers[wardrobe_target]["name"]))


func _on_req_answer(ok: bool) -> void:
	req_panel.visible = false
	if pending_req.is_empty():
		return
	var fid: int = pending_req["from"]
	if ok:
		my_outfit = pending_req["o"]
		_set_my_avatar()
		_send({"t": "outfit", "o": my_outfit})
		_save_config()
	_send({"t": "dress_reply", "to": fid, "ok": ok})
	pending_req = {}


func _enter_world() -> void:
	in_world = true
	menu_root.visible = false
	hud_root.visible = true
	chat_row.visible = false
	emote = 0
	emote_btn.text = EMOTE_NAMES[0]
	last_emote = -1
	idle_timer = 1.0
	player.position = SPAWN
	spring.spring_length = 5.0
	spring.collision_mask = 1
	_add_chat("", "Connected. Room: " + room_code)


func _send_state(delta: float) -> void:
	send_timer += delta
	if send_timer < SEND_INTERVAL:
		return
	send_timer = 0.0
	idle_timer += SEND_INTERVAL
	var p := player.position
	var r := avatar.rotation.y
	if p.distance_to(last_pos) > 0.01 or absf(r - last_rot) > 0.02 or emote != last_emote or idle_timer >= 1.0:
		idle_timer = 0.0
		last_pos = p
		last_rot = r
		last_emote = emote
		_send({
			"t": "state",
			"p": [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)],
			"r": snappedf(r, 0.01),
			"e": emote,
		})


# ============================================================ INPUT / LOOP

func _input(e: InputEvent) -> void:
	if not in_world:
		return
	if e is InputEventScreenTouch:
		if e.pressed:
			if _over_ui(e.position):
				return
			var half := get_viewport().get_visible_rect().size.x * 0.5
			if e.position.x < half and move_touch == -1:
				move_touch = e.index
				move_origin = e.position
				move_vec = Vector2.ZERO
			elif e.position.x >= half and look_touch == -1:
				look_touch = e.index
		else:
			if e.index == move_touch:
				move_touch = -1
				move_vec = Vector2.ZERO
			elif e.index == look_touch:
				look_touch = -1
	elif e is InputEventScreenDrag:
		if e.index == move_touch:
			move_vec = ((e.position - move_origin) / 80.0).limit_length(1.0)
		elif e.index == look_touch:
			yaw -= e.relative.x * 0.005
			pitch = clampf(pitch - e.relative.y * 0.005, -1.2, 0.5)


func _physics_process(delta: float) -> void:
	if not in_world:
		return
	var dir := Vector3(move_vec.x, 0, move_vec.y).rotated(Vector3.UP, yaw)
	var moving := dir.length() > 0.1
	player.velocity.x = dir.x * SPEED
	player.velocity.z = dir.z * SPEED
	if player.is_on_floor():
		player.velocity.y = 0.0
		if jump_requested:
			player.velocity.y = JUMP_SPEED
	else:
		player.velocity.y -= GRAVITY * delta
	jump_requested = false
	player.move_and_slide()
	if moving:
		avatar.rotation.y = lerp_angle(avatar.rotation.y, atan2(-dir.x, -dir.z), 10.0 * delta)
		if emote != 0:
			emote = 0
			emote_btn.text = EMOTE_NAMES[0]
	if player.position.y < -20.0:
		player.position = SPAWN
		player.velocity = Vector3.ZERO


func _process(delta: float) -> void:
	t_anim += delta
	_poll_net()
	_update_day_night()
	if not in_world:
		# slow orbit around the house behind the menu
		yaw += delta * 0.15
		cam_pivot.position = Vector3(0, 2.0, 0)
		cam_pivot.rotation = Vector3(-0.45, yaw, 0)
		return
	cam_pivot.global_position = player.global_position + Vector3(0, 1.6, 0)
	cam_pivot.rotation = Vector3(pitch, yaw, 0)
	var moving := Vector2(player.velocity.x, player.velocity.z).length() > 0.5
	_animate(avatar, moving, emote)
	for id in peers.keys():
		var pr: Dictionary = peers[id]
		var node := pr["node"] as Node3D
		var tp: Vector3 = pr["tpos"]
		var w := clampf(12.0 * delta, 0.0, 1.0)
		var was := node.position
		node.position = node.position.lerp(tp, w)
		node.rotation.y = lerp_angle(node.rotation.y, float(pr["trot"]), clampf(10.0 * delta, 0.0, 1.0))
		_animate(node, was.distance_to(tp) > 0.08, int(pr["emote"]))
	near_peer = 0
	var best := 3.0
	for pid in peers.keys():
		var pn := peers[pid]["node"] as Node3D
		var dd := pn.position.distance_to(player.position)
		if dd < best:
			best = dd
			near_peer = pid
	dress_btn.visible = near_peer != 0
	if near_peer != 0:
		dress_btn.text = "Dress " + str(peers[near_peer]["name"])
	wardrobe_btn.visible = player.position.distance_to(WARDROBE_POS) < 3.5
	_send_state(delta)
	stick_base.visible = move_touch != -1
	stick_knob.visible = stick_base.visible
	if stick_base.visible:
		stick_base.position = move_origin - Vector2(80, 80)
		stick_knob.position = move_origin + move_vec * 80.0 - Vector2(35, 35)
