class_name GSConsolePanel
extends Control

## The console on screen. Built in code, themed by nothing, drawn by the engine.
##
## Ships no art and no [Theme], for GameSpice UI's reason. It also does not depend on GameSpice UI,
## and that is not an oversight: **a console has to work when the interface does not.**
## Half of what one is for is finding out why a screen stack is stuck, a mouse mode is
## wrong or a menu will not close, and a console built on the thing being debugged is a
## console that is broken at exactly the moment it is needed.
##
## [codeblock]
## var panel := GSConsolePanel.new()
## panel.controller = console
## add_child(panel)          # to a CanvasLayer, above everything
## [/codeblock]
##
## [b]What is on it.[/b] A toolbar (level filters, search, copy, clear), the output, a
## suggestion strip that follows what is typed, the input line and a grip on the bottom
## edge that resizes it.
##
## [b]Scrolling is ours, not the label's.[/b] The old panel cleared and re-appended the whole
## tail on every line, with [code]scroll_following[/code] on: scroll up to read something
## and the next log line threw you back to the bottom. Now a line is appended, never
## redrawn; the view follows only while it is at the bottom, and when it is not, a pill
## says how many lines arrived below instead of moving anything.
##
## [b]Every offset is set explicitly.[/b] [method Control.set_anchors_preset] does NOT set
## offsets, and this family has shipped 0 × 0 [Control]s twice — GameSpice UI had five of them,
## and every screen it ever hosted was zero-sized unless a host happened to size it. The
## symptom is nothing on screen while every property reads correctly, which no assertion
## catches: only a rendered frame does. `set_anchors_and_offsets_preset` is the spelling
## that works and it is used everywhere below.

# No log channel: a drawer of the controller's buffer, and that buffer mirrors GSLog --
# so a line from here would appear in the panel it came from. The controller logs.

@export var controller: GSConsoleController = null

## The console closed. With [method is_open] and [method close], the shape a menu's list of
## overlays duck-types (GameSpice Menu's `add_overlay`): registered there, the console is one
## more thing the game's "something is open" hook knows about. See [GSConsoleKit].
signal closed()

## Lines kept in the view. More than this is in the buffer; a filter or a search reaches it.
@export_range(4, 5000, 1) var visible_lines: int = 600

## Suggestions shown under the output at once.
const MAX_SUGGESTIONS := 8
## Slack before the view is trimmed back to [member visible_lines], so a busy log rebuilds
## the label once per quarter-buffer rather than once per line.
const TRIM_SLACK := 1.25
const MIN_FRACTION := 0.15
const MAX_FRACTION := 0.95

const _MONO := ["JetBrains Mono", "Fira Code", "Cascadia Mono", "Consolas", "DejaVu Sans Mono", "Menlo", "monospace"]

const _FILTERS: Array = [
	["ALL", GSConsoleBuffer.Level.TRACE],
	["INFO", GSConsoleBuffer.Level.INFO],
	["WARN", GSConsoleBuffer.Level.WARN],
	["ERROR", GSConsoleBuffer.Level.ERROR],
]

var _root: PanelContainer = null
var _toolbar: Control = null
var _output: RichTextLabel = null
var _bar: VScrollBar = null
var _jump: Button = null
var _suggest: RichTextLabel = null
var _input: LineEdit = null
var _search: LineEdit = null
var _count: Label = null
var _copy: Button = null
var _prompt: Label = null
var _grip: Control = null
var _title: Label = null

var _font: SystemFont = null
var _accent := Color(0.36, 0.78, 1.0)
var _min_level: int = GSConsoleBuffer.Level.TRACE
var _needle := ""

# _seq: newest buffer line given to this view; _pending: lines awaiting one append.
var _seq := 0
var _pending: Array[Dictionary] = []
var _flush_queued := false
var _dirty := true
var _drawn := 0
var _showing_empty := false

# Scroll state. _follow is true while the view is at the bottom and should stay there;
# only the player scrolling changes it. _snap counts frames still to pin to the bottom,
# because the label lays out a frame after text is appended and the maximum moves.
var _follow := true
var _snap := 0
var _unread := 0
var _restore_to := -1.0

# Suggestion state: what the box held when the list was built, the list, and the one Tab
# has cycled to (-1 for none).
var _cands := PackedStringArray()
var _cand_base := ""
var _cand_sel := -1

var _current_y := 0.0
var _target_y := 0.0
var _resizing := false


