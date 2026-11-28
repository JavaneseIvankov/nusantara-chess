class_name GameHUD
extends Control

signal camera_reset_requested
signal auto_flip_toggled(enabled: bool)
signal camera_top_view_requested
signal restart_requested
signal forfeit_requested
signal menu_requested
signal retry_requested
signal draw_accepted
signal promotion_piece_selected(chosen_type: ChessPiece.PieceType)
signal layout_changed(compact: bool)

const MINIATURES := preload("res://scripts/pieces/nusantara_miniatures.gd")
const REPLAY := preload("res://scripts/ui/capture_replay.gd")
const DUEL := preload("res://assets/ui/art/duel.png")
const WARRIOR := preload("res://assets/ui/art/prajurit.png")
const PIECE_NAMES := ["Pion", "Benteng", "Kuda", "Gajah", "Ratu", "Raja"]
const PIECE_ICONS := ["♟", "♜", "♞", "♝", "♛", "♚"]
const PIECE_VALUES := [1, 5, 3, 3, 9, 0]

var _top_left: VBoxContainer
var _status: PanelContainer
var _captures_strip: PanelContainer
var _top_right: HBoxContainer
var _info: PanelContainer
var _camera_popover: PanelContainer
var _replay_host: MarginContainer
var _replay: PanelContainer

var _menu_btn: Button
var _notes_btn: Button
var _camera_btn: Button
var _auto_flip: Button

var _turn_text: Label
var _status_art: TextureRect
var _role: Label
var _check: Label
var _clock_row: HBoxContainer
var _clock_panels: Array[PanelContainer] = []
var _clock_labels: Array[Label] = []
var _context_text := ""
var _history: RichTextLabel
var _captures: Array[HBoxContainer] = []
var _adv_labels: Array[Label] = []
var _captured := [[], []]
var _icons: Array[Texture2D] = []

var _modal: ColorRect
var _modal_body: VBoxContainer
var _modal_buttons: HFlowContainer
var _control_buttons: Array[Control] = []
var _previous_focus: Control

var _solo := false
var _human_faction := 0
var _current_turn := 0
var _auto := true
var _clock_enabled := false
var _compact := false
var _details_open := false
var _camera_open := false
var _match_ended := false
var _in_check := false
var _moves := PackedStringArray()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in PIECE_NAMES.size():
		var path := "res://assets/ui/art/piece-%d.png" % i
		_icons.append(load(path) as Texture2D if ResourceLoader.exists(path) else null)
	_build_top_left()
	_build_top_right()
	_build_info()
	_build_camera_popover()
	_build_replay()
	_build_modal()
	resized.connect(_fit)
	get_window().size_changed.connect(_fit)
	_top_left.resized.connect(_place_replay)
	_info.resized.connect(_place_replay)
	_camera_popover.resized.connect(_place_replay)
	_fit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if _modal.visible:
			return
		if _camera_open or _details_open:
			_camera_open = false
			_details_open = false
			_fit()
		else:
			_open_match_menu()
		get_viewport().set_input_as_handled()


func configure(solo: bool, human_faction: int, difficulty: int, time_control: int = 0) -> void:
	_close_modal(false)
	_solo = solo
	_human_faction = human_faction
	_auto = not solo
	_match_ended = false
	_in_check = false
	_details_open = false
	_camera_open = false
	_auto_flip.visible = not solo
	_auto_flip.text = "Kamera otomatis: aktif"
	var tc: Dictionary = TakhtaTheme.TIME_CONTROLS[time_control]
	_clock_enabled = tc.base_sec > 0
	_clock_row.visible = _clock_enabled
	var mode_text := "Lawan Bot · %s" % StockfishClient.PRESETS[difficulty].label if solo else "Dua Pemain Lokal"
	_context_text = "%s · %s" % [mode_text, tc.label] if _clock_enabled else mode_text
	if _clock_enabled:
		update_clocks(float(tc.base_sec), float(tc.base_sec), ChessPiece.Faction.GOLD)
	_role.hide()
	_check.hide()
	_moves.clear()
	_history.clear()
	_captured = [[], []]
	for faction in range(2):
		_refresh_captures(faction)
	_update_captures_visibility()
	_replay.reset()
	update_turn(ChessPiece.Faction.GOLD)
	_fit()


