class_name GSConsoleSuggest
extends RefCounted

## What the console's input box could become: the candidates, the one picked with Tab, and the strip that lists them. Helper of [GSConsolePanel].
##
## Asked of the controller, never of a server -- completion is local names, see [GSConsoleRemote]. Hidden for an empty box, where it would only be a list of everything.

const MAX_SUGGESTIONS := 8
## How many Tab cycles through. A list of weapons is longer than the controller's default.
const MAX_CANDIDATES := 256

var input: LineEdit = null
var label: RichTextLabel = null
var accent := Color(0.36, 0.78, 1.0)
var cands := PackedStringArray()
var base := ""
var selected := -1


func refresh(controller: GSConsoleController) -> void:
	var partial := input.text.lstrip(" \t")
	if partial == "" or controller == null:
		clear()
		return
	base = partial
	cands = controller.complete(partial, MAX_CANDIDATES)
	selected = -1
	show_list(controller)


func clear() -> void:
	cands = PackedStringArray()
	selected = -1
	base = ""
	if label != null:
		label.visible = false
		label.clear()


func show_list(controller: GSConsoleController) -> void:
	# One candidate that is the box already is not a suggestion.
	if cands.is_empty() or (cands.size() == 1 and cands[0] == input.text.lstrip(" \t")):
		label.visible = false
		label.clear()
		return
	var tails := GSConsoleStyle.tails(cands, controller.common_prefix(cands))
	label.clear()
	label.append_text(GSConsoleStyle.suggestions(tails, selected, accent, MAX_SUGGESTIONS))
	label.visible = true


## Tab: fill in as far as every candidate agrees, then cycle through them.
##
## What a shell does, and its absence is what makes a homemade console feel homemade. The list is kept while cycling, because rebuilding it from the candidate just filled in would collapse it to that one entry.
func complete(direction: int, controller: GSConsoleController) -> void:
	# Left only. A trailing space is the difference between completing the command that is
	# already typed and completing its first argument, and `strip_edges()` erases it.
	if cands.is_empty() or selected < 0:
		refresh(controller)
	if cands.is_empty():
		return
	# Argument completion belongs to whoever knows what the argument means, and only some
	# sources do -- the controller asks them all and a source with none answers nothing.
	if cands.size() == 1:
		input.text = cands[0] + " "
		input.caret_column = input.text.length()
		clear()
		return

	if selected < 0:
		var prefix := controller.common_prefix(cands)
		if prefix.length() > base.length():
			input.text = prefix
			input.caret_column = prefix.length()
			refresh(controller)
			return
		selected = 0 if direction > 0 else cands.size() - 1
	else:
		selected = posmod(selected + direction, cands.size())

	input.text = cands[selected]
	input.caret_column = input.text.length()
	show_list(controller)