func _ready() -> void:
	# The panel is the whole screen; the console is a strip inside it that slides. Doing
	# it the other way -- animating the panel itself -- fights every anchor.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	# The controller's reason, on the drawing half: `runs_while_open = false` pauses the
	# tree, and a paused Control neither animates nor handles the input that would type
	# into it. A console that pauses the game has to be exempt from that pause, or opening
	# it is indistinguishable from a freeze.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	if controller != null:
		_bind(controller)
	_apply_visible(false, true)


func _cfg() -> GSConsoleConfig:
	return controller.config if controller != null and controller.config != null else GSConsoleConfig.new()


func _build() -> void:
	var cfg := _cfg()
	_accent = cfg.accent_color
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(_MONO)

	_root = PanelContainer.new()
	_root.name = "ConsoleRoot"
	# Anchored to the top and sized by _layout() through its offsets; a preset would leave
	# them at zero and the console would lay out inside nothing.
	_root.anchor_right = 1.0
	_root.mouse_filter = Control.MOUSE_FILTER_STOP

	_root.add_theme_stylebox_override("panel", GSConsoleStyle.panel_box(cfg))
	add_child(_root)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_root.add_child(column)

	_toolbar = _build_toolbar(cfg)
	column.add_child(_toolbar)
	_toolbar.visible = cfg.show_toolbar

	# Output and the jump pill share a cell, the pill floating over the bottom right.
	var holder := Control.new()
	holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	holder.clip_contents = true
	column.add_child(holder)

	_build_output(holder, cfg)

	_suggest = RichTextLabel.new()
	_suggest.bbcode_enabled = true
	_suggest.fit_content = true
	_suggest.scroll_active = false
	_suggest.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_suggest.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_suggest.visible = false
	_suggest.add_theme_font_override("normal_font", _font)
	_suggest.add_theme_font_size_override("normal_font_size", maxi(8, cfg.font_size - 1))
	column.add_child(_suggest)

	column.add_child(_build_input_row(cfg))

	_grip = Control.new()
	_grip.custom_minimum_size = Vector2(0, 12)
	_grip.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	_grip.mouse_filter = Control.MOUSE_FILTER_STOP if cfg.resizable else Control.MOUSE_FILTER_IGNORE
	_grip.visible = cfg.resizable
	_grip.draw.connect(_draw_grip)
	_grip.gui_input.connect(_on_grip_input)
	_grip.mouse_entered.connect(_grip.queue_redraw)
	_grip.mouse_exited.connect(_grip.queue_redraw)
	column.add_child(_grip)


func _build_output(holder: Control, cfg: GSConsoleConfig) -> void:
	_output = RichTextLabel.new()
	_output.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_output.bbcode_enabled = true
	_output.selection_enabled = true
	_output.context_menu_enabled = true
	# Ours, see the class note. The label's own following snaps back on every append.
	_output.scroll_following = false
	_output.focus_mode = Control.FOCUS_NONE
	_output.fit_content = false
	_output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for key in ["normal_font", "mono_font", "bold_font", "italics_font", "bold_italics_font"]:
		_output.add_theme_font_override(key, _font)
	for key in ["normal_font_size", "mono_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size"]:
		_output.add_theme_font_size_override(key, cfg.font_size)
	_output.add_theme_color_override("default_color", Color(0.86, 0.89, 0.94))
	_output.add_theme_color_override("selection_color", Color(_accent, 0.35))
	holder.add_child(_output)
	_bar = _output.get_v_scroll_bar()
	_bar.value_changed.connect(_on_scrolled)

	_jump = Button.new()
	_jump.focus_mode = Control.FOCUS_NONE
	_jump.visible = false
	_jump.anchor_left = 1.0
	_jump.anchor_right = 1.0
	_jump.anchor_top = 1.0
	_jump.anchor_bottom = 1.0
	_jump.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_jump.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_jump.offset_left = -16
	_jump.offset_right = -16
	_jump.offset_top = -10
	_jump.offset_bottom = -10
	GSConsoleStyle.button(_jump, _font, _accent, cfg.font_size, true)
	_jump.pressed.connect(_jump_to_bottom)
	holder.add_child(_jump)