func update_turn(faction: ChessPiece.Faction, thinking: bool = false) -> void:
	_current_turn = faction
	_status_art.texture = TakhtaTheme.faction_art(faction)
	var name_text := TakhtaTheme.faction_name(faction)
	_turn_text.text = "Giliran %s" % name_text
	if _solo:
		if faction == _human_faction:
			_turn_text.text = "%s · Giliran Anda" % name_text
		elif thinking:
			_turn_text.text = "%s · Bot berpikir" % name_text
		else:
			_turn_text.text = "%s · Giliran bot" % name_text
	_turn_text.add_theme_color_override("font_color", TakhtaTheme.faction_color(faction))
	_refresh_status_border()
	_top_left.reset_size()


func update_clocks(gold_sec: float, obsidian_sec: float, active_faction: int) -> void:
	if not _clock_enabled:
		return
	var times := [gold_sec, obsidian_sec]
	for f in range(2):
		var seconds: float = maxf(0.0, times[f])
		_clock_labels[f].text = _format_clock(seconds)
		var border := TakhtaTheme.EDGE
		var color := TakhtaTheme.MUTED
		if seconds > 0.0 and seconds < 15.0:
			color = TakhtaTheme.ALERT
			border = TakhtaTheme.ALERT
		elif f == active_faction:
			color = TakhtaTheme.faction_color(f)
			border = color
		_clock_labels[f].add_theme_color_override("font_color", color)
		_clock_panels[f].add_theme_stylebox_override("panel", TakhtaTheme.panel(Color("#121415d9"), border, 7, 2))
	_top_left.reset_size()


func _format_clock(seconds: float) -> String:
	if seconds < 10.0 and seconds > 0.0:
		return "%.1f dtk" % seconds
	var total := ceili(seconds) if seconds > 0.0 else 0
	return "%02d:%02d" % [total / 60, total % 60]


func set_check_warning(in_check: bool) -> void:
	_in_check = in_check
	_check.visible = in_check
	_refresh_status_border()
	_top_left.reset_size()


func show_selected_role(role: int) -> void:
	_role.visible = role >= 0
	if role >= 0:
		var title: String = MINIATURES.SHORT_TITLES[role]
		_role.text = PIECE_NAMES[role] if title == PIECE_NAMES[role] else "%s · %s" % [PIECE_NAMES[role], title]
	_top_left.reset_size()


func add_captured_piece(faction: ChessPiece.Faction, captured_type: ChessPiece.PieceType) -> void:
	_captured[faction].append(captured_type)
	_refresh_captures(faction)
	_refresh_material_advantage()
	_update_captures_visibility()


func _refresh_captures(faction: int) -> void:
	var row := _captures[faction]
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	if _captured[faction].is_empty():
		row.add_child(TakhtaTheme.label("—", 14, TakhtaTheme.MUTED))
		return
	for i in range(5):
		var count: int = _captured[faction].count(i)
		if count > 0:
			var token := HBoxContainer.new()
			token.mouse_filter = Control.MOUSE_FILTER_IGNORE
			token.add_theme_constant_override("separation", 1)
			row.add_child(token)
			if _icons[i]:
				token.add_child(TakhtaTheme.picture(_icons[i], Vector2(15, 19)))
			else:
				token.add_child(TakhtaTheme.label(PIECE_ICONS[i], 14, TakhtaTheme.faction_color(1 - faction)))
			if count > 1:
				token.add_child(TakhtaTheme.label(str(count), 13, TakhtaTheme.IVORY))


func _refresh_material_advantage() -> void:
	var scores := [0, 0]
	for f in range(2):
		for p in _captured[f]:
			scores[f] += PIECE_VALUES[p]
	var diff: int = scores[0] - scores[1]
	_adv_labels[0].visible = diff > 0
	_adv_labels[0].text = "+%d" % diff
	_adv_labels[1].visible = diff < 0
	_adv_labels[1].text = "+%d" % (-diff)


func _update_captures_visibility() -> void:
	_captures_strip.visible = not _captured[0].is_empty() or not _captured[1].is_empty()
	_top_left.reset_size()


func add_move_record(faction: ChessPiece.Faction, notation: String) -> void:
	if faction == ChessPiece.Faction.GOLD:
		_moves.append("[color=#e3bb72]%d.  %s[/color]" % [_moves.size() + 1, notation])
	elif not _moves.is_empty():
		_moves[_moves.size() - 1] += "    [color=#afc5d6]%s[/color]" % notation
	_history.text = "\n".join(_moves)


func show_capture_replay(attacker: ChessPiece.PieceType, defender: ChessPiece.PieceType, faction: ChessPiece.Faction) -> void:
	_replay.play(attacker, defender, faction)


