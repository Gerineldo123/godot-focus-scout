extends Control

const Explorer := preload("res://addons/focus_scout/explorer.gd")
const DEFAULT_SCENE := "res://demo/broken.tscn"
const UI_FONT := "res://addons/focus_scout/assets/ScoutMenuHan-Regular.res"
const RUNNER_SCENE := "res://addons/focus_scout/runner.tscn"
const REQUEST_FILE := "user://focus_scout_request.cfg"
const REQUEST_MAX_AGE := 120.0
const LIMITS := {"max_depth": 6, "max_states": 64, "max_transitions": 350}
const ACTION_NAMES := {
	"ui_up": "↑", "ui_down": "↓", "ui_left": "←", "ui_right": "→",
	"ui_focus_next": "Tab", "ui_focus_prev": "Shift+Tab",
	"ui_accept": "确认", "ui_cancel": "返回"
}
const REASONS := {
	"Last modal closed; settled menu has enabled focusable buttons but no focus owner.": "最后一个弹窗已关闭，菜单仍有可用按钮，但焦点没有回到任何控件。",
	"Exhausted the reachable observed graph; no matching transition.": "已走完本次可观测的路径，未发现关闭弹窗后丢失焦点。",
	"max_transitions reached with edges untested.": "候选转换数已达上限，仍有转换未测试。",
	"max_states reached before admitting a new state.": "状态数已达上限，仍有新状态未探索。",
	"max_depth reached with boundary states unexpanded.": "输入步数已达上限，仍有路径未继续探索。",
	"Final edge does not match the fault predicate.": "最后一步未触发原先检查的焦点故障。",
	"Replayed snapshot keys differ from the recorded transition.": "回放前后的状态与记录不同，未能确认同一故障。",
	"Initial snapshot changed after reset; cannot explore deterministically.": "重置场景后初始状态发生改变，无法稳定复查路径。"
}
const STATUS_NAMES := {
	"fault": "发现焦点故障", "clear": "未发现焦点故障", "no_fault": "未复现焦点故障",
	"bounded": "达到巡检上限", "error": "巡检未能完成"
}

var _scene_path := DEFAULT_SCENE
var _fixture: PackedScene
var _explorer := Explorer.new()
var _last: Dictionary = {}
var _busy := false
var _status: Label
var _path_label: Label
var _details: RichTextLabel
var _sequence: Label
var _rerun: Button
var _replay: Button
var _preview: TextureRect
var _preview_step: Label

func _ready() -> void:
	_build_ui()
	call_deferred("_start")

func _build_ui() -> void:
	var background := ColorRect.new()
	background.color = Color("#111a28")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margins := MarginContainer.new()
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "top", "right", "bottom"]:
		margins.add_theme_constant_override("margin_" + side, 28)
	add_child(margins)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	margins.add_child(body)
	if ResourceLoader.exists(UI_FONT, "FontFile"):
		var font_theme := Theme.new()
		font_theme.default_font = load(UI_FONT) as Font
		body.theme = font_theme

	var title := Label.new()
	title.text = "FOCUS SCOUT  /  UI 焦点巡检"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color("#96e0e3"))
	body.add_child(title)
	_path_label = Label.new()
	_path_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_path_label)

	var scope := Label.new()
	scope.text = "检查关闭最后一个弹窗后，菜单仍有可用按钮却失去焦点的问题。上限：6 步、64 个状态、350 次候选转换。"
	scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scope.add_theme_color_override("font_color", Color("#a9bacc"))
	body.add_child(scope)
	body.add_child(HSeparator.new())

	_status = Label.new()
	_status.text = "正在准备巡检…"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 21)
	body.add_child(_status)
	_sequence = Label.new()
	_sequence.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(_sequence)

	_preview = TextureRect.new()
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.custom_minimum_size.y = 210
	_preview.hide()
	body.add_child(_preview)
	_preview_step = Label.new()
	_preview_step.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_preview_step.hide()
	body.add_child(_preview_step)

	_details = RichTextLabel.new()
	_details.selection_enabled = true
	_details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_details)

	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 12)
	body.add_child(controls)
	_rerun = Button.new()
	_rerun.text = "重新巡检"
	_rerun.disabled = true
	_rerun.pressed.connect(_run_scout)
	controls.add_child(_rerun)
	_replay = Button.new()
	_replay.text = "回放复现步骤"
	_replay.disabled = true
	_replay.pressed.connect(_play_case)
	controls.add_child(_replay)

func _start() -> void:
	if FileAccess.file_exists(REQUEST_FILE):
		var config := ConfigFile.new()
		var loaded := config.load(REQUEST_FILE)
		var removed := DirAccess.remove_absolute(ProjectSettings.globalize_path(REQUEST_FILE))
		if loaded != OK or removed != OK:
			_path_label.text = "场景：未加载"
			_show_result({"status": "error", "reason": "无法读取或清除一次性场景请求。"})
			return
		var requested_at: float = config.get_value("request", "requested_at", Time.get_unix_time_from_system())
		var age := Time.get_unix_time_from_system() - requested_at
		if age < -5.0 or age > REQUEST_MAX_AGE:
			_path_label.text = "场景：未加载"
			_show_result({"status": "error", "reason": "上次的场景请求已过期；请从编辑器重新发起巡检。"})
			return
		_scene_path = String(config.get_value("request", "scene", ""))
	_path_label.text = "场景：%s" % _scene_path
	if not _scene_path.begins_with("res://") or _scene_path != _scene_path.simplify_path() or _scene_path.get_extension() != "tscn" or _scene_path == RUNNER_SCENE or not ResourceLoader.exists(_scene_path, "PackedScene"):
		_show_result({"status": "error", "reason": "请选择项目中的专用 .tscn 测试场景。"})
		return
	_fixture = load(_scene_path) as PackedScene
	if _fixture == null:
		_show_result({"status": "error", "reason": "该场景无法加载为 PackedScene。"})
		return
	var scene_state := _fixture.get_state()
	if scene_state.get_node_count() == 0 or not scene_state.get_node_groups(0).has(&"focus_scout_fixture"):
		_show_result({"status": "error", "reason": "场景根节点未加入 focus_scout_fixture 组；没有实例化该场景。"})
		_fixture = null
		return
	await _run_scout()