func _build_toolbar(cfg: GSConsoleConfig) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)

	var title := Label.new()
	title.text = "CONSOLE"
	title.add_theme_font_override("font", _font)
	title.add_theme_font_size_override("font_size", maxi(8, cfg.font_size - 2))
	title.add_theme_color_override("font_color", _accent)
	row.add_child(title)
	_title = title
	row.add_child(GSConsoleStyle.spacer(10))

	var group := ButtonGroup.new()
	for f in _FILTERS:
		var b := Button.new()
		b.text = f[0]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.button_pressed = int(f[1]) == _min_level
		GSConsoleStyle.button(b, _font, _accent, cfg.font_size, false)
		var level: int = f[1]
		b.pressed.connect(func() -> void: _set_level(level))
		row.add_child(b)

	row.add_child(GSConsoleStyle.spacer(8))

	_search = LineEdit.new()
	_search.placeholder_text = "Filter lines"
	_search.clear_button_enabled = true
	_search.custom_minimum_size = Vector2(70, 0)
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.size_flags_stretch_ratio = 0.0
	GSConsoleStyle.line_edit(_search, _font, _accent, cfg.font_size - 1, 6)
	_search.text_changed.connect(_on_search_changed)
	_search.gui_input.connect(_on_search_key)
	row.add_child(_search)

	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(fill)

	_count = Label.new()
	_count.add_theme_font_override("font", _font)
	_count.add_theme_font_size_override("font_size", maxi(8, cfg.font_size - 3))
	_count.add_theme_color_override("font_color", Color(0.45, 0.5, 0.58))
	row.add_child(_count)

	_copy = Button.new()
	_copy.text = "Copy"
	_copy.focus_mode = Control.FOCUS_NONE
	_copy.tooltip_text = "Copy the selection, or every line shown"
	GSConsoleStyle.button(_copy, _font, _accent, cfg.font_size, false)
	_copy.pressed.connect(_on_copy)
	row.add_child(_copy)

	var clear := Button.new()
	clear.text = "Clear"
	clear.focus_mode = Control.FOCUS_NONE
	clear.tooltip_text = "Empty the scrollback (Ctrl+L)"
	GSConsoleStyle.button(clear, _font, _accent, cfg.font_size, false)
	clear.pressed.connect(_on_clear)
	row.add_child(clear)
	return row


func _build_input_row(cfg: GSConsoleConfig) -> Control:
	var wrap := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 0.32)
	box.set_corner_radius_all(8)
	box.set_border_width_all(1)
	box.border_color = Color(1, 1, 1, 0.08)
	box.content_margin_left = 10
	box.content_margin_right = 6
	box.content_margin_top = 2
	box.content_margin_bottom = 2
	wrap.add_theme_stylebox_override("panel", box)
	wrap.set_meta(&"box", box)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	wrap.add_child(row)

	_prompt = Label.new()
	_prompt.text = "›"
	_prompt.add_theme_font_override("font", _font)
	_prompt.add_theme_font_size_override("font_size", cfg.font_size + 4)
	_prompt.add_theme_color_override("font_color", _accent)
	row.add_child(_prompt)

	_input = LineEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.placeholder_text = "Type a command, or help   ·   Tab completes   ·   ↑ ↓ history"
	GSConsoleStyle.line_edit(_input, _font, _accent, cfg.font_size, 4, true)
	_input.caret_blink = true
	# Godot's own history would fight the controller's, and the controller's is the one
	# with the rules -- adjacent duplicates suppressed, the draft kept.
	_input.context_menu_enabled = false
	_input.text_submitted.connect(_on_submitted)
	_input.text_changed.connect(_on_input_changed)
	_input.gui_input.connect(_on_input_key)
	# The wrapper's border lights up with focus, because the bare line edit is borderless.
	_input.focus_entered.connect(func() -> void: box.border_color = Color(_accent, 0.7))
	_input.focus_exited.connect(func() -> void: box.border_color = Color(1, 1, 1, 0.08))
	row.add_child(_input)
	return wrap


func is_open() -> bool:
	return controller != null and controller.is_open()


func close() -> void:
	if controller != null:
		controller.close()


func _on_controller_visibility(open: bool) -> void:
	if not open:
		closed.emit()


func _bind(c: GSConsoleController) -> void:
	c.line_appended.connect(_on_line)
	c.buffer.cleared.connect(_on_cleared)
	c.visibility_changed.connect(func(open: bool) -> void: _apply_visible(open, false))
	c.visibility_changed.connect(_on_controller_visibility)
	_seq = c.buffer.last_seq()
	_dirty = true


