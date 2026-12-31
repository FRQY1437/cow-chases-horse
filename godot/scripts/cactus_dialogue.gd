class_name CactusDialogue
extends RefCounted

const STRANGER := 1
const FOLLOW_UP := 2
const OVERHEAT := 5
const LINES := [
	"",
	"星星不认识你",
	"但群星正簇拥着你",
	"施欲侵，理欲治",
	"坚持会有兴趣",
	"小马同学，冰箱制热",
	"回调牛头",
	"终极炫牛逼",
	"B鸟原来是飞牛，找孝鹅专家处理一下",
	"很简单的道理，原版49种伪人掌，后面忘了",
	"明天的明天就是现在",
]


static func is_valid(id: int) -> bool:
	return id > 0 and id < LINES.size()


static func pick(unlocked: Dictionary) -> int:
	var unseen: Array[int] = []
	for id in range(1, LINES.size()):
		if id == FOLLOW_UP and not unlocked.has(STRANGER):
			continue
		if not unlocked.has(id):
			unseen.append(id)
	if not unseen.is_empty():
		return unseen.pick_random()
	return randi_range(1, LINES.size() - 1)
