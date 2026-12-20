class_name GSConsoleStyle
extends RefCounted

## What the panel looks like, kept out of the panel's logic: widget styles and the bbcode
## for one line. No state; everything a style needs is passed in.


## Optional look source, duck-typed so gs-console needs no gs-ui: any Object with the same
## property names as GSUiTheme (radius_chip, radius_pill, shadow_color, shadow_size, border_bottom,
## tag_error, tag_warn, tag_debug, tag_trace, tag_stamp, tag_chip_ink, tag_hint, tag_more).
## Null, or a property it lacks, means the built-in console value. The panel sets it from
## [member GSConsoleConfig.theme] before it builds.
static var theme: Object = null


static func _tv(prop: StringName, fallback: Variant) -> Variant:
	if theme == null:
		return fallback
	var v: Variant = theme.get(prop)
	return fallback if v == null else v


static func _tag(prop: StringName, fallback: String) -> String:
	return "#" + (_tv(prop, Color(fallback)) as Color).to_html(false)


static func spacer(width: float) -> Control:
	var s := Control.new()
	s.custom_minimum_size = Vector2(width, 0)
	return s


static func line_edit(edit: LineEdit, font: Font, accent: Color, size: int, pad: int, bare: bool = false) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 0.0 if bare else 0.28)
	box.set_corner_radius_all(int(_tv(&"radius_chip", 6)))
	box.content_margin_left = pad
	box.content_margin_right = pad
	box.content_margin_top = 3
	box.content_margin_bottom = 3
	if not bare:
		box.set_border_width_all(1)
		box.border_color = Color(1, 1, 1, 0.08)
	edit.add_theme_stylebox_override("normal", box)
	var focus := box.duplicate() as StyleBoxFlat
	if not bare:
		focus.border_color = Color(accent, 0.7)
	edit.add_theme_stylebox_override("focus", focus)
	edit.add_theme_stylebox_override("read_only", box)
	edit.add_theme_font_override("font", font)
	edit.add_theme_font_size_override("font_size", size)
	edit.add_theme_color_override("font_color", Color(0.93, 0.95, 0.98))
	edit.add_theme_color_override("font_placeholder_color", Color(0.42, 0.47, 0.55))
	edit.add_theme_color_override("caret_color", accent)
	edit.add_theme_color_override("selection_color", Color(accent, 0.35))


static func button(b: Button, font: Font, accent: Color, font_size: int, solid: bool) -> void:
	var make := func(bg: Color, border: Color) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = bg
		s.set_corner_radius_all(int(_tv(&"radius_pill", 14)) if solid else int(_tv(&"radius_chip", 6)))
		s.set_border_width_all(1)
		s.border_color = border
		s.content_margin_left = 10
		s.content_margin_right = 10
		s.content_margin_top = 3
		s.content_margin_bottom = 3
		return s
	var clear := Color(0, 0, 0, 0)
	if solid:
		b.add_theme_stylebox_override("normal", make.call(Color(accent, 0.92), clear))
		b.add_theme_stylebox_override("hover", make.call(accent.lightened(0.15), clear))
		b.add_theme_stylebox_override("pressed", make.call(accent.darkened(0.15), clear))
		for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(k, Color(0.04, 0.07, 0.1))
	else:
		b.add_theme_stylebox_override("normal", make.call(clear, clear))
		b.add_theme_stylebox_override("hover", make.call(Color(1, 1, 1, 0.07), clear))
		b.add_theme_stylebox_override("pressed", make.call(Color(accent, 0.2), Color(accent, 0.45)))
		b.add_theme_stylebox_override("hover_pressed", make.call(Color(accent, 0.28), Color(accent, 0.55)))
		b.add_theme_stylebox_override("focus", make.call(clear, clear))
		b.add_theme_color_override("font_color", Color(0.62, 0.67, 0.75))
		b.add_theme_color_override("font_hover_color", Color(0.9, 0.93, 0.97))
		b.add_theme_color_override("font_pressed_color", accent)
		b.add_theme_color_override("font_hover_pressed_color", accent.lightened(0.2))
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", maxi(8, font_size - 3))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