func _on_line(_text: String, _level: int) -> void:
	# Queued and drawn together at the end of the frame. A hidden console notes that it is
	# behind and catches up when opened.
	if not visible or _dirty:
		_dirty = true
		return
	_pending.append_array(controller.buffer.since(_seq, _min_level))
	_seq = controller.buffer.last_seq()
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


func _on_cleared() -> void:
	_seq = 0
	_pending.clear()
	_unread = 0
	_dirty = true
	if visible:
		_rebuild(true)


## Draws the whole view again from the buffer. Only for the things that change what is in
## it -- a filter, a search, a clear, a trim, opening after being closed -- never for a line.
func _rebuild(to_bottom: bool) -> void:
	var cfg := _cfg()
	if controller == null or _output == null:
		return
	var keep := _bar.value
	_pending.clear()
	_output.clear()
	_showing_empty = false
	_drawn = 0
	_seq = controller.buffer.last_seq()

	var entries := controller.buffer.tail(visible_lines, _min_level as GSConsoleBuffer.Level, _needle)
	if entries.is_empty():
		_showing_empty = true
		var msg := "Nothing matches that filter." if (_needle != "" or _min_level > 0) and controller.buffer.line_count() > 0 \
			else "Nothing here yet. Type [b]help[/b] to see what you can do."
		_output.append_text("[color=#5d6678]%s[/color]" % msg)
	else:
		var sb := PackedStringArray()
		for e in entries:
			sb.append(GSConsoleStyle.line(int(e["level"]), int(e["at"]), str(e["text"]), _accent, _needle, cfg.show_timestamps))
		_output.append_text("\n".join(sb))
		_drawn = entries.size()
	_dirty = false

	if to_bottom or _follow:
		_follow = true
		_unread = 0
		_snap = 3
	else:
		# Scrolled up and the content had to be redrawn (a filter, a trim): put it back
		# where it was rather than at the top, which is where a cleared label starts.
		_restore_to = keep
		_snap = 3
	_refresh_chrome()
	set_process(true)


func _flush() -> void:
	var cfg := _cfg()
	_flush_queued = false
	if _pending.is_empty():
		return
	var batch := _pending
	_pending = []
	if _needle != "":
		var needle := _needle.to_lower()
		batch = batch.filter(func(e: Dictionary) -> bool: return str(e["text"]).to_lower().contains(needle))
		if batch.is_empty():
			return
	if _showing_empty:
		_output.clear()
		_showing_empty = false

	var sb := PackedStringArray()
	for e in batch:
		sb.append(GSConsoleStyle.line(int(e["level"]), int(e["at"]), str(e["text"]), _accent, _needle, cfg.show_timestamps))
	# Each line ends in a newline, which is what starts the next paragraph; the first
	# line drawn has nothing before it to separate from.
	_output.append_text(("\n" if _drawn > 0 else "") + "\n".join(sb))
	_drawn += batch.size()

	if _follow:
		_snap = 3
		set_process(true)
		if _drawn > int(visible_lines * TRIM_SLACK):
			_rebuild(true)
			return
	else:
		_unread += batch.size()
		# Too far behind to keep growing under somebody who is reading: start over around
		# them. Rare, and the only time reading up is moved.
		if _drawn > visible_lines * 3:
			_rebuild(false)
			return
	_refresh_chrome()


func _at_bottom() -> bool:
	return _bar.value + _bar.page >= _bar.max_value - 4.0


## Only a move that is not ours reaches here as a change of intent: the engine reports every
## value change, and `_snap` writes are the panel's own.
func _on_scrolled(_value: float) -> void:
	if _snap > 0 or _restore_to >= 0.0:
		return
	_follow = _at_bottom()
	if _follow:
		_unread = 0
	_refresh_chrome()


func _jump_to_bottom() -> void:
	_follow = true
	_unread = 0
	_snap = 3
	set_process(true)
	_refresh_chrome()


func _scroll_by(pixels: float) -> void:
	_snap = 0
	_restore_to = -1.0
	_bar.value = clampf(_bar.value + pixels, 0.0, _bar.max_value)
	_follow = _at_bottom()
	if _follow:
		_unread = 0
	_refresh_chrome()


func _refresh_chrome() -> void:
	if _jump == null:
		return
	_jump.visible = not _follow and _drawn > 0
	if _unread > 0:
		_jump.text = "↓  %d new" % _unread
	else:
		_jump.text = "↓  Latest"
	if controller != null:
		var shown := _drawn
		var total := controller.buffer.line_count()
		_count.text = "%d / %d" % [shown, total] if shown != total else "%d lines" % total


