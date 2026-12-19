@tool
extends EditorPlugin

const UI_FONT := "res://addons/focus_scout/assets/ScoutMenuHan-Regular.res"
const RUNNER_SCENE := "res://addons/focus_scout/runner.tscn"
const DEFAULT_SCENE := "res://demo/broken.tscn"
const REQUEST_FILE := "user://focus_scout_request.cfg"
const MENU_LABEL := "Focus Scout：打开焦点巡检"
var _dock: EditorDock
var _path_label: Label
var _status: Label
var _picker: EditorFileDialog
var _selected_scene := DEFAULT_SCENE

func _enter_tree() -> void:
	_dock = EditorDock.new()
	_dock.name = "Focus Scout"
	_dock.title = "Focus Scout"
	_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_BL
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 9)
	_dock.add_child(body)
	if ResourceLoader.exists(UI_FONT, "FontFile"):
		var font_theme := Theme.new()
		font_theme.default_font = load(UI_FONT) as Font
		body.theme = font_theme
	var title := Label.new()
	title.text = "UI 焦点巡检"
	title.add_theme_font_size_override("font_size", 18)
	body.add_child(title)
	var help := Label.new()
	help.text = "只运行根节点加入 focus_scout_fixture 组的测试场景。场景脚本会在游戏运行中执行；不要选择不可信或会修改存档的场景。"
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(help)
	_path_label = Label.new()
	_path_label.text = _selected_scene
	_path_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_path_label)
	var choose := Button.new()
	choose.text = "选择测试场景…"
	choose.pressed.connect(_choose_scene)
	body.add_child(choose)
	var run := Button.new()
	run.text = "运行焦点巡检"
	run.pressed.connect(_start_run)
	body.add_child(run)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_status)
	_picker = EditorFileDialog.new()
	_picker.title = "选择要执行的专用测试场景"
	_picker.access = EditorFileDialog.ACCESS_RESOURCES
	_picker.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_picker.add_filter("*.tscn", "Godot 文本场景")
	_picker.file_selected.connect(_scene_selected)
	_dock.add_child(_picker)
	add_dock(_dock)
	add_tool_menu_item(MENU_LABEL, _dock.make_visible)

func _exit_tree() -> void:
	remove_tool_menu_item(MENU_LABEL)
	if is_instance_valid(_dock):
		remove_dock(_dock)
		_dock.queue_free()

func _choose_scene() -> void:
	_picker.popup_centered_ratio(0.65)

func _scene_selected(path: String) -> void:
	_selected_scene = path
	_path_label.text = path
	_status.text = "点击运行即授权本次执行该场景。"

func _start_run() -> void:
	if EditorInterface.is_playing_scene():
		_status.text = "请先停止当前游戏，再启动巡检。"
		return
	if not _selected_scene.begins_with("res://") or _selected_scene.get_extension() != "tscn" or not FileAccess.file_exists(_selected_scene):
		_status.text = "找不到可执行的 .tscn 场景。"
		return
	if _selected_scene == RUNNER_SCENE:
		_status.text = "请选择测试场景，不要选择巡检器本身。"
		return
	var config := ConfigFile.new()
	config.set_value("request", "scene", _selected_scene)
	config.set_value("request", "requested_at", Time.get_unix_time_from_system())
	var error := config.save(REQUEST_FILE)
	if error != OK:
		_status.text = "无法写入运行请求：%s" % error_string(error)
		return
	_status.text = "巡检结果将在游戏运行窗口中显示。"
	EditorInterface.play_custom_scene(RUNNER_SCENE)
