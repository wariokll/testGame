extends RefCounted
## Original vector equipment stamps, in an 18 x 18 coordinate system.
## The paths scale with their view; no asset files, fonts or external atlas.

const PATHS := {
	"source": [[2,9, 5,6, 8,12, 11,6, 14,12, 16,9], [4,2, 14,2], [4,16, 14,16]],
	"storage": [[2,4, 14,4, 14,14, 2,14, 2,4], [16,7, 16,11], [5,7, 5,11], [8,7, 8,11], [11,7, 11,11]],
	"load": [[8,2, 8,6], [12,2, 12,6], [5,6, 15,6, 15,9, 12,12, 8,12, 5,9, 5,6], [10,12, 10,15, 7,15]],
	"junction": [[2,8, 7,8], [11,8, 16,8], [9,10, 9,16], [6,8, 9,5, 12,8, 9,11, 6,8]],
	"fault": [[3,3, 15,15], [3,15, 15,3]],
	"switch": [[1,12, 5,12, 12,4], [13,12, 17,12]],
	"shortage": [[9,2, 17,15, 1,15, 9,2], [9,7, 9,10], [9,12, 9,13]],
	"island": [[1,9, 5,9], [7,5, 11,13], [13,9, 17,9]],
}

static func stamp(target: Array, id: String, origin: Vector2, width: float, ink: Color, pen := 1.65) -> void:
	for path in PATHS[id]:
		var points := PackedVector2Array()
		for i in range(0,path.size(),2):
			points.append(origin + Vector2(path[i],path[i+1]) * (width / 18.0))
		target.append(["stroke",points,ink,pen])
