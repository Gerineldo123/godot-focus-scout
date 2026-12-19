extends SceneTree
## Local-only headless entry point. Run with "godot --headless --path . --script ... -- ...".
const Explorer = preload("res://addons/focus_scout/explorer.gd")
const ACTIONS := ["ui_up", "ui_down", "ui_left", "ui_right", "ui_accept", "ui_cancel"]
const USAGE := """Focus Scout | 手柄焦点巡检
  godot --headless --path . --script res://addons/focus_scout/cli.gd -- --scene=res://demo/broken.tscn
  Options (after --):
    --scene=res://...tscn   Trusted, opted-in test fixture (default: shipped broken demo)
    --depth=N              Search at most N actions
    --states=N             Maximum unique states
    --transitions=N        Maximum scanned transitions
    --replay=a,b,c         Replay an explicit sequence of Godot ui_* actions instead
    --replay-report=user://file.json  Replay a saved fault, requiring both focus snapshots to match
    --out=user://file.json Write JSON in Godot's user-data directory; always print JSON
  Exit: 0=clear/no_fault; 1=reproduced fault; 2=invalid input/error; 3=bounded/inconclusive."""

func _initialize() -> void:
    call_deferred("_run")

func _run() -> void:
    var scene_path := "res://demo/broken.tscn"
    var opts: Dictionary = {}
    var route: Array = []
    var replay_request := false
    var output := ""
    var report_path := ""
    var integers := {"--depth": "max_depth", "--states": "max_states", "--transitions": "max_transitions"}
    for raw in OS.get_cmdline_user_args():
        var arg := String(raw)
        if arg == "--help" or arg == "-h":
            print(USAGE)
            quit(0)
            return
        var pair := arg.split("=", true, 1)
        if pair.size() != 2:
            _reject("Expected --option=value, got %s." % arg)
            return
        var name_ := pair[0]
        var value := pair[1]
        if name_ in integers:
            if not value.is_valid_int() or value.to_int() < (0 if name_ == "--depth" else 1):
                _reject("Invalid limit: %s" % arg)
                return
            opts[integers[name_]] = value.to_int()
        elif name_ == "--scene":
            scene_path = value
        elif name_ == "--out" or name_ == "--replay-report":
            if not _user_json_path(value):
                _reject("Use a single user://filename.json, without subdirectories.")
                return
            if name_ == "--out":
                output = value
            else:
                report_path = value
        elif name_ == "--replay":
            replay_request = true
            for item in value.split(",", false):
                var action := item.strip_edges()
                if action not in ACTIONS:
                    _reject("Unknown action: %s" % action)
                    return
                route.append(action)
        else:
            _reject("Unknown option: %s" % name_)
            return
    if not report_path.is_empty():
        if replay_request:
            _reject("Choose --replay-report OR --replay.")
            return
        var saved_file := FileAccess.open(report_path, FileAccess.READ)
        if saved_file == null or saved_file.get_length() > 2_000_000:
            _reject("Could not read the saved fault report, or it exceeded 2 MB.")
            return
        var saved: Variant = JSON.parse_string(saved_file.get_as_text())
        saved_file.close()
        if not saved is Dictionary or str(saved.get("scene", "")) != scene_path or saved.get("status") != "fault" or not saved.get("actions") is Array:
            _reject("Expected a saved fault for the selected --scene.")
            return
        var previous_before: Variant = saved.get("before")
        var previous_after: Variant = saved.get("after")
        if not previous_before is Dictionary or not previous_after is Dictionary or not previous_before.get("key") is String or not previous_after.get("key") is String:
            _reject("Missing recorded snapshot keys.")
            return
        opts["expected_before_key"] = previous_before["key"]
        opts["expected_after_key"] = previous_after["key"]
        replay_request = true
        route = saved["actions"]
    if route.size() > 128:
        _reject("Replay is limited to 128 inputs.")
        return
    if not scene_path.begins_with("res://") or not scene_path.ends_with(".tscn") or ".." in scene_path.split("/") or not ResourceLoader.exists(scene_path, "PackedScene"):
        _reject("Expected an existing trusted res://...tscn fixture.")
        return
    var scene := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
    if scene == null:
        _reject("Cannot load selected fixture.")
        return
    var explorer := Explorer.new()
    var result: Dictionary
    if replay_request:
        result = await explorer.replay(root, scene, route, opts)
    else:
        result = await explorer.explore(root, scene, opts)
    result["scene"] = scene_path
    result["mode"] = "replay" if replay_request else "explore"
    result["schema_version"] = 1
    var json := JSON.stringify(result, "  ")
    print(json)
    if not output.is_empty():
        var file := FileAccess.open(output, FileAccess.WRITE)
        if file == null:
            _reject("Could not write the requested JSON report.")
            return
        file.store_string(json + "\n")
        file.close()
    match String(result.get("status", "error")):
        "fault": quit(1)
        "clear", "no_fault": quit(0)
        "bounded": quit(3)
        _: quit(2)

func _reject(message: String) -> void:
    printerr(JSON.stringify({"status": "error", "reason": message, "schema_version": 1}))
    quit(2)

func _user_json_path(value: String) -> bool:
    return value.begins_with("user://") and not value.trim_prefix("user://").contains("/") and not value.contains("\\") and value.ends_with(".json")
