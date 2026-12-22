class_name Entity
extends Node3D

var team: int = 0
var hp: float = 100.0
var max_hp: float = 100.0
var radius: float = 1.0
var alive: bool = true
var game: Node = null
var cell: Vector2i = Vector2i.ZERO
var is_air_unit: bool = false
var is_building_entity: bool = false
var entity_type: String = ""
var entity_label: String = ""

func get_team() -> int:
	return team

func get_horizontal_position() -> Vector3:
	var p := global_position
	p.y = 0.0
	return p

func get_aim_position() -> Vector3:
	return global_position

func is_air() -> bool:
	return is_air_unit

func is_building() -> bool:
	return is_building_entity

func get_radius() -> float:
	return radius

func get_label() -> String:
	return entity_label

func get_cell() -> Vector2i:
	return cell

func take_damage(amount: float, source: Node = null) -> void:
	if not alive:
		return
	if amount <= 0.0:
		return
	hp -= amount
	if game != null and game.has_method("on_entity_damaged"):
		game.on_entity_damaged(self, source)
	if hp <= 0.0:
		hp = 0.0
		alive = false
		if game != null and game.has_method("on_entity_died"):
			game.on_entity_died(self, source)

func horizontal_distance_to(other: Node3D) -> float:
	var a: Vector3 = get_horizontal_position()
	var b: Vector3 = other.get_horizontal_position()
	return Vector2(a.x - b.x, a.z - b.z).length()
