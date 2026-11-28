extends Node

const GAME := preload("res://main/main.tscn")
const G := ChessPiece.Faction.GOLD
const O := ChessPiece.Faction.OBSIDIAN
const PAWN := ChessPiece.PieceType.PAWN
const QUEEN := ChessPiece.PieceType.QUEEN
const SIZES: Array[Vector2i] = [Vector2i(960, 540), Vector2i(1024, 768), Vector2i(1920, 1080)]

var _game: Node
var _preview: Window
var _target := ""
var _shots := 0
var _failures := 0

func _ready() -> void:
	_target = OS.get_environment("NUSANTARA_SCREENSHOTS")
	if _target.is_empty():
		printerr("Set NUSANTARA_SCREENSHOTS to an existing output folder.")
		get_tree().quit(1)
		return
	_preview = get_window()
	_preview.title = "Nusantara UI QA"
	_game = GAME.instantiate()
	add_child(_game)
	for size in SIZES:
		var suffix := "%dx%d" % [size.x, size.y]
		await _resize(size)
		await _phase_menu(suffix)
		await _phase_bot_match(suffix)
		await _phase_local_match(suffix)
	await _phase_bot_error("bot-error")
	print("Visual smoke finished: %d screenshots, %d failed assertions." % [_shots, _failures])
	get_tree().quit(1 if _failures else 0)

# --- assertions -------------------------------------------------------------

func _expect(condition: bool, message: String) -> bool:
	if not condition:
		_failures += 1
		printerr("FAIL: ", message)
	return condition

func _require(condition: bool, message: String) -> bool:
	if not condition:
		printerr("FAIL (aborting): ", message)
		get_tree().quit(1)
	return condition

func _fits(control: Control, label: String) -> bool:
	var screen := Rect2(Vector2.ZERO, Vector2(_preview.size))
	return _require(control.is_visible_in_tree() and screen.encloses(control.get_global_rect()),
		"%s outside the viewport: %s in %s" % [label, control.get_global_rect(), screen])

func _check_hud_layout(stage: String, required: Array = []) -> void:
	var hud: GameHUD = _game.game_hud
	var panels: Array = [hud._top_left, hud._top_right]
	for extra in [hud._info, hud._camera_popover, hud._replay]:
		if extra.visible:
			panels.append(extra)
	for panel in required:
		_require(panel.visible, "%s: required panel is hidden" % stage)
		if panel.visible and panel not in panels:
			panels.append(panel)
	for panel in panels:
		_fits(panel, stage + " " + str(panel.name))
	for i in range(panels.size()):
		for j in range(i + 1, panels.size()):
			var a: Control = panels[i]
			var b: Control = panels[j]
			_require(not a.get_global_rect().intersects(b.get_global_rect()),
				"HUD overlap in %s: %s %s intersects %s %s" % [stage, a.name, a.get_global_rect(), b.name, b.get_global_rect()])

func _check_modal_layout(stage: String) -> void:
	var hud: GameHUD = _game.game_hud
	_require(hud._modal.visible, stage + ": modal is not visible")
	var screen := Rect2(Vector2.ZERO, Vector2(_preview.size))
	_require(screen.encloses(hud._modal.get_global_rect()), stage + ": backdrop outside viewport")
	var panel := hud._modal_body.get_parent() as Control
	_require(screen.encloses(panel.get_global_rect()), stage + ": panel outside viewport " + str(panel.get_global_rect()))
	_require(hud._modal_buttons.get_child_count() > 0, stage + ": modal has no actions")
	for button in hud._modal_buttons.get_children():
		_require(panel.get_global_rect().encloses(button.get_global_rect()),
			stage + ": action " + button.text + " outside the modal panel")

# --- input -----------------------------------------------------------------

func _push(event: InputEvent) -> void:
	_preview.push_input(event, true)

