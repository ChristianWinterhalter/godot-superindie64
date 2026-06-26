# SettingsMenu (Settings_System interface overlay)
# Purpose: The settings interface opened from the Main_Menu (Req 13.6) and the
# Pause_Menu (Req 17.5). It reads the current values from the SettingsSystem
# autoload, lets the player adjust them (music/SFX volume, haptics, colorblind,
# and on Desktop_Platform the display mode), and writes changes back through the
# SettingsSystem so application + persistence happen there (Req 18). Closing the
# interface emits `closed`; the opener (SceneManager) returns to whichever menu
# launched it — the Main_Menu (Req 13.7) or the Pause_Menu — keeping flow in one
# coordinator (project conventions: signals over direct calls).
#
# This overlay runs with PROCESS_MODE_ALWAYS so it works whether opened over the
# (unpaused) Main_Menu or over the (paused) Pause_Menu. Selection/navigation is
# delegated to the pure MenuModel; the scene file is composition-only.
extends Control

const ROW_MUSIC: String = "music"
const ROW_SFX: String = "sfx"
const ROW_HAPTICS: String = "haptics"
const ROW_COLORBLIND: String = "colorblind"
const ROW_DISPLAY: String = "display"
const ROW_BACK: String = "back"

## Volume adjustment step (percent) applied on a left/right adjust.
@export var volume_step: int = 5

@export var focused_color: Color = Color(1.0, 0.9, 0.4)
@export var unfocused_color: Color = Color(1.0, 1.0, 1.0)

## Emitted when the player closes the settings interface (Req 13.7, 17.5). The
## opener returns to the prior menu.
signal closed()

@onready var _music_row: Label = $CenterContainer/VBox/Music
@onready var _sfx_row: Label = $CenterContainer/VBox/Sfx
@onready var _haptics_row: Label = $CenterContainer/VBox/Haptics
@onready var _colorblind_row: Label = $CenterContainer/VBox/Colorblind
@onready var _display_row: Label = $CenterContainer/VBox/Display
@onready var _back_row: Label = $CenterContainer/VBox/Back

var _option_ids: PackedStringArray = PackedStringArray()
var _option_nodes: Array[Control] = []
var _focus: int = 0
var _settings: Node = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_settings = get_node_or_null("/root/SettingsSystem")

	# The display-mode row is desktop-only (Req 18.6); hide it on mobile.
	var is_desktop: bool = not _is_mobile()
	_display_row.visible = is_desktop

	if is_desktop:
		_option_ids = PackedStringArray([
			ROW_MUSIC, ROW_SFX, ROW_HAPTICS, ROW_COLORBLIND, ROW_DISPLAY, ROW_BACK,
		])
		_option_nodes = [
			_music_row, _sfx_row, _haptics_row, _colorblind_row, _display_row, _back_row,
		]
	else:
		_option_ids = PackedStringArray([
			ROW_MUSIC, ROW_SFX, ROW_HAPTICS, ROW_COLORBLIND, ROW_BACK,
		])
		_option_nodes = [
			_music_row, _sfx_row, _haptics_row, _colorblind_row, _back_row,
		]

	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_signal("action_confirm"):
		input.action_confirm.connect(confirm_focused_option)

	_refresh_rows()
	_update_highlight()


func navigate(delta: int) -> void:
	_focus = MenuModel.move_focus(_focus, delta, _option_ids.size())
	_update_highlight()


func get_focused_option() -> String:
	return MenuModel.resolve_confirm(_option_ids, _focus)


## Adjust the focused setting by [param direction] (-1 left, +1 right). Toggles
## boolean/enum rows and steps volume rows (Req 18.1-18.6).
func adjust(direction: int) -> void:
	if _settings == null:
		return
	match get_focused_option():
		ROW_MUSIC:
			_settings.set_music_volume(_settings.get_music_volume() + direction * volume_step)
		ROW_SFX:
			_settings.set_sfx_volume(_settings.get_sfx_volume() + direction * volume_step)
		ROW_HAPTICS:
			_settings.set_haptics_enabled(not _settings.is_haptics_enabled())
		ROW_COLORBLIND:
			_settings.set_colorblind_enabled(not _settings.is_colorblind_enabled())
		ROW_DISPLAY:
			var mode: int = _settings.get_display_mode()
			_settings.set_display_mode(1 - mode)
		_:
			pass
	_refresh_rows()


## Resolve a Confirm against the focused row: a boolean/enum row toggles, a volume
## row is left to left/right adjust, and the back row closes the interface
## (Req 13.7, 17.5). Returns the focused option id.
func confirm_focused_option() -> String:
	var option: String = get_focused_option()
	match option:
		ROW_BACK:
			closed.emit()
		ROW_HAPTICS, ROW_COLORBLIND, ROW_DISPLAY:
			adjust(1)
		_:
			pass
	return option


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_up"):
		navigate(-1)
		accept_event()
	elif event.is_action_pressed("ui_down"):
		navigate(1)
		accept_event()
	elif event.is_action_pressed("ui_left"):
		adjust(-1)
		accept_event()
	elif event.is_action_pressed("ui_right"):
		adjust(1)
		accept_event()
	elif event.is_action_pressed("ui_accept"):
		confirm_focused_option()
		accept_event()
	elif event.is_action_pressed("ui_cancel"):
		closed.emit()
		accept_event()


## Reflect the current SettingsSystem values into the row labels.
func _refresh_rows() -> void:
	if _settings == null:
		return
	_music_row.text = "Music Volume: %d%%" % _settings.get_music_volume()
	_sfx_row.text = "SFX Volume: %d%%" % _settings.get_sfx_volume()
	_haptics_row.text = "Haptics: %s" % _on_off(_settings.is_haptics_enabled())
	_colorblind_row.text = "Colorblind: %s" % _on_off(_settings.is_colorblind_enabled())
	_display_row.text = "Display: %s" % ("Fullscreen" if _settings.get_display_mode() == 1 else "Windowed")
	_back_row.text = "Back"


func _on_off(value: bool) -> String:
	return "On" if value else "Off"


func _update_highlight() -> void:
	for i in _option_nodes.size():
		var node: Control = _option_nodes[i]
		if node == null:
			continue
		node.modulate = focused_color if i == _focus else unfocused_color


func _is_mobile() -> bool:
	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_method("is_mobile"):
		return input.is_mobile()
	return OS.has_feature("mobile")
