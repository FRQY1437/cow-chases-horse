class_name ObjectPool
extends Node
## Generic node pool.
##
## Endless runners create and destroy nodes constantly. Allocating per spawn
## causes frame-time spikes, so obstacles are pre-warmed and recycled here; the
## node count stays flat for the whole run.

var _scenes: Dictionary = {}   # path -> PackedScene
var _free: Dictionary = {}     # path -> Array[Node]
var _all: Dictionary = {}      # path -> Array[Node]


## Pre-instantiate `count` nodes so the first spawns never allocate.
func warm(scene_path: String, count: int) -> void:
	_scenes[scene_path] = load(scene_path)
	if not _free.has(scene_path):
		_free[scene_path] = []
	if not _all.has(scene_path):
		_all[scene_path] = []
	for i in count:
		var n := _instantiate(scene_path)
		if n.has_method("deactivate"):
			n.deactivate()
		_free[scene_path].append(n)


func acquire(scene_path: String) -> Node:
	if not _scenes.has(scene_path):
		warm(scene_path, 0)
	var pool: Array = _free[scene_path]
	if pool.is_empty():
		return _instantiate(scene_path)
	return pool.pop_back()

func release(scene_path: String, node: Node) -> void:
	if not _scenes.has(scene_path):
		return
	if node.has_method("deactivate"):
		node.deactivate()
	_free[scene_path].append(node)


func active_count(scene_path: String) -> int:
	if not _all.has(scene_path):
		return 0
	return _all[scene_path].size() - _free[scene_path].size()


func total_count(scene_path: String) -> int:
	if not _all.has(scene_path):
		return 0
	return _all[scene_path].size()


func clear() -> void:
	for path in _all:
		for n in _all[path]:
			if is_instance_valid(n):
				n.queue_free()
	_free.clear()
	_all.clear()
	_scenes.clear()


func _instantiate(scene_path: String) -> Node:
	var scene: PackedScene = _scenes[scene_path]
	var n := scene.instantiate()
	add_child(n)
	if not _all.has(scene_path):
		_all[scene_path] = []
	_all[scene_path].append(n)
	return n


## Reparent a pooled node without tripping the "already has a parent" error:
## Godot requires an explicit remove_child first.
func ensure_parent(node: Node, new_parent: Node) -> void:
	if node.get_parent() == new_parent:
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	new_parent.add_child(node)