func _run_scout() -> void:
	if _fixture == null or _busy:
		return
	_set_busy(true)
	_status.text = "正在探索焦点路径…"
	_sequence.text = ""
	_details.text = "巡检器正在重置测试场景并验证候选输入路径。"
	_last = await _explorer.explore(self, _fixture, LIMITS)
	_show_result(_last)
	_set_busy(false)

func _play_case() -> void:
	if _busy or _last.get("status") != "fault":
		return
	var options := {"on_step": _on_replay_step, "step_delay_ms": 620}
	var before: Dictionary = _last.get("before", {})
	var after: Dictionary = _last.get("after", {})
	if before.has("key"):
		options["expected_before_key"] = before["key"]
	if after.has("key"):
		options["expected_after_key"] = after["key"]
	var actions: Array = _last.get("actions", [])
	_set_busy(true)
	_status.text = "正在回放…"
	_details.text = ""
	_preview_step.text = "正在加载回放场景…"
	_preview_step.show()
	var result: Dictionary = await _explorer.replay(self, _fixture, actions, options)
	_preview.texture = null
	_preview.hide()
	_preview_step.hide()
	_show_result(result, true, actions)
	_set_busy(false)

func _on_replay_step(step_index: int, action: String, snapshot: Dictionary, preview: Texture2D) -> void:
	if not _busy:
		return
	_preview.texture = preview
	_preview.visible = preview != null
	if step_index == 0:
		_preview_step.text = "初始焦点：%s" % _format_snapshot(snapshot)
	else:
		_preview_step.text = "第 %d 步：%s　｜　焦点：%s" % [
			step_index, ACTION_NAMES.get(action, action), _format_snapshot(snapshot)
		]

func _set_busy(value: bool) -> void:
	_busy = value
	_rerun.disabled = _busy or _fixture == null
	_replay.disabled = _busy or _last.get("status") != "fault"

func _show_result(result: Dictionary, replay := false, fallback_actions: Array = []) -> void:
	var status := str(result.get("status", "error"))
	var title := str(STATUS_NAMES.get(status, status))
	if replay and status == "fault":
		title = "已复现同一故障"
	_status.text = ("回放： " if replay else "") + title
	_status.add_theme_color_override("font_color", Color("#ffad94") if status == "fault" or status == "error" else Color("#b2efda"))
	var actions: Array = result.get("actions", fallback_actions)
	var human_actions := PackedStringArray()
	var raw_actions := PackedStringArray()
	for action in actions:
		human_actions.append(str(ACTION_NAMES.get(str(action), action)))
		raw_actions.append(str(action))
	if not actions.is_empty():
		_sequence.text = "复现输入：%s" % "  ›  ".join(human_actions)
	elif status == "fault":
		_sequence.text = "复现输入：无（初始状态即出现故障）"
	else:
		_sequence.text = ""
	var lines := PackedStringArray()
	var reason := str(result.get("reason", ""))
	if not reason.is_empty():
		lines.append(str(REASONS.get(reason, reason)))
	if not raw_actions.is_empty():
		lines.append("Godot 输入动作：" + ", ".join(raw_actions))
	if result.has("before"):
		lines.append("触发前焦点：" + _format_snapshot(result["before"]))
	if result.has("after"):
		lines.append("触发后焦点：" + _format_snapshot(result["after"]))
	var stats: Dictionary = result.get("stats", {})
	if not stats.is_empty():
		lines.append("访问状态：%s　候选转换：%s　最深步数：%s" % [
			stats.get("states", "—"), stats.get("transitions", "—"), stats.get("deepest", "—")
		])
		lines.append("场景重置：%s　用于恢复路径的重放动作：%s" % [stats.get("resets", "—"), stats.get("replayed_actions", "—")])
	if status == "fault":
		var before: Dictionary = result.get("before", {})
		var after: Dictionary = result.get("after", {})
		if before.has("modals"):
			lines.append("关闭前的弹窗：" + ", ".join(PackedStringArray(before["modals"])))
		if after.has("buttons"):
			lines.append("关闭后仍可聚焦的按钮：" + ", ".join(PackedStringArray(after["buttons"])))
		lines.append("修复建议：打开弹窗前记住当前控件；关闭后，如果该控件仍可见且可用，调用 grab_focus() 恢复焦点，否则选择一个可用的备用按钮。")
	elif status == "clear" or status == "bounded":
		lines.append("这是对当前测试场景与有限输入路径的检查，不证明整个界面都没有焦点问题。")
	_details.text = "\n\n".join(lines)

func _format_snapshot(snapshot: Dictionary) -> String:
	for field in ["focus_path", "owner_path", "focused", "focus", "focus_owner"]:
		if snapshot.has(field):
			var value := str(snapshot[field])
			return "无焦点" if value.is_empty() or value == "<null>" else value
	return "未记录"