func show_promotion_choices() -> void:
	_open_modal("Promosi Pion", "Pilih bidak pengganti.", WARRIOR)
	var items: Array[Control] = []
	for role in [ChessPiece.PieceType.QUEEN, ChessPiece.PieceType.ROOK, ChessPiece.PieceType.BISHOP, ChessPiece.PieceType.KNIGHT]:
		var chosen: ChessPiece.PieceType = role
		var button := _action(PIECE_NAMES[role], func():
			_close_modal()
			promotion_piece_selected.emit(chosen)
		)
		button.icon = _icons[role]
		button.add_theme_constant_override("icon_max_width", 26)
		items.append(button)
	_focus_modal(items)


func show_result(winner: int, reason: String) -> void:
	_match_ended = true
	var title := "Laga Berakhir Seri" if winner == ChessBoard.DRAW else "%s Menang" % TakhtaTheme.faction_name(winner)
	var art := DUEL if winner == ChessBoard.DRAW else TakhtaTheme.faction_art(winner)
	_open_modal(title, reason, art)
	_focus_modal([
		_action("Ulangi Laga", func(): restart_requested.emit(), true),
		_action("Kembali ke Menu", func(): menu_requested.emit()),
	])


func show_bot_error(message: String) -> void:
	_open_modal("Bot Tidak Merespons", message)
	_focus_modal([
		_action("Coba Lagi", _retry, true),
		_action("Kembali ke Menu", func(): menu_requested.emit()),
	])


func _retry() -> void:
	_close_modal()
	retry_requested.emit()


func _refresh_status_border() -> void:
	var border := TakhtaTheme.ALERT if _in_check else TakhtaTheme.faction_color(_current_turn)
	_status.add_theme_stylebox_override("panel", TakhtaTheme.panel(Color("#1d1f1ee6"), border, 10, 6))


func _build_top_left() -> void:
	_top_left = VBoxContainer.new()
	_top_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_left.add_theme_constant_override("separation", 6)
	add_child(_top_left)

	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_theme_constant_override("separation", 6)
	_top_left.add_child(top_row)

	_menu_btn = TakhtaTheme.button("Menu", _open_match_menu)
	_menu_btn.add_theme_font_size_override("font_size", 16)
	top_row.add_child(_menu_btn)
	_control_buttons.append(_menu_btn)

	_status = PanelContainer.new()
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_child(_status)

	var pill_row := HBoxContainer.new()
	pill_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill_row.add_theme_constant_override("separation", 8)
	_status.add_child(pill_row)

	_status_art = TakhtaTheme.picture(TakhtaTheme.GOLD_ART, Vector2(28, 30))
	pill_row.add_child(_status_art)

	_turn_text = TakhtaTheme.label("", 19, TakhtaTheme.GOLD, true)
	pill_row.add_child(_turn_text)

	_check = TakhtaTheme.label("SKAK", 14, TakhtaTheme.ALERT, true)
	_check.hide()
	pill_row.add_child(_check)

	_role = TakhtaTheme.label("", 14, TakhtaTheme.MUTED)
	_role.hide()
	pill_row.add_child(_role)

	_clock_row = HBoxContainer.new()
	_clock_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clock_row.add_theme_constant_override("separation", 5)
	_clock_row.hide()
	pill_row.add_child(_clock_row)
	for f in range(2):
		var clock_panel := PanelContainer.new()
		clock_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		clock_panel.add_theme_stylebox_override("panel", TakhtaTheme.panel(Color("#121415d9"), TakhtaTheme.EDGE, 7, 2))
		var clock_label := TakhtaTheme.label("00:00", 15, TakhtaTheme.MUTED)
		clock_panel.add_child(clock_label)
		_clock_row.add_child(clock_panel)
		_clock_panels.append(clock_panel)
		_clock_labels.append(clock_label)

	_captures_strip = PanelContainer.new()
	_captures_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_captures_strip.add_theme_stylebox_override("panel", TakhtaTheme.panel(Color("#151717cc"), TakhtaTheme.EDGE, 10, 5))
	_captures_strip.hide()
	_top_left.add_child(_captures_strip)

	var cap_list := VBoxContainer.new()
	cap_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_list.add_theme_constant_override("separation", 2)
	_captures_strip.add_child(cap_list)

	for faction in range(2):
		var line := HBoxContainer.new()
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_theme_constant_override("separation", 6)
		cap_list.add_child(line)
		var caption := TakhtaTheme.label(TakhtaTheme.faction_name(faction), 14, TakhtaTheme.faction_color(faction))
		caption.custom_minimum_size.x = 64
		line.add_child(caption)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 3)
		line.add_child(row)
		_captures.append(row)
		var adv := TakhtaTheme.label("", 13, TakhtaTheme.GOLD, true)
		adv.hide()
		line.add_child(adv)
		_adv_labels.append(adv)


