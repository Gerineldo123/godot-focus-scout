extends Control
## Demo-only behavior. The explorer does not read or call this script.

@export var restore_focus_on_close := false
@onready var start_button: Button = %Start
@onready var settings_button: Button = %Settings
@onready var help_button: Button = %Help
@onready var modal: Control = %SettingsModal
@onready var close_button: Button = %Close
@onready var status: Label = %Status
var return_focus: Control


func _ready() -> void:
	settings_button.pressed.connect(_open_settings)
	close_button.pressed.connect(_close_settings)
	start_button.pressed.connect(func() -> void: status.text = "开始按钮已触发（演示） / Demo only")
	help_button.pressed.connect(func() -> void: status.text = "方向键移动，Enter 确认，Esc 返回。")
	start_button.grab_focus()


func _input(event: InputEvent) -> void:
	if modal.visible and event.is_action_pressed(&"ui_cancel", false):
		get_viewport().set_input_as_handled()
		_close_settings()


func _open_settings() -> void:
	if modal.visible:
		return
	return_focus = get_viewport().gui_get_focus_owner()
	_set_menu_focus(false)
	modal.show()
	close_button.grab_focus()


func _close_settings() -> void:
	if not modal.visible:
		return
	modal.hide()
	_set_menu_focus(true)
	if restore_focus_on_close and is_instance_valid(return_focus):
		return_focus.grab_focus()
	return_focus = null


func _set_menu_focus(enabled: bool) -> void:
	var mode := Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	start_button.focus_mode = mode
	settings_button.focus_mode = mode
	help_button.focus_mode = mode
