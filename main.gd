extends Node
## Entry for HOOD's own mod loader (0.14.38+, mod.json "entry"). Starts the two
## scripts as /root/GunCam and /root/Replay, the same nodes the older override.cfg
## install makes, so they behave the same either way. If the override.cfg install
## is still active, those nodes already exist and this does nothing.

const TAG := "[Replay] "
var _made: Array[Node] = []


func _mod_init(_hood: Variant = null, info: Variant = null) -> void:
	var folder := ""
	if info is Dictionary:
		folder = String((info as Dictionary).get("folder", ""))
	if folder == "":
		folder = (get_script() as Script).resource_path.get_base_dir()
	for row in [["GunCam", "hood_gun_cam.gd"], ["Replay", "hood_replay.gd"]]:
		var node_name: String = row[0]
		if get_tree().root.has_node(NodePath(node_name)):
			print(TAG, "/root/", node_name, " is already running (older install still active?): not started twice")
			continue
		var script := load(folder.path_join(row[1])) as Script
		if script == null or not script.can_instantiate():
			push_error(TAG + "could not load " + String(row[1]))
			continue
		var node := script.new() as Node
		node.name = node_name
		get_tree().root.add_child(node)
		_made.append(node)


func _exit_tree() -> void:
	# The mod was turned off while the game runs: stop what it started.
	for n in _made:
		if is_instance_valid(n):
			n.queue_free()
	_made.clear()