func _build_top_right() -> void:
	_top_right = HBoxContainer.new()
	_top_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_right.add_theme_constant_override("separation", 6)
	add_child(_top_right)

	_notes_btn = TakhtaTheme.button("Catatan", func():
		_details_open = not _details_open
		if _details_open:
			_camera_open = false
		_fit()
	)
	_notes_btn.add_theme_font_size_override("font_size", 16)
	_top_right.add_child(_notes_btn)
	_control_buttons.append(_notes_btn)

	_camera_btn = TakhtaTheme.button("Kamera", func():
		_camera_open = not _camera_open
		if _camera_open:
			_details_open = false
		_fit()
	)
	_camera_btn.add_theme_font_size_override("font_size", 16)
	_top_right.add_child(_camera_btn)
	_control_buttons.append(_camera_btn)


func _build_info() -> void:
	_info = PanelContainer.new()
	add_child(_info)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	_info.add_child(list)
	list.add_child(TakhtaTheme.label("Riwayat Langkah", 18, TakhtaTheme.IVORY, true))
	_history = RichTextLabel.new()
	_history.bbcode_enabled = true
	_history.scroll_following = true
	_history.custom_minimum_size.y = 148
	_history.add_theme_font_size_override("normal_font_size", 16)
	list.add_child(_history)


func _build_camera_popover() -> void:
	_camera_popover = PanelContainer.new()
	add_child(_camera_popover)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	_camera_popover.add_child(list)
	list.add_child(TakhtaTheme.label("Kamera", 17, TakhtaTheme.IVORY, true))
	var top_view := _popover_button("Sudut Atas", func(): camera_top_view_requested.emit())
	list.add_child(top_view)
	var reset_cam := _popover_button("Reset Kamera", func(): camera_reset_requested.emit())
	list.add_child(reset_cam)
	_auto_flip = _popover_button("Kamera otomatis: aktif", func():
		_auto = not _auto
		_auto_flip.text = "Kamera otomatis: aktif" if _auto else "Kamera otomatis: mati"
		auto_flip_toggled.emit(_auto)
	)
	list.add_child(_auto_flip)


func _popover_button(title: String, callback: Callable) -> Button:
	var button := TakhtaTheme.button(title, callback)
	button.add_theme_font_size_override("font_size", 16)
	_control_buttons.append(button)
	return button


func _build_replay() -> void:
	_replay_host = MarginContainer.new()
	_replay_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_replay_host)
	_replay = REPLAY.new()
	_replay_host.add_child(_replay)


func _build_modal() -> void:
	_modal = ColorRect.new()
	_modal.color = Color("#101213db")
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_modal)
	_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_modal.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 390
	center.add_child(panel)
	panel.add_theme_stylebox_override("panel", TakhtaTheme.panel(TakhtaTheme.SURFACE, TakhtaTheme.BRASS, 24))
	_modal_body = VBoxContainer.new()
	_modal_body.add_theme_constant_override("separation", 12)
	panel.add_child(_modal_body)
	_modal.hide()


func _open_modal(title: String, message: String, art: Texture2D = null) -> void:
	if not _modal.visible:
		_previous_focus = get_viewport().gui_get_focus_owner()
	for control in _control_buttons:
		control.focus_mode = Control.FOCUS_NONE
	for child in _modal_body.get_children():
		_modal_body.remove_child(child)
		child.queue_free()
	if art:
		_modal_body.add_child(TakhtaTheme.picture(art, Vector2(90, 80)))
	var headline := TakhtaTheme.label(title, 34, TakhtaTheme.IVORY, true)
	headline.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_modal_body.add_child(headline)
	var detail := TakhtaTheme.label(message, 19, TakhtaTheme.MUTED)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_modal_body.add_child(detail)
	_modal_buttons = HFlowContainer.new()
	_modal_buttons.alignment = FlowContainer.ALIGNMENT_CENTER
	_modal_buttons.add_theme_constant_override("h_separation", 8)
	_modal_buttons.add_theme_constant_override("v_separation", 8)
	_modal_body.add_child(_modal_buttons)
	_modal.show()


func _focus_modal(buttons: Array[Control]) -> void:
	TakhtaTheme.link_focus(buttons)
	buttons[0].grab_focus()


func _action(title: String, callback: Callable, primary: bool = false) -> Button:
	var button := TakhtaTheme.button(title, callback, primary)
	_modal_buttons.add_child(button)
	return button