func _height() -> float:
	return size.y * clampf(_cfg().height_fraction, MIN_FRACTION, MAX_FRACTION)


func _layout() -> void:
	var h := _height()
	_root.offset_top = _current_y
	_root.offset_bottom = _current_y + h


func _apply_visible(open: bool, immediate: bool) -> void:
	var cfg := _cfg()
	var height := _height()
	_target_y = 0.0 if open else -height

	if immediate or cfg.slide_seconds <= 0.0:
		_current_y = _target_y
	_layout()
	set_process(true)

	visible = open or absf(_current_y - _target_y) > 0.5
	if open:
		if _dirty or _showing_empty:
			_rebuild(not _follow)
		# Deferred: the LineEdit cannot take focus in the same frame it becomes visible,
		# and a console that opens without the caret in it is a console you have to click.
		_input.call_deferred("grab_focus")
		_input.clear()
		_clear_suggestions()
	else:
		_input.release_focus()
		_search.release_focus()


func _process(delta: float) -> void:
	var cfg := _cfg()
	if _snap > 0:
		if _follow:
			_bar.value = _bar.max_value
		elif _restore_to >= 0.0:
			_bar.value = minf(_restore_to, _bar.max_value)
		_snap -= 1
		if _snap == 0:
			_restore_to = -1.0
			if _follow:
				_bar.value = _bar.max_value

	var moving := not is_equal_approx(_current_y, _target_y)
	if moving:
		var speed := (_height() / maxf(cfg.slide_seconds, 0.001)) * delta
		_current_y = move_toward(_current_y, _target_y, speed)
		_layout()
		visible = true
	elif not visible or _target_y < 0.0:
		visible = _target_y >= 0.0

	if not moving and _snap == 0:
		set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _root != null and controller != null:
		# A phone-width screen drops what can go: the title, the line count and the copy
		# label shrink away rather than pushing the toolbar wider than the screen.
		var narrow := size.x < 620.0
		_title.visible = not narrow
		_count.visible = not narrow
		_apply_visible(controller.is_open(), true)


func _draw_grip() -> void:
	var w := 44.0
	var x := (_grip.size.x - w) * 0.5
	var y := _grip.size.y * 0.5
	var hot := _resizing or _grip.get_global_rect().has_point(get_global_mouse_position())
	_grip.draw_line(Vector2(x, y), Vector2(x + w, y), Color(_accent, 0.8) if hot else Color(1, 1, 1, 0.18), 3.0, true)


func _on_grip_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		_resizing = button.pressed
		_grip.queue_redraw()
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _resizing and size.y > 0.0:
		# The grip is on the console's bottom edge, so the pointer's height is the height.
		var y := _grip.get_global_transform().origin.y + motion.position.y - global_position.y
		_cfg().height_fraction = clampf(y / size.y, MIN_FRACTION, MAX_FRACTION)
		_layout()
		accept_event()


func _set_level(level: int) -> void:
	if level == _min_level:
		return
	_min_level = level
	_follow = true
	_rebuild(true)
	_input.grab_focus()


func _on_search_changed(text: String) -> void:
	_needle = text.strip_edges()
	_follow = true
	_rebuild(true)


func _on_search_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER or key.keycode == KEY_TAB:
		_input.grab_focus()
		accept_event()
	elif key.keycode == KEY_ESCAPE and _search.text != "":
		_search.clear()
		_on_search_changed("")
		accept_event()


func _on_copy() -> void:
	var text := _output.get_selected_text()
	var what := "Copied selection"
	if text == "" and controller != null:
		var lines := PackedStringArray()
		for e in controller.buffer.tail(visible_lines, _min_level as GSConsoleBuffer.Level, _needle):
			lines.append(str(e["text"]))
		text = "\n".join(lines)
		what = "Copied %d lines" % lines.size()
	DisplayServer.clipboard_set(text)
	_copy.text = what
	var t := create_tween()
	t.tween_interval(1.2)
	t.tween_callback(func() -> void: _copy.text = "Copy")
	_input.grab_focus()


func _on_clear() -> void:
	if controller != null:
		controller.buffer.clear()
	_input.grab_focus()


func _on_submitted(text: String) -> void:
	if controller == null:
		return
	# The player pressed Enter: whatever it prints is what they want to see.
	_follow = true
	controller.submit(text)
	_input.clear()
	_clear_suggestions()
	_jump_to_bottom()


