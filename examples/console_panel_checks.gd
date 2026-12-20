extends RefCounted

## The panel's reading behaviour, split out of the main suite to keep it under the size gate.
## Counts as one section of [code]console_selftest.gd[/code].

var t: Node
var _c: GSConsoleController
var _panel: GSConsolePanel


func _init(host: Node) -> void:
	t = host


func _frames(n: int) -> void:
	for i in n:
		await t.get_tree().process_frame


## The bug that prompted the redesign: scroll up to read, and the next line threw you back.
func run() -> void:
	t._section("Reading up is left alone, following resumes at the bottom, filters and search")

	var buf := GSConsoleBuffer.new(50, 8)
	var cleared := [0]
	buf.cleared.connect(func() -> void: cleared[0] += 1)
	buf.append("a")
	var mark := buf.last_seq()
	buf.append("b")
	buf.append("loud", GSConsoleBuffer.Level.WARN)
	t._check(buf.since(mark).size() == 2 and buf.since(mark)[0]["text"] == "b", "since() returns only what came after")
	t._check(buf.since(mark, GSConsoleBuffer.Level.WARN).size() == 1, "and honours a level")
	t._check(buf.since(buf.last_seq()).is_empty(), "and nothing when the view is caught up")
	buf.clear()
	t._check(cleared[0] == 1 and buf.last_seq() == 3, "clear() announces itself and the sequence keeps counting")

	var window := t.get_window()
	var old_size := window.size
	window.size = Vector2i(1280, 720)
	await _reading()
	await _filters()
	_panel.queue_free()
	_c.queue_free()
	window.size = old_size


func _reading() -> void:
	_c = GSConsoleController.new()
	_c.register_as_service = false
	t.add_child(_c)
	_c.setup()
	_c.config.slide_seconds = 0.0
	_panel = GSConsolePanel.new()
	_panel.controller = _c
	t.add_child(_panel)
	await _frames(1)
	_c.open()
	for i in range(300):
		_c.print_line("line %d" % i)
	await _frames(4)

	var bar: VScrollBar = _panel._bar
	t._check(bar.max_value > bar.page, "300 lines overflow the output")
	t._check(_panel._follow and _panel._at_bottom(), "a console nobody has scrolled follows new lines")

	_panel._scroll_by(-400.0)
	var held := bar.value
	t._check(not _panel._follow and held < bar.max_value - bar.page, "scrolling up stops following")
	_c.print_line("while reading 1")
	_c.print_line("while reading 2", GSConsoleBuffer.Level.WARN)
	await _frames(3)
	t._check(absf(bar.value - held) < 1.0, "a line arriving does not move the view (%s -> %s)" % [held, bar.value])
	t._check(_panel._unread == 2 and _panel._jump.visible, "it counts what arrived below and offers a way down")

	_panel._jump_to_bottom()
	await _frames(3)
	t._check(_panel._at_bottom() and _panel._unread == 0 and not _panel._jump.visible, "the jump returns to the bottom and clears the count")

	_c.print_line("after jump")
	await _frames(3)
	t._check(_panel._at_bottom(), "and following resumes")


func _filters() -> void:
	_panel._set_level(GSConsoleBuffer.Level.WARN)
	t._check(_panel._drawn == 1, "the WARN filter shows only warnings (%d)" % _panel._drawn)
	_panel._set_level(GSConsoleBuffer.Level.TRACE)
	_panel._search.text = "reading"
	_panel._on_search_changed("reading")
	t._check(_panel._drawn == 2, "a search shows only matching lines (%d)" % _panel._drawn)
	_c.print_line("another reading")
	await _frames(2)
	t._check(_panel._drawn == 3, "and a line that matches is added to a filtered view")
	_panel._search.text = ""
	_panel._on_search_changed("")

	for i in range(900):
		_c.print_line("flood %d" % i)
	await _frames(2)
	t._check(_panel._drawn <= int(_panel.visible_lines * 1.25) + 1, "a flood is trimmed back while following (%d drawn)" % _panel._drawn)

	_c.buffer.clear()
	await _frames(1)
	t._check(_panel._showing_empty and _panel._drawn == 0, "clearing empties the view, with a hint")
	_c.print_line("fresh")
	await _frames(2)
	t._check(not _panel._showing_empty and _panel._drawn == 1, "and the next line replaces the hint")

	_c.print_line("] help")
	_panel._input.text = "he"
	_panel._on_input_changed("he")
	t._check(_panel._sugg.cands.size() == 0 or _panel._suggest.visible == (not _panel._sugg.cands.is_empty()), "the suggestion strip tracks the candidates")