func _close_modal(restore_focus: bool = true) -> void:
	_modal.hide()
	for control in _control_buttons:
		control.focus_mode = Control.FOCUS_ALL
	if restore_focus and is_instance_valid(_previous_focus) and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	_previous_focus = null


func _open_match_menu() -> void:
	_camera_open = false
	_details_open = false
	_fit()
	_open_modal("Menu Laga", _context_text)
	var buttons: Array[Control] = [_action("Lanjut Bermain", _close_modal, true)]
	if not _solo and not _match_ended:
		buttons.append(_action("Tawar Seri", _confirm_draw_offer))
	buttons.append(_action("Ulangi Laga", _confirm_restart))
	if not _match_ended:
		buttons.append(_action("Menyerah", _confirm_forfeit))
	buttons.append(_action("Kembali ke Menu", _confirm_menu))
	_focus_modal(buttons)


func _confirm_draw_offer() -> void:
	var offerer := TakhtaTheme.faction_name(_current_turn)
	var responder := TakhtaTheme.faction_name(1 - _current_turn)
	_open_modal("Tawaran Seri", "%s menawarkan seri. Apakah %s menerima?" % [offerer, responder])
	_focus_modal([
		_action("Terima Seri", _accept_draw_offer, true),
		_action("Tolak", _close_modal),
	])


func _accept_draw_offer() -> void:
	_close_modal()
	draw_accepted.emit()


func _confirm_forfeit() -> void:
	_open_modal("Menyerah?", "Lawan akan memenangkan laga ini.")
	_focus_modal([
		_action("Lanjut Bermain", _close_modal, true),
		_action("Menyerah", func(): forfeit_requested.emit()),
	])


func _confirm_restart() -> void:
	_open_modal("Ulangi Laga?", "Posisi sekarang akan dikosongkan.")
	_focus_modal([
		_action("Lanjut Bermain", _close_modal, true),
		_action("Ulangi", func(): restart_requested.emit()),
	])


func _confirm_menu() -> void:
	_open_modal("Kembali ke Menu?", "Laga sekarang akan berakhir.")
	_focus_modal([
		_action("Lanjut Bermain", _close_modal, true),
		_action("Kembali ke Menu", func(): menu_requested.emit()),
	])


func is_compact_layout() -> bool:
	return _compact


func _fit() -> void:
	var window := get_window().size
	var compact := window.x / maxf(1.0, window.y) < 1.53 or window.x < 1000
	if _compact != compact:
		_compact = compact
		layout_changed.emit(compact)

	_top_left.position = Vector2(18, 16)
	_top_left.reset_size()

	_info.visible = _details_open
	_info.position = Vector2(size.x - 252, 68)
	_info.size.x = 234
	_apply_toggle_style(_notes_btn, _details_open)

	_camera_popover.visible = _camera_open
	_camera_popover.size = _camera_popover.get_combined_minimum_size()
	_camera_popover.size.x = maxf(_camera_popover.size.x, 222)
	_camera_popover.position = Vector2(size.x - _camera_popover.size.x - 18, 68)
	_apply_toggle_style(_camera_btn, _camera_open)

	var right_size := _top_right.get_combined_minimum_size()
	_top_right.size = right_size
	_top_right.position = Vector2(size.x - right_size.x - 18, 16)

	_place_replay()


func _apply_toggle_style(button: Button, active: bool) -> void:
	if active:
		button.add_theme_stylebox_override("normal", TakhtaTheme.panel(Color("#343632"), TakhtaTheme.BRASS, 10, 5))
	else:
		button.remove_theme_stylebox_override("normal")


func _place_replay() -> void:
	if _replay_host == null or _top_right == null:
		return
	var replay_height := maxf(_replay.size.y, _replay.get_combined_minimum_size().y)
	var right_y := 68.0
	if _info.visible:
		right_y = _info.position.y + maxf(_info.size.y, _info.get_combined_minimum_size().y) + 12.0
	elif _camera_popover.visible:
		right_y = _camera_popover.position.y + maxf(_camera_popover.size.y, _camera_popover.get_combined_minimum_size().y) + 12.0

	if right_y + replay_height <= size.y - 16.0:
		_replay_host.position = Vector2(size.x - 252, right_y)
	else:
		var left_bottom := _top_left.position.y + maxf(_top_left.size.y, _top_left.get_combined_minimum_size().y)
		_replay_host.position = Vector2(18, left_bottom + 12.0)
	_replay_host.size.x = 234
