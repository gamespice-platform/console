extends GSConsoleSource
## For a console opened before the game is running (a start menu): a line naming something nobody
## here has yet, such as a game module's cvar, is kept and applied when the match starts.
## Add it last, since it claims every name. The caller owns where the values are kept.

## Returns the stored `{name: value}`, and takes it back.
var _read := Callable()
var _write := Callable()


func _init(read: Callable = Callable(), write: Callable = Callable()) -> void:
	_read = read
	_write = write


func claims(_name: String) -> bool:
	return true


func execute(line: String) -> GSResult:
	var parts := GSConsoleLine.split_line(line)
	if parts.is_empty():
		return GSResult.success("")
	var name := parts[0].to_lower()
	var values: Dictionary = _read.call()
	if parts.size() == 1:
		if values.has(name):
			return GSResult.success("%s = %s (stored, applies when the game starts)" % [name, values[name]])
		return GSResult.fail(GSError.CODE_INVALID, "unknown command '%s'" % name,
			"'%s <value>' stores it for when the game starts" % name)
	values[name] = " ".join(parts.slice(1))
	_write.call(values)
	return GSResult.success("Stored: %s %s. It applies when the game starts." % [name, values[name]])


func names() -> PackedStringArray:
	return PackedStringArray((_read.call() as Dictionary).keys())


func help_for(name: String) -> String:
	return "stored, applies when the game starts" if (_read.call() as Dictionary).has(name) else ""


func source_name() -> String:
	return "later"