func _on_input_changed(_text: String) -> void:
	_refresh_suggestions()


func _on_input_key(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or controller == null:
		return

	match key.keycode:
		KEY_UP:
			_set_text(controller.buffer.previous(_input.text))
			accept_event()
		KEY_DOWN:
			_set_text(controller.buffer.next())
			accept_event()
		KEY_TAB:
			_complete(-1 if key.shift_pressed else 1)
			accept_event()
		KEY_PAGEUP:
			_scroll_by(-_output.size.y * 0.85)
			accept_event()
		KEY_PAGEDOWN:
			_scroll_by(_output.size.y * 0.85)
			accept_event()
		KEY_HOME:
			if key.ctrl_pressed:
				_scroll_by(-_bar.max_value)
				accept_event()
		KEY_END:
			if key.ctrl_pressed:
				_jump_to_bottom()
				accept_event()
		KEY_L:
			if key.ctrl_pressed:
				_on_clear()
				accept_event()
		KEY_F:
			if key.ctrl_pressed and _toolbar.visible:
				_search.grab_focus()
				_search.select_all()
				accept_event()
		KEY_C:
			# Ctrl+C with nothing selected in the box copies what is selected above it.
			if key.ctrl_pressed and not _input.has_selection() and _output.get_selected_text() != "":
				DisplayServer.clipboard_set(_output.get_selected_text())
				accept_event()


## Replaces the box's text from code, with the caret at the end. The change signal does
## not fire for this, which is what lets a history walk keep the suggestion list quiet.
func _set_text(text: String) -> void:
	_input.text = text
	_input.caret_column = text.length()
	_clear_suggestions()


## The strip under the output: what the box could become, kept current as the player types.
## Asked of the controller, never of a server -- completion is local names, see
## [GSConsoleRemote]. Hidden for an empty box, where it would only be a list of everything.
func _refresh_suggestions() -> void:
	var partial := _input.text.lstrip(" \t")
	if partial == "" or controller == null:
		_clear_suggestions()
		return
	_cand_base = partial
	_cands = controller.complete(partial)
	_cand_sel = -1
	_show_suggestions()


func _clear_suggestions() -> void:
	_cands = PackedStringArray()
	_cand_sel = -1
	_cand_base = ""
	if _suggest != null:
		_suggest.visible = false
		_suggest.clear()


func _show_suggestions() -> void:
	# One candidate that is the box already is not a suggestion.
	if _cands.is_empty() or (_cands.size() == 1 and _cands[0] == _input.text.lstrip(" \t")):
		_suggest.visible = false
		_suggest.clear()
		return
	var tails := GSConsoleStyle.tails(_cands, controller.common_prefix(_cands))
	_suggest.clear()
	_suggest.append_text(GSConsoleStyle.suggestions(tails, _cand_sel, _accent, MAX_SUGGESTIONS))
	_suggest.visible = true


## Tab: fill in as far as every candidate agrees, then cycle through them.
##
## What a shell does, and its absence is what makes a homemade console feel homemade. The
## list is kept while cycling, because rebuilding it from the candidate just filled in
## would collapse it to that one entry.
func _complete(direction: int) -> void:
	# Left only. A trailing space is the difference between completing the command that is
	# already typed and completing its first argument, and `strip_edges()` erases it.
	if _cands.is_empty() or _cand_sel < 0:
		_refresh_suggestions()
	if _cands.is_empty():
		return
	# Argument completion belongs to whoever knows what the argument means, and only some
	# sources do -- the controller asks them all and a source with none answers nothing.
	if _cands.size() == 1:
		_set_text(_cands[0] + " ")
		return

	if _cand_sel < 0:
		var prefix := controller.common_prefix(_cands)
		if prefix.length() > _cand_base.length():
			_input.text = prefix
			_input.caret_column = prefix.length()
			_refresh_suggestions()
			return
		_cand_sel = 0 if direction > 0 else _cands.size() - 1
	else:
		_cand_sel = posmod(_cand_sel + direction, _cands.size())

	_input.text = _cands[_cand_sel]
	_input.caret_column = _input.text.length()
	_show_suggestions()


## Whether the console currently wants the keyboard.
##
## What a game asks before reading movement keys. Without it, opening the console and
## typing `noclip` walks the player forward — which is the single most reported bug in
## every game that ships a console and forgets this.
func has_keyboard_focus() -> bool:
	if not visible:
		return false
	return (_input != null and _input.has_focus()) or (_search != null and _search.has_focus())