func _hover(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	_push(motion)

func _click(point: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	_hover(point)
	var mask := MOUSE_BUTTON_MASK_RIGHT if button == MOUSE_BUTTON_RIGHT else MOUSE_BUTTON_MASK_LEFT
	var press := InputEventMouseButton.new()
	press.position = point
	press.global_position = point
	press.button_index = button
	press.button_mask = mask
	press.pressed = true
	_push(press)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	release.button_mask = 0
	_push(release)

func _click_control(control: Control) -> void:
	_require(control != null and control.is_visible_in_tree(), "cannot click hidden control: " + str(control))
	_click(control.get_global_rect().get_center())

func _drag(point: Vector2, delta: Vector2) -> void:
	_hover(point)
	var press := InputEventMouseButton.new()
	press.position = point
	press.global_position = point
	press.button_index = MOUSE_BUTTON_RIGHT
	press.button_mask = MOUSE_BUTTON_MASK_RIGHT
	press.pressed = true
	_push(press)
	var motion := InputEventMouseMotion.new()
	motion.position = point + delta
	motion.global_position = point + delta
	motion.relative = delta
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	_push(motion)
	var release := press.duplicate() as InputEventMouseButton
	release.position = point + delta
	release.global_position = point + delta
	release.pressed = false
	release.button_mask = 0
	_push(release)

func _wheel(point: Vector2, up: bool) -> void:
	_hover(point)
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	event.factor = 1.0
	event.pressed = true
	_push(event)

func _tap(keycode: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = keycode
	key.physical_keycode = keycode
	key.pressed = true
	_push(key)
	var release := key.duplicate() as InputEventKey
	release.pressed = false
	_push(release)

func _choose_option(option: OptionButton, index: int, label: String) -> void:
	_click_control(option)
	var popup := option.get_popup()
	if not _require(await _until(func(): return popup.visible, 2000), "dropdown did not open: " + label):
		return
	if not _require(popup.item_count > index, "dropdown lacks item %d: %s" % [index, label]):
		return
	var bounds := Rect2(popup.position, popup.size)
	if not _require(Rect2(Vector2.ZERO, Vector2(_preview.size)).encloses(bounds), "dropdown popup clipped: %s in %s" % [bounds, Rect2(Vector2.ZERO, Vector2(_preview.size))]):
		return
	# Embedded popup windows ignore Window.push_input; the root window routes mouse events
	# into the subwindow using embedder coordinates.
	var item_height := popup.size.y / float(popup.item_count)
	_click(Vector2(popup.position) + Vector2(popup.size.x * 0.5, (index + 0.5) * item_height))
	if not _require(await _until(func(): return not popup.visible, 2000), "dropdown did not close: " + label):
		return
	_expect(option.selected == index, "dropdown selection not applied: %s (%d != %d)" % [label, option.selected, index])

func _hud_button(title: String) -> Button:
	for container in [_game.game_hud._top_left, _game.game_hud._top_right, _game.game_hud._camera_popover]:
		for child in container.find_children("*", "Button", true, false):
			if child is Button and child.is_visible_in_tree() and child.text == title:
				return child
	printerr("FAIL (aborting): missing HUD button ", title)
	get_tree().quit(1)
	return null

func _modal_button(title: String) -> Button:
	for child in _game.game_hud._modal_buttons.get_children():
		if child is Button and child.text == title:
			return child
	printerr("FAIL (aborting): missing modal button ", title)
	get_tree().quit(1)
	return null

func _modal_title() -> String:
	for child in _game.game_hud._modal_body.get_children():
		if child is Label:
			return child.text
	return ""

# --- board helpers ---------------------------------------------------------

func _b() -> ChessBoard:
	return _game.chess_board

func _grid(square: String) -> Vector2i:
	return _game.chess_board._algebraic_to_grid(square)

func _square_point(square: String) -> Vector2:
	var camera := _preview.get_camera_3d()
	var center: Vector3 = _game.chess_board.grid_to_world(_grid(square))
	return camera.unproject_position(center + Vector3(0, 0.22, 0))

func _wait_camera() -> bool:
	var rig = _game.camera_rig
	return _require(await _until(func(): return absf(angle_difference(rig.rotation.y, rig.target_yaw)) < 0.05, 15000),
		"camera orbit did not settle (rot=%.3f target=%.3f)" % [rig.rotation.y, rig.target_yaw])

func _ui_move(from: String, to: String) -> void:
	if not await _wait_camera():
		return
	var before := _b().uci_history.size()
	_click(_square_point(from))
	await get_tree().process_frame
	if not _require(_b().selected_grid == _grid(from), "click did not select %s" % from):
		return
	_click(_square_point(to))
	_require(await _until(func(): return _b().uci_history.size() == before + 1 and not _b().resolving_move, 15000),
		"move %s%s via UI did not register (%s)" % [from, to, _b().uci_history])

func _play_uci(moves: Array) -> void:
	for move in moves:
		if not _require(_game.chess_board.try_uci_move(move), "scripted UCI move rejected: " + move):
			return
		if not _require(await _until(func(): return not _game.chess_board.resolving_move, 8000), "animation never settled: " + move):
			return

func _has_red_capture_marker() -> bool:
	for child in _game.chess_board.valid_moves_container.get_children():
		var mesh := child as MeshInstance3D
		if mesh == null:
			continue
		var material := mesh.material_override as StandardMaterial3D
		if material and material.albedo_color.r > 0.9 and material.albedo_color.g < 0.4:
			return true
	return false

# --- flow ------------------------------------------------------------------

func _resize(size: Vector2i) -> void:
	if size.y > DisplayServer.screen_get_usable_rect().size.y and DisplayServer.screen_get_size().y >= size.y:
		_preview.mode = Window.MODE_FULLSCREEN
	else:
		_preview.mode = Window.MODE_WINDOWED
		_preview.size = size
	_preview.content_scale_size = size
	await _pause()
	await get_tree().process_frame
	if _preview.size != size:
		printerr("Compositor blocked the requested resolution ", size, " (got ", _preview.size, "). Make the test window floating.")
		get_tree().quit(1)

func _phase_menu(suffix: String) -> void:
	var menu: MainMenu = _game.main_menu
	_fits(menu._home, "main menu home")
	await _take("menu-" + suffix)
	_click_control(menu.find_child("Guide", true, false))
	await get_tree().process_frame
	_expect(menu._guide.visible and not menu._home.visible, "Panduan opens the guide page")
	_fits(menu._guide, "main menu guide")
	await _take("guide-" + suffix)
	_click_control(menu.find_child("GuideBack", true, false))
	await get_tree().process_frame
	_expect(menu._home.visible, "guide back returns home")
	_click_control(menu._solo_button)
	await get_tree().process_frame
	_expect(menu._setup.visible and menu._bot_fields.visible, "Lawan Bot opens bot setup")

func _phase_bot_match(suffix: String) -> void:
	var menu: MainMenu = _game.main_menu
	var hud: GameHUD = _game.game_hud
	var rig = _game.camera_rig

	await _choose_option(menu._difficulty_options, 0, "difficulty")
	await _choose_option(menu._time_options, 0, "time control")
	await _choose_option(menu._faction_options, 1, "faction obsidian")
	_expect(menu._faction_options.selected == O, "faction dropdown selects Obsidian")
	_expect(menu._faction_art.texture == TakhtaTheme.OBSIDIAN_ART, "faction art follows Obsidian")
	await _choose_option(menu._faction_options, 0, "faction gold")
	_expect(menu._faction_art.texture == TakhtaTheme.GOLD_ART, "faction art follows Emas")
	_fits(menu._setup, "bot setup")
	await _take("setup-" + suffix)

	_click_control(menu._start_button)
	await _pause()
	_expect(not _b().is_in_menu and hud.visible and not menu.visible, "Mulai Laga starts the bot match")
	_expect(hud._context_text == "Lawan Bot · Pemula", "HUD context shows the bot preset without a clock: " + hud._context_text)
	_expect(not hud._captures_strip.visible, "capture strip stays hidden before any captures")
	_expect(_b().human_input_enabled and _b().current_turn == G, "Gold starts with human input enabled")
	_check_hud_layout("bot match")
	await _take("match-" + suffix)

	var notes := _hud_button("Catatan")
	_click_control(notes)
	await get_tree().process_frame
	_expect(hud._info.visible, "Catatan reveals the move history drawer")
	_check_hud_layout("bot notes", [hud._info])
	await _take("notes-" + suffix)
	_click_control(notes)
	await get_tree().process_frame
	_expect(not hud._info.visible, "Catatan hides the move history drawer again")

	# hover: own piece lifts, opponent piece is rejected
	_hover(_square_point("e2"))
	await _until(func(): return _b().hovered_piece != null, 2000)
	var hovered: ChessPiece = _b().hovered_piece
	_expect(hovered != null and hovered.grid_pos == _grid("e2"), "hover picks the gold pawn on e2")
	_expect(hovered != null and hovered.is_hovered, "hovered piece enters the lifted state")
	_expect(await _until(func(): return hovered != null and hovered.visual_root.position.y > 0.05, 3000), "hover lifts the piece mesh")
	await _take("hover-" + suffix)
	_hover(_square_point("e7"))
	await _until(func(): return _b().hovered_piece == null, 2000)
	_expect(_b().hovered_piece == null, "opponent piece is not hoverable on the human turn")

	# selection, deselection and illegal targets
	_click(_square_point("e2"))
	await get_tree().process_frame
	_expect(_b().selected_grid == _grid("e2") and _b().selected_piece != null, "click selects the e2 pawn")
	_expect(_b().valid_moves.size() == 2 and _b().valid_moves.has(_grid("e4")), "selection lists both pawn pushes")
	_expect(_b().selection_highlight.visible, "selection highlight becomes visible")
	_expect(await _until(func(): return _b().selected_piece != null and _b().selected_piece.visual_root.position.y > 0.05, 3000), "selected piece stays lifted")
	await _take("select-" + suffix)
	_click(_square_point("e2"))
	await get_tree().process_frame
	_expect(_b().selected_piece == null and _b().valid_moves.is_empty() and not _b().selection_highlight.visible,
		"clicking the selected square deselects")
	_click(_square_point("e2"))
	await get_tree().process_frame
	_click(_square_point("e5"))
	await get_tree().process_frame
	_expect(_b().selected_grid == _grid("e2") and _b().uci_history.is_empty(), "illegal target keeps the selection without moving")
	_click(_square_point("e4"))
	_expect(await _until(func(): return _b().uci_history.size() == 2 and not _b().resolving_move, 20000),
		"UI move plus bot reply did not complete: " + str(_b().uci_history))
	_expect(_b().uci_history[0] == "e2e4", "the human move is recorded first")
	_expect(_b().current_turn == G and _b().human_input_enabled, "turn returns to the human after the bot reply")
	_check_hud_layout("bot reply")
	await _take("reply-" + suffix)

	# camera orbit, zoom, reset and top view
	var focus_point := _preview.get_visible_rect().get_center()
	var yaw_before: float = rig.target_yaw
	var zoom_before: float = rig.target_zoom
	_drag(focus_point, Vector2(120, -40))
	await get_tree().process_frame
	_expect(not is_equal_approx(rig.target_yaw, yaw_before), "right-drag orbits the camera")
	_expect(not rig.is_orbiting, "releasing the right button ends the orbit")
	_wheel(focus_point, false)
	await get_tree().process_frame
	var zoomed_out: float = rig.target_zoom
	_expect(zoomed_out > zoom_before, "wheel down zooms out")
	_wheel(focus_point, true)
	await get_tree().process_frame
	_expect(rig.target_zoom < zoomed_out, "wheel up zooms back in")
	var cam_btn := _hud_button("Kamera")
	_click_control(cam_btn)
	await get_tree().process_frame
	_expect(hud._camera_popover.visible, "Kamera opens the camera popover")
	_click_control(_hud_button("Reset Kamera"))
	await get_tree().process_frame
	_expect(is_equal_approx(rig.target_yaw, 0.0) and is_equal_approx(rig.target_zoom, 10.15), "Reset Kamera restores the framing")
	_click_control(_hud_button("Sudut Atas"))
	await _pause()
	_expect(rig.is_top_view and is_equal_approx(rig.target_pitch, deg_to_rad(-82.0)), "Sudut Atas switches to the top view")
	_check_hud_layout("top view", [hud._camera_popover])
	await _take("top-view-" + suffix)
	_click_control(_hud_button("Sudut Atas"))
	await get_tree().process_frame
	_expect(not rig.is_top_view and is_equal_approx(rig.target_pitch, deg_to_rad(-52.0)), "Sudut Atas toggles back")
	_click_control(cam_btn)
	await get_tree().process_frame
	_expect(not hud._camera_popover.visible, "Kamera closes the camera popover")

	# keyboard focus traversal
	var focus_before := _preview.gui_get_focus_owner()
	_tap(KEY_TAB)
	await get_tree().process_frame
	var focus_after := _preview.gui_get_focus_owner()
	_expect(focus_after != null and focus_after != focus_before, "Tab moves the keyboard focus")
	_expect(focus_after != null and focus_after.focus_mode == Control.FOCUS_ALL, "Tab focus lands on an interactive control")

	# pause menu -> restart confirmation traps and restores focus
	var menu_btn := _hud_button("Menu")
	_click_control(menu_btn)
	await get_tree().process_frame
	_expect(hud._modal.visible and _modal_title() == "Menu Laga", "Menu opens the match menu modal")
	_click_control(_modal_button("Ulangi Laga"))
	await get_tree().process_frame
	_expect(hud._modal.visible and _modal_title() == "Ulangi Laga?", "Ulangi Laga asks for confirmation")
	_check_modal_layout("restart confirm")
	_expect(_b().uci_history.size() == 2, "confirmation does not restart the match yet")
	_expect(hud._control_buttons.all(func(control: Control): return control.focus_mode == Control.FOCUS_NONE), "modal removes HUD controls from the focus chain")
	_expect(hud._modal_buttons.get_child(0).has_focus(), "modal focuses its primary action")
	await _take("modal-restart-" + suffix)
	_click_control(_modal_button("Lanjut Bermain"))
	await get_tree().process_frame
	_expect(not hud._modal.visible, "Lanjut Bermain closes the modal")
	_expect(_preview.gui_get_focus_owner() == menu_btn, "closing the modal restores the previous focus")

	# mid-match resize keeps the HUD and camera layout in sync
	if hud.is_compact_layout():
		await _resize(Vector2i(1280, 720))
		_expect(not hud.is_compact_layout() and not rig.compact_layout, "widening the window leaves the compact layout")
		await _resize(_current_size(suffix))
		_expect(hud.is_compact_layout() and rig.compact_layout, "narrowing the window returns to the compact layout")

	_click_control(_hud_button("Menu"))
	await get_tree().process_frame
	_click_control(_modal_button("Kembali ke Menu"))
	await get_tree().process_frame
	_expect(hud._modal.visible and _modal_title() == "Kembali ke Menu?", "Menu asks for confirmation")
	_check_modal_layout("menu confirm")
	await _take("modal-menu-" + suffix)
	_click_control(_modal_button("Kembali ke Menu"))
	_expect(await _until(func(): return _game.main_menu.visible and _b().is_in_menu, 5000), "Kembali ke Menu returns home")

func _phase_local_match(suffix: String) -> void:
	var menu: MainMenu = _game.main_menu
	var hud: GameHUD = _game.game_hud

	_click_control(menu.find_child("LocalGame", true, false))
	await get_tree().process_frame
	_expect(menu._setup.visible and not menu._bot_fields.visible, "Dua Pemain Lokal hides the bot fields")
	await _choose_option(menu._time_options, 1, "time blitz")
	_fits(menu._setup, "local setup")
	await _take("local-setup-" + suffix)
	_click_control(menu._start_button)
	await _pause()
	_expect(_game._clock_enabled and hud._clock_row.visible, "Blitz enables the clock row")
	_expect(hud._clock_labels[0].text == "05:00", "clock starts at 05:00: " + hud._clock_labels[0].text)
	_expect(hud._clock_labels[0].get_theme_color("font_color") == TakhtaTheme.faction_color(G), "active clock uses the faction color")
	_check_hud_layout("local clock")
	await _take("local-clock-" + suffix)

	# auto flip toggle belongs to bot match; local mode shows it inside Kamera popover

	await _ui_move("e2", "e4")
	await _ui_move("d7", "d5")
	if not await _wait_camera():
		return
	_click(_square_point("e4"))
	await get_tree().process_frame
	_expect(_b().valid_moves.has(_grid("d5")), "pawn offers the capture square")
	_expect(_has_red_capture_marker(), "capture target is marked with a red ring")
	await _take("capture-target-" + suffix)
	_click(_square_point("d5"))
	_require(await _until(func(): return _b().uci_history.size() == 3 and not _b().resolving_move, 15000), "capture move via UI did not register")
	_expect(hud._captured[G] == [PAWN], "captured pawn is listed in the HUD")
	_expect(hud._captures_strip.visible and hud._adv_labels[G].visible and hud._adv_labels[G].text == "+1", "capture strip reveals Emas +1 advantage")
	_expect(hud._replay.visible, "capture replay appears after the capture")
	_check_hud_layout("capture replay", [hud._replay])
	await _take("capture-replay-" + suffix)
	_expect(await _until(func(): return not hud._replay.is_processing(), 15000), "capture replay finishes the clip")
	_expect(not hud._replay.visible, "capture replay hides itself after the clip")

	# notes drawer and capture replay open at the same time
	var notes := _hud_button("Catatan")
	_click_control(notes)
	await get_tree().process_frame
	_expect(hud._info.visible, "notes open before the second capture")
	await _ui_move("d8", "d5")
	_expect(hud._replay.visible, "second capture replays while the notes are open")
	_expect(not hud._adv_labels[G].visible and not hud._adv_labels[O].visible, "material advantage hides when captures are equal")
	_check_hud_layout("notes plus replay", [hud._replay, hud._info])
	await _take("notes-replay-" + suffix)
	_click_control(notes)
	await get_tree().process_frame

	# check state
	await _ui_move("f1", "b5")
	_expect(_b().checked_king_piece != null and _b().checked_king_piece.faction == O, "Bb5+ marks the Obsidian king as checked")
	_expect(_b().king_check_highlight.visible, "check highlight ring is visible")
	_expect(hud._check.visible, "HUD shows the check warning")
	await _take("check-" + suffix)

	# low time and timeout clock formatting
	_game.set_process(false)
	_game._clocks[O] = 8.4
	hud.update_clocks(_game._clocks[G], _game._clocks[O], _game._active_clock_faction)
	await get_tree().process_frame
	_expect(hud._clock_labels[1].text == "8.4 dtk", "low time uses the tenths format: " + hud._clock_labels[1].text)
	_expect(hud._clock_labels[1].get_theme_color("font_color") == TakhtaTheme.ALERT, "low time clock turns alert red")
	_game._clocks[O] = 0.0
	hud.update_clocks(_game._clocks[G], _game._clocks[O], _game._active_clock_faction)
	await get_tree().process_frame
	_expect(hud._clock_labels[1].text == "00:00", "zero clock renders as 00:00: " + hud._clock_labels[1].text)
	await _take("check-low-time-" + suffix)
	_game._clocks[O] = 300.0
	hud.update_clocks(_game._clocks[G], _game._clocks[O], _game._active_clock_faction)
	_game.set_process(true)

	# Restart confirmation while check warning is active
	_click_control(_hud_button("Menu"))
	await get_tree().process_frame
	_click_control(_modal_button("Ulangi Laga"))
	await get_tree().process_frame
	_check_modal_layout("restart confirm after check")
	_expect(_modal_title() == "Ulangi Laga?", "mid-game restart modal is visible")
	_click_control(_modal_button("Lanjut Bermain"))
	await get_tree().process_frame

	# real promotion: Obsidian resolves Bb5+ first, then the a-pawn marches to promotion
	await _play_uci(["c8d7", "a2a4", "h7h6", "a4a5", "h6h5", "a5a6", "h5h4", "a6b7", "h4h3"])
	if not await _wait_camera():
		return
	_click(_square_point("b7"))
	await get_tree().process_frame
	if not _require(_b().selected_grid == _grid("b7"), "promotion pawn is selectable"):
		return
	_click(_square_point("a8"))
	if not _require(await _until(func(): return _b().awaiting_promotion, 10000), "promotion modal opens after the pawn reaches the last rank"):
		return
	_expect(hud._modal_buttons.get_child_count() == 4, "promotion offers four pieces")
	_check_modal_layout("promotion")
	await _take("promotion-" + suffix)
	_click_control(_modal_button("Ratu"))
	await get_tree().process_frame
	_expect(not _b().awaiting_promotion and not hud._modal.visible, "choosing Ratu resolves the promotion")
	var promoted: ChessPiece = _b().board_state.get(_grid("a8"))
	_expect(promoted != null and promoted.type == QUEEN, "the pawn is replaced by a queen on a8")
	_expect(_b().uci_history[_b().uci_history.size() - 1] == "b7a8q", "promotion is recorded as b7a8q")
	await _take("promotion-queen-" + suffix)

	# forfeit result modal
	_click_control(_hud_button("Menu"))
	await get_tree().process_frame
	_click_control(_modal_button("Menyerah"))
	await get_tree().process_frame
	_expect(_modal_title() == "Menyerah?", "Menyerah asks for confirmation")
	_click_control(_modal_button("Menyerah"))
	await get_tree().process_frame
	_expect(_b().is_game_over, "forfeiting ends the match")
	_expect(_modal_title() == "Emas Menang", "result modal names the winner: " + _modal_title())
	_check_modal_layout("result win")
	await _take("result-win-" + suffix)
	_click_control(_modal_button("Ulangi Laga"))
	await _pause()
	_expect(_b().uci_history.is_empty() and not _b().is_game_over and not hud._modal.visible, "Ulangi Laga from the result modal starts over")

	# draw offer rejection then acceptance
	_click_control(_hud_button("Menu"))
	await get_tree().process_frame
	_click_control(_modal_button("Tawar Seri"))
	await get_tree().process_frame
	_expect(_modal_title() == "Tawaran Seri", "Tawar Seri opens the offer modal")
	_click_control(_modal_button("Tolak"))
	await get_tree().process_frame
	_expect(not hud._modal.visible and not _b().is_game_over, "Tolak keeps the match running")
	_click_control(_hud_button("Menu"))
	await get_tree().process_frame
	_click_control(_modal_button("Tawar Seri"))
	await get_tree().process_frame
	_click_control(_modal_button("Terima Seri"))
	await get_tree().process_frame
	_expect(_b().is_game_over and _modal_title() == "Laga Berakhir Seri", "Terima Seri ends the match as a draw: " + _modal_title())
	_check_modal_layout("result draw")
	await _take("result-draw-" + suffix)
	_click_control(_modal_button("Kembali ke Menu"))
	_expect(await _until(func(): return _game.main_menu.visible and _b().is_in_menu, 5000), "result modal returns home")

func _phase_bot_error(suffix: String) -> void:
	var menu: MainMenu = _game.main_menu
	var hud: GameHUD = _game.game_hud
	_click_control(menu._solo_button)
	await get_tree().process_frame
	_click_control(menu._start_button)
	await _pause()
	# State injection only: the headless suite kills the engine for real, this pass checks the modal visuals.
	hud.show_bot_error("Stockfish tidak ditemukan di folder engine.")
	await get_tree().process_frame
	_expect(_modal_title() == "Bot Tidak Merespons", "bot error modal has its own title")
	_check_modal_layout("bot error")
	_expect(hud._modal_buttons.get_child_count() == 2, "bot error offers retry and menu")
	await _take("bot-error-" + suffix)
	_click_control(_modal_button("Kembali ke Menu"))
	_expect(await _until(func(): return menu.visible and _game.chess_board.is_in_menu, 5000), "bot error modal returns home")

# --- utilities -------------------------------------------------------------

func _current_size(suffix: String) -> Vector2i:
	var parts := suffix.split("x")
	return Vector2i(int(parts[0]), int(parts[1]))

func _until(condition: Callable, ms: int = 8000) -> bool:
	var deadline := Time.get_ticks_msec() + ms
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return condition.call()

func _pause(seconds: float = 0.45) -> void:
	await get_tree().create_timer(seconds).timeout

func _take(name_suffix: String) -> void:
	await RenderingServer.frame_post_draw
	var screenshot := _preview.get_texture().get_image()
	_shots += 1
	print(name_suffix, " ", screenshot.get_size(), " compact: ", _game.game_hud.is_compact_layout())
	screenshot.save_png(_target.path_join(name_suffix + ".png"))
