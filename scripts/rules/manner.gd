extends RefCounted
## How you go about a challenge says who you are, and it has its own price and its own gift.
##
## The approach is chosen before the Hand is drawn, so the player picks a way of doing it, not
## the biggest odds bar. Each aspect carries a small gift on a Success or Triumph and a small
## price on a Fail, on top of the outcome the tale writes. A Mixed result has its own costs
## already, so the manner stays out of it. Gifts don't compare (Grit, Coin, Fate, Fatigue), so
## the "best" approach depends on what you need right now, not only on your dice.
##
## A tale can give one approach its own gift or price (see docs/tale_format.md):
##   approach might: Kick the door in.
##     price: The whole street hears it (lose 1 Standing with the Guild) :: standing guild -1
## `price: none` or `gift: none` takes the aspect's default away for that approach.

const MANNERS := {
	"might": {
		"name": "By force",
		"gift": {"label": "Your blood is up (+2 Grit)", "effects": [["grit", 2]]},
		"price": {"label": "You get hurt forcing it (lose 2 Grit)", "effects": [["grit", -2]]},
	},
	"guile": {
		"name": "By wits",
		"gift": {"label": "Something sticks to your fingers (+3 Coin)", "effects": [["coin", 3]]},
		"price": {"label": "Talking your way out costs you (lose 3 Coin)", "effects": [["coin", -3]]},
	},
	"lore": {
		"name": "By knowing",
		"gift": {"label": "You learn something worth keeping (+1 Fate)", "effects": [["fate", 1]]},
		"price": {"label": "The hours slip away (1 Fatigue)", "effects": [["fatigue", 1]]},
	},
	"grace": {
		"name": "By skill",
		"gift": {"label": "Quick and clean (+1 Grit, shake off 1 Fatigue)", "effects": [["grit", 1], ["fatigue", -1]]},
		"price": {"label": "You fall badly (your best die is set aside until the Waystone)", "effects": [["exhaust_best"]]},
	},
	"ward": {
		"name": "By patience",
		"gift": {"label": "Steady as a stone (+1 Grit)", "effects": [["grit", 1]]},
		"price": {},
	},
}

## Coarse words for how an approach suits the Pouch, from the chance of a Success or better
## with a Hand not yet drawn. Highest first.
const READS := [
	{"at": 0.75, "label": "Your strength"},
	{"at": 0.5, "label": "Fair chance"},
	{"at": 0.25, "label": "A stretch"},
	{"at": 0.0, "label": "Long shot"},
]
const READ_COLORS := [Color("#4f8a3a"), Color("#7a7a2a"), Color("#c98a2e"), Color("#b8452e")]


static func read_index(chance: float) -> int:
	for i in READS.size():
		if chance >= READS[i].at:
			return i
	return READS.size() - 1


static func read_word(chance: float) -> String:
	return READS[read_index(chance)].label


static func name_of(aspect: String) -> String:
	return MANNERS.get(aspect, {}).get("name", "")


## The gift (Success or Triumph) of this approach: {label, effects}, or {} for none.
static func gift(appr: Dictionary) -> Dictionary:
	return _part(appr, "gift")


## The price (Fail) of this approach: {label, effects}, or {} for none.
static func price(appr: Dictionary) -> Dictionary:
	return _part(appr, "price")


static func _part(appr: Dictionary, key: String) -> Dictionary:
	if appr.has(key):
		return appr[key]
	return MANNERS.get(appr.get("aspect", ""), {}).get(key, {})
