extends RefCounted
## Central voice-line catalog.
##
## Each row joins the exact UI subtitle/transcript text ("ui") with the short
## sentence that is spoken ("speech"). The HUD always shows "ui" while the
## audio player loads the clip hashed from "speech". Add or change a row here,
## then regenerate the MP3 clips with .tools/generate_voice.cjs.

const LINES: Array = [
	{"ui": "AI 副官已就位。你只给意图，运营、造兵和微操交给我。", "speech": "副官已就位"},
	{"ui": "敌军下一波已经出动，预计一分多钟后到达。", "speech": "敌军下一波出动"},
	{"ui": "敌方总部全部被毁，我们赢了！", "speech": "一场辉煌的胜利"},
	{"ui": "总部失守……下次我会守住。", "speech": "总部失守，下次我会守住"},
	{"ui": "不行，这个指令现在执行不了。", "speech": "这个指令执行不了"},
	{"ui": "侦察确认敌方兵力不足，编队主动进攻！", "speech": "战士们，现在出击"},
	{"ui": "基地遇袭，但主力离敌方总部更近，我们换家！", "speech": "基地遇袭，我们换家"},
	{"ui": "基地遇袭，主力立刻回防！", "speech": "基地遇袭，主力回防"},
	{"ui": "基地遇袭，主力继续进攻，其余部队回防！", "speech": "基地遇袭，其余部队回防"},
	{"ui": "敌众我寡，全军撤退到集结点重整！", "speech": "敌众我寡，全军撤退"},
	{"ui": "发现可占领的特殊点，部队前往夺取。", "speech": "发现特殊点，前往夺取"},
	{"ui": "收到，进攻编队开始进攻这里！", "speech": "收到，开始进攻"},
	{"ui": "收到，在这里补一座防御塔，不调动部队。", "speech": "收到，这里补一座防御塔"},
	{"ui": "收到，集结点已设在这里并持续保留，直到你取消；新兵会优先前往集结点。", "speech": "集结点已设在这里"},
	{"ui": "收到，全员前往这里防御，并补一座防御塔！", "speech": "收到，全员回防"},
	{"ui": "收到，派出骚扰小队绕后攻击敌方建筑！", "speech": "收到，派出骚扰小队"},
	{"ui": "骚扰小队损失超过三分之一，立即撤往集结点！", "speech": "骚扰小队损失过重，撤退"},
	{"ui": "骚扰小队已撤回集结点。", "speech": "骚扰小队已撤回"},
	{"ui": "进攻已取消，全军撤往集结点！", "speech": "收到，全军撤退"},
	{"ui": "进攻已取消，兵力不足以继续推进，我下令全军撤退！", "speech": "兵力不足，全军撤退"},
	{"ui": "收到，保存兵力，全军撤退！", "speech": "收到，全军撤退"},
	{"ui": "收到，派斥候去侦察。", "speech": "收到，派斥候侦察"},
	{"ui": "收到，准备往这里扩张。", "speech": "我们正在扩张"},
	{"ui": "收到，开始补建兵营。", "speech": "开始补建兵营"},
	{"ui": "收到，全员进攻这里！后续部队也会投入进攻。", "speech": "收到，全员进攻"},
	{"ui": "进攻编队已损失，剩余部队转入防守。", "speech": "进攻编队受挫，转入防守"},
	{"ui": "战局对我的战士们太不利了", "speech": "战局对我的战士们太不利了", "heavy_loss": true},
	{"ui": "我的战士们坚持不住了", "speech": "我的战士们坚持不住了", "heavy_loss": true},
	{"ui": "我得重新集结部队", "speech": "我得重新集结部队", "heavy_loss": true},
]

static func speech_for(ui_text: String) -> String:
	for entry in LINES:
		var row: Dictionary = entry
		if String(row["ui"]) == ui_text:
			return String(row["speech"])
	return ui_text

static func heavy_loss_lines() -> Array[String]:
	var result: Array[String] = []
	for entry in LINES:
		var row: Dictionary = entry
		if bool(row.get("heavy_loss", false)):
			result.append(String(row["speech"]))
	return result