static func line(level: int, at_ms: int, raw: String, accent: Color, needle: String, stamps: bool) -> String:
	var text := raw
	var hex := accent.to_html(false)
	var head := ""
	if stamps:
		var s := at_ms / 1000
		head = "[color=%s]%d:%02d[/color]  " % [_tag(&"tag_stamp", "4b5466"), s / 60, s % 60]

	var tag := "    "
	var color := ""
	match level:
		GSConsoleBuffer.Level.ERROR:
			tag = "ERR "
			color = _tag(&"tag_error", "ff7a7a")
		GSConsoleBuffer.Level.WARN:
			tag = "WRN "
			color = _tag(&"tag_warn", "ffc857")
		GSConsoleBuffer.Level.DEBUG:
			tag = "DBG "
			color = _tag(&"tag_debug", "7c879a")
		GSConsoleBuffer.Level.TRACE:
			tag = "TRC "
			color = _tag(&"tag_trace", "667184")
		GSConsoleBuffer.Level.ECHO:
			tag = "›   "
			color = "#" + hex
			if text.begins_with("] "):
				text = text.substr(2)

	var body := highlight(text, accent, needle)
	if level == GSConsoleBuffer.Level.ECHO:
		body = "[b]%s[/b]" % body
	if color == "":
		return "%s%s%s" % [head, tag, body]
	# The tag is the level's colour; the body is too for the loud levels, and left plain
	# for debug and trace, which are dim already.
	var tag_part := "[color=%s]%s[/color]" % [color, tag]
	return "%s%s[color=%s]%s[/color]" % [head, tag_part, color, body]


## [param text] escaped for bbcode, with every match of the search wrapped in a highlight.
static func highlight(text: String, accent: Color, needle: String) -> String:
	if needle == "":
		return text.replace("[", "[lb]")
	var lower := text.to_lower()
	var low := needle.to_lower()
	var out := ""
	var from := 0
	while true:
		var at := lower.find(low, from)
		if at < 0:
			break
		out += text.substr(from, at - from).replace("[", "[lb]")
		out += "[bgcolor=#%s][color=%s]%s[/color][/bgcolor]" % [
			Color(accent, 0.9).to_html(false), _tag(&"tag_chip_ink", "0b0e14"), text.substr(at, low.length()).replace("[", "[lb]")]
		from = at + low.length()
	return out + text.substr(from).replace("[", "[lb]")


## The strip of candidates under the output: the selected one lit, the rest dim, and a count of
## what did not fit.
static func suggestions(tails: PackedStringArray, selected: int, accent: Color, max_shown: int) -> String:
	var parts := PackedStringArray()
	for i in range(mini(tails.size(), max_shown)):
		var word := str(tails[i]).replace("[", "[lb]")
		if i == selected:
			parts.append("[bgcolor=#%s][color=%s] %s [/color][/bgcolor]" % [Color(accent, 0.9).to_html(false), _tag(&"tag_chip_ink", "0b0e14"), word])
		else:
			parts.append("[color=%s]%s[/color]" % [_tag(&"tag_hint", "8d98ab"), word])
	var out := "[color=#%s]Tab[/color]  %s" % [accent.to_html(false), "   ".join(parts)]
	if tails.size() > max_shown:
		out += "   [color=%s]+%d more[/color]" % [_tag(&"tag_more", "566075"), tails.size() - max_shown]
	return out


static func panel_box(cfg: GSConsoleConfig) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.062, 0.078, cfg.background_opacity)
	style.border_color = Color(1, 1, 1, 0.07)
	style.set_border_width_all(1)
	style.border_width_bottom = int(_tv(&"border_bottom", 2))
	style.corner_radius_bottom_left = cfg.corner_radius
	style.corner_radius_bottom_right = cfg.corner_radius
	style.shadow_color = _tv(&"shadow_color", Color(0, 0, 0, 0.45))
	style.shadow_size = int(_tv(&"shadow_size", 18))
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 2
	return style


## The part of each candidate that differs, for the strip under the output.
##
## Candidates are whole command lines, because that is what the box is replaced with. A
## hint built from them repeats the command word once per candidate -- `kick Alice  kick
## Bob  kick Carol` -- which is three times the width for none of the information. The
## words every candidate already agrees on are the words already typed.
static func tails(candidates: PackedStringArray, shared: String) -> PackedStringArray:
	var cut := shared.rfind(" ") + 1

	if cut <= 0:
		return candidates

	var out := PackedStringArray()

	for c in candidates:
		out.append(c.substr(cut))

	return out
