"""
Which Instamart product is the ingredient? Pure functions, no network: bridge.py searches,
this decides. Tested offline against real Instamart search results (test_matcher.py).

The rule is "the same food, or nothing". A cart with a wrong item is worse than a line saying
"not on Instamart right now", so:

  1. The ingredient is reduced to the words that name the food: "1 medium diced red onion" ->
     onion (red is a preference, not a different food); "marinated artichoke hearts" ->
     artichoke heart. Cooking words (diced, minced, marinated...) never decide a match.
  2. Every food word left must be in the product name, whole word, or a known synonym
     (dhaniya = coriander, curd = yogurt, kaju = cashew...).
  3. The product may not name any other food: "cream" never buys ice cream or cream cheese,
     "onion" never buys sambhar onions or onion powder, "tomato" never buys cherry tomatoes or
     ketchup, "artichoke" never buys chicken. Brand names and words in brackets (local names:
     "Onion (Pyaz)") don't count against it.
  4. Nothing non-veg unless the ingredient itself is meat, fish or egg.
  5. Of what's left, the closest name wins (preferences like unsalted, extra virgin, kashmiri
     score higher); then bridge.py picks the pack and count.
"""

import re

# ---------------------------------------------------------------------------------------------
# Words
# ---------------------------------------------------------------------------------------------

_IRREGULAR = {"leaves": "leaf", "chillies": "chilli", "chilies": "chilli", "chiles": "chilli",
              "knives": "knife", "loaves": "loaf", "halves": "half", "molasses": "molasses",
              "hummus": "hummus", "asparagus": "asparagus", "couscous": "couscous", "swiss": "swiss",
              "glass": "glass", "grass": "grass", "lemongrass": "lemongrass", "series": "series",
              "species": "species", "oats": "oat", "peas": "pea", "chips": "chip", "fries": "fry",
              "berries": "berry", "cookies": "cookie", "anise": "anise", "rice": "rice"}


def singular(word):
    if word in _IRREGULAR:
        return _IRREGULAR[word]
    if len(word) > 4 and word.endswith("ies"):
        return word[:-3] + "y"
    if word.endswith("oes"):
        return word[:-2]
    if len(word) > 4 and word.endswith(("ches", "shes", "sses", "xes")):
        return word[:-2]
    if len(word) > 3 and word.endswith("s") and not word.endswith(("ss", "us", "is")):
        return word[:-1]
    return word


# Phrases that are one food. Applied to the ingredient and to product names alike, so
# "spring onion" never matches "onion", "ice cream" never matches "cream".
PHRASES = [
    (r"spring onions?|green onions?|scallions?|hara pyaz", "scallion"),
    (r"bell peppers?|shimla mirch", "capsicum"),
    (r"all[ -]?purpose flour|refined (?:wheat )?flour|plain flour|maida", "maida"),
    (r"whole ?wheat flour|wheat atta|chakki atta|\batta\b", "atta"),
    (r"gram flour|chickpea flour|besan", "besan"),
    (r"corn ?starch|corn ?flour", "cornflour"),
    (r"icing sugar|powdered sugar|confectioners'? sugar", "icingsugar"),
    (r"brown sugar", "brownsugar"),
    (r"cottage cheese", "paneer"),
    (r"kabuli chana|garbanzo beans?|chick ?peas?|chole", "chickpea"),
    (r"ice[ -]?creams?", "icecream"),
    (r"sour cream", "sourcream"),
    (r"cream cheese", "creamcheese"),
    (r"peanut butter", "peanutbutter"),
    (r"coconut milk", "coconutmilk"),
    (r"condensed milk|milkmaid", "condensedmilk"),
    (r"milk powder|dairy whitener", "milkpowder"),
    (r"butter ?milk|chaas|chaach", "buttermilk"),
    (r"bay lea(?:f|ves)|tej ?patt?a|tejpatta", "bayleaf"),
    (r"curry lea(?:f|ves)|kadi patta|kari patta", "curryleaf"),
    (r"kas(?:u|oo)ri methi|dried fenugreek lea(?:f|ves)", "kasurimethi"),
    (r"garam masala", "garammasala"),
    (r"chaat masala", "chaatmasala"),
    (r"soy ?a? sauce|soya sauce", "soysauce"),
    (r"chil+i(?:es)? flakes?|red chil+i flakes?|pepper flakes|crushed red pepper", "chilliflake"),
    (r"black pepper(?:corns?)?|kali mirch", "blackpepper"),
    (r"white pepper", "whitepepper"),
    (r"green chil+i(?:es)?|hari mirch", "greenchilli"),
    (r"lady ?fingers?|bhindi", "okra"),
    (r"baking soda|sodium bicarbonate|meetha soda|cooking soda", "bakingsoda"),
    (r"baking powder", "bakingpowder"),
    (r"garlic cloves?|cloves? of garlic|garlic pods?", "garlic"),
    (r"star anise", "staranise"),
    (r"red wine vinegar", "redwinevinegar"),
    (r"white wine vinegar", "whitewinevinegar"),
    (r"apple cider vinegar", "cidervinegar"),
    (r"balsamic vinegar", "balsamicvinegar"),
    (r"rice vinegar", "ricevinegar"),
    (r"sweet potato(?:es)?|shakarkandi", "sweetpotato"),
    (r"sweet corn", "corn"),
    (r"baby corn", "babycorn"),
    (r"black salt|kala namak", "blacksalt"),
    (r"rock salt|sendha namak", "rocksalt"),
    (r"pink salt|himalayan salt", "pinksalt"),
    (r"sugar[ -]free", "sugarfree"),
    (r"tomato ketchup", "ketchup"),
    (r"french fries", "fry"),
    (r"cherry tomato(?:es)?", "cherrytomato"),
    (r"sambh?a?r onions?|small onions?|shallots?|chinna vengayam", "shallot"),
    (r"white onions?", "whiteonion"),
    (r"sambh?a?r cucumbers?|madras cucumbers?|yellow cucumbers?", "yellowcucumber"),
    (r"lemon ?grass", "lemongrass"),
    (r"fish sauce", "fishsauce"),
    (r"oyster sauce", "oystersauce"),
    (r"hot sauce", "hotsauce"),
    (r"bread crumbs?|breadcrumbs?|panko", "breadcrumb"),
    (r"(?<!sweet )corn kernels?", "corn"),
]
_PHRASES = [(re.compile(r"\b(?:" + pat + r")\b"), rep) for pat, rep in PHRASES if rep]

# Local names and spellings that are the same food (one canonical word each).
SYNONYMS = {
    "cilantro": "coriander", "dhaniya": "coriander", "dhania": "coriander", "kothamalli": "coriander",
    "chili": "chilli", "chile": "chilli", "chilly": "chilli", "mirch": "chilli",
    "yoghurt": "yogurt", "curd": "yogurt", "dahi": "yogurt",
    "eggplant": "brinjal", "aubergine": "brinjal", "baingan": "brinjal",
    "elaichi": "cardamom", "elakkai": "cardamom",
    "jeera": "cumin", "zeera": "cumin",
    "haldi": "turmeric",
    "dalchini": "cinnamon",
    "laung": "clove", "lavang": "clove",
    "kaju": "cashew",
    "badam": "almond",
    "kishmish": "raisin",
    "methi": "fenugreek",
    "rai": "mustard", "sarson": "mustard",
    "saunf": "fennel",
    "ajwain": "carom",
    "hing": "asafoetida",
    "imli": "tamarind",
    "gur": "jaggery", "gud": "jaggery",
    "pudina": "mint",
    "tulsi": "basil",
    "palak": "spinach",
    "aloo": "potato", "batata": "potato",
    "pyaz": "onion", "pyaaz": "onion", "kanda": "onion",
    "tamatar": "tomato",
    "lahsun": "garlic", "lehsun": "garlic", "poondu": "garlic",
    "adrak": "ginger", "inji": "ginger",
    "nimbu": "lemon", "lime": "lemon",
    "kheera": "cucumber", "khira": "cucumber",
    "gajar": "carrot",
    "matar": "pea",
    "shrimp": "prawn",
    "courgette": "zucchini",
    "sowa": "dill", "suva": "dill", "shepu": "dill",
    "mayo": "mayonnaise",
    "parmigiano": "parmesan", "reggiano": "parmesan",
    "capsicum": "capsicum",
    "honeys": "honey",
    "yolk": "egg",
}

# Words that describe how it's cut, cooked or how much: never part of the match.
PREP = {
    "chopped", "minced", "diced", "sliced", "grated", "shredded", "crushed", "marinated", "roasted",
    "toasted", "soaked", "boiled", "cooked", "peeled", "deseeded", "seeded", "cubed", "julienned",
    "mashed", "melted", "softened", "beaten", "whisked", "rinsed", "drained", "warm", "cold", "hot",
    "finely", "roughly", "thinly", "freshly", "coarsely", "lightly", "large", "small", "medium",
    "big", "ripe", "room", "temperature", "halved", "quartered", "trimmed", "washed", "cut",
    "into", "inch", "cube", "piece", "pieces", "and", "or", "for", "the", "of", "a", "an", "to",
    "taste", "optional", "garnish", "needed", "about", "approx", "heaped", "level", "pinch",
    "handful", "bunch", "sprig", "stalk", "pod", "tbsp", "tsp", "cup", "g", "kg", "ml", "l",
    "lb", "oz", "packed", "loosely", "tightly", "divided", "plus", "more", "extra",
    "store", "bought", "homemade", "good", "quality", "best", "artisan", "canned", "tinned",
    "jarred", "frozen", "thawed", "leftover", "day", "old", "stale", "new", "raw", "whole",
}

# Preferences: score higher when the product says them, but a product without them is still
# the same food ("unsalted butter" prefers unsalted; plain butter is still butter).
SOFT = {
    "fresh", "organic", "virgin", "pure", "natural", "unsalted", "kashmiri",
    "english", "french", "italian", "greek", "plum", "roma", "kosher", "sea", "table", "fine",
    "coarse", "baby", "green", "red", "yellow", "white", "neutral", "light", "regular", "plain",
    "dried", "dry", "ground", "seed", "heart", "stick", "whole", "full", "fat", "low", "toned",
    "double", "heavy", "whipping", "cooking", "salted", "sweet", "unsweetened", "cultured",
    "hass", "nagpur", "alphonso", "basmati", "long", "grain", "thick", "thin", "hybrid", "desi",
    "country", "farm", "free", "range", "brown", "golden", "leaf", "extract",
}

# Opposites: a product with the opposite of what the ingredient says is the wrong thing.
ANTONYMS = {
    "unsalted": {"salted"}, "salted": {"unsalted"},
    "fresh": {"dried", "dry", "dehydrated", "powder"},
    "sweet": {"salted", "spicy"}, "unsweetened": {"sweetened"},
    "seed": {"powder"}, "powder": {"seed"},
}

# Words naming a food or a kind of product. If a product names one the ingredient doesn't,
# it's a different thing (cream vs ice cream, onion vs onion powder, artichoke vs chicken).
FOODS = set("""
onion tomato potato garlic ginger carrot cucumber capsicum brinjal cabbage cauliflower broccoli
spinach okra pea bean corn babycorn mushroom pumpkin gourd lettuce celery beetroot beet radish
turnip zucchini leek scallion shallot whiteonion artichoke asparagus avocado olive jalapeno
chilli greenchilli kale chive sprout yam taro drumstick jackfruit plantain banana coconut lemon
orange apple mango grape berry strawberry blueberry raspberry cherry cherrytomato pineapple
papaya guava pomegranate kiwi melon watermelon muskmelon peach pear fig date apricot prune
raisin almond cashew walnut pistachio peanut groundnut hazelnut pecan macadamia sesame flax
flaxseed chia sunflower quinoa millet ragi jowar bajra sweetpotato tapioca sabudana beans
lentil dal moong masoor urad toor arhar rajma chickpea soya soybean tofu tempeh edamame
coriander mint basil dill parsley oregano thyme rosemary sage cumin turmeric cardamom cinnamon
clove nutmeg mace fennel carom mustard fenugreek kasurimethi saffron vanilla bayleaf curryleaf
staranise anise paprika chilliflake blackpepper whitepepper pepper peppercorn garammasala
chaatmasala masala asafoetida tamarind jaggery sugar brownsugar icingsugar sugarfree salt
blacksalt rocksalt pinksalt honey syrup maple molasses stevia sweetener lemongrass
milk cream butter ghee cheese paneer yogurt buttermilk lassi sourcream creamcheese icecream
mozzarella cheddar parmesan romano gouda feta ricotta mascarpone brie emmental mayonnaise khoa
khoya condensedmilk milkpowder whey kulfi
chicken mutton lamb goat beef pork fish prawn crab lobster squid octopus egg bacon ham salami
sausage pepperoni keema meat turkey duck tuna salmon sardine mackerel anchovy seafood surimi
ketchup sauce soysauce fishsauce oystersauce hotsauce puree paste chip crisp bread bun toast
baguette breadcrumb rusk soup biscuit cookie cake chocolate cocoa shake milkshake juice drink
smoothie pickle achar mix premix flake cornflake oil vinegar redwinevinegar whitewinevinegar
cidervinegar balsamicvinegar ricevinegar seasoning spread dip candy ring bhujia namkeen noodle
pasta spaghetti penne macaroni vermicelli lasagna bar cracker wafer toffee jam jelly marmalade
essence flavour flavor extract tea coffee soap shampoo lotion facewash serum detergent cleaner
pizza burger sandwich wrap roll pie tart muffin cereal muesli granola oat flour maida atta besan
cornflour semolina suji rava poha rice idli dosa chutney gravy curry nugget tikka kebab momo
stock broth bouillon makhana popcorn topping filling instant ready marinade bakingsoda
bakingpowder yeast gelatin agar custard pudding dessert halwa barfi ladoo sweet mithai jalebi
gulab jamun rasgulla cutlet samosa kachori pakora bhaji fry patty
seed powder granule cube ice wine beer vodka rum whisky gin liqueur
tandoori peri schezwan szechuan chipotle mexican cheesy sriracha wasabi tikka makhani
freshener mouth breath gum chewing
yellowcucumber greek fruit lychee rose flavoured flavored salted smoked coated candied
lite superlite sodium paan betel sip caramel mocha butterscotch kesar strawberry mango vanilla chocolate
""".split())

# The cart is food only. A product with one of these words never goes in, whatever was asked
# ("cream" is never a face cream; typing "soap" into the list buys nothing).
NON_FOOD = set("""
face body skin hair lip shaving moisturiser moisturizer moisturising moisturizing sunscreen spf
toothpaste toothbrush cleanser facewash bodywash handwash conditioner shampoo deodorant perfume
fragrance dishwash detergent cleaner disinfectant polish soap lotion serum niacinamide kojic
retinol hyaluronic balm ointment antiseptic medicated medicine tablet capsule syrup diaper nappy
sanitary pad tampon beauty cosmetic makeup fairness whitening spot acne tissue napkin wipe
toy pet dog cat litter battery bulb candle agarbatti incense mosquito repellent insecticide
foil wrap cling bag garbage plate cup glass straw kitchenware utensil scrubber sponge
broom jhadu jharu jhaadu jhaddu mop pocha wiper squeegee duster dustpan dustbin brush bucket hanger
""".split()) - {"syrup", "cup", "glass", "wrap"}

# Non-veg foods: a product naming one is only bought when the ingredient names one too.
NON_VEG = {"chicken", "mutton", "lamb", "goat", "beef", "pork", "fish", "prawn", "crab", "lobster",
           "squid", "octopus", "egg", "bacon", "ham", "salami", "sausage", "pepperoni", "keema",
           "meat", "turkey", "duck", "tuna", "salmon", "sardine", "mackerel", "anchovy", "seafood",
           "surimi", "gelatin", "fishsauce", "oystersauce"}

FRESH_HERBS = {"mint", "coriander", "basil", "dill", "parsley", "thyme", "rosemary", "sage",
               "scallion", "curryleaf", "lemongrass", "chive"}

# Words that are fine on a product whatever the ingredient (packaging, grading, marketing).
NEUTRAL = {"fresh", "organic", "premium", "pure", "natural", "select", "selected", "farm", "farms",
           "pack", "pouch", "jar", "bottle", "tin", "can", "box", "combo", "value", "family",
           "economy", "super", "saver", "best", "classic", "original", "regular", "special", "gold",
           "daily", "everyday", "home", "style", "kitchen", "chef", "imported", "local", "desi",
           "certified", "handpicked", "hand", "picked", "graded", "sorted", "cleaned", "washed",
           "approx", "pc", "pcs", "piece", "nos", "unit", "units", "per", "kg", "gm", "g", "ml",
           "ltr", "litre", "big", "large", "medium", "small", "mini", "jumbo", "whole", "split",
           "peeled", "cut", "sliced", "diced", "chopped", "ready", "fresho", "leaf", "pasteurised",
           "pasteurized", "indian", "brand", "basic", "popular", "essential", "harvest"}

# Some products are the food in another form that's still right for the ingredient.
ALLOWED_EXTRA = {
    "garlic": {"peeled"},
    "ginger": {"root"},
    "heart": {"artichoke"},
    "artichoke": {"heart", "brine", "marinated"},
    "cream": {"whipping", "cooking", "fresh", "low", "fat"},
    "butter": {"salted", "unsalted", "table", "white", "cooking"},
    "baguette": {"bread", "french"},
    "olive": {"oil", "pomace", "virgin", "extra", "light", "pure"},
    "oil": {"olive", "virgin", "extra", "pomace", "refined", "filtered", "cold", "pressed",
            "kachi", "ghani"},
    "milk": {"toned", "full", "cream", "fat", "skimmed", "homogenised", "homogenized",
             "pasteurised", "pasteurized", "cow", "buffalo", "a2", "standardised"},
    "paneer": {"malai", "cream", "fresh", "low", "fat"},
    "yogurt": {"set", "plain", "thick", "probiotic", "cup"},
    "bread": {"sandwich", "milk", "white", "brown", "wheat", "multigrain", "maida", "protein",
              "loaf", "sliced"},
    "pasta": {"penne", "spaghetti", "macaroni", "fusilli", "farfalle", "linguine", "maida",
              "durum", "wheat", "elbow"},
    "stock": {"cube", "powder", "vegetable", "veg"},
    "salt": {"iodised", "iodized", "crystal", "free", "flowing", "vacuum", "evaporated"},
    "sugar": {"sulphurless", "sulphur", "refined", "crystal", "white"},
    "honey": {"raw", "wild", "forest", "multiflora", "natural"},
    "almond": {"california", "mamra", "raw"},
    "cashew": {"raw", "split", "whole", "w240", "w320", "w180", "w210"},
    "cucumber": {"english", "green", "local", "hybrid"},
    "onion": {"red", "pink", "big", "nashik"},
    "tomato": {"hybrid", "local", "country", "desi", "red", "plum", "roma"},
    "mayonnaise": {"eggless", "veg", "creamy", "classic"},
    "egg": {"white", "brown", "farm", "free", "range", "pasture", "raised", "protein"},
    "cardamom": {"green", "bold", "small"},
    "cumin": {"seed"},
    "fennel": {"seed"},
    "mustard": {"seed"},
    "coriander": {"leaf"},
    "chilli": {"red", "dry", "whole"},
    "cinnamon": {"stick", "quill"},
    "dill": {"leaf"},
    "chicken": {"curry", "cut", "boneless", "breast", "thigh", "drumstick", "leg", "wing", "keema",
                "skinless", "bone", "lollipop"},
    "mutton": {"curry", "cut", "boneless", "keema", "bone", "leg", "shoulder"},
    "vanilla": {"essence", "flavour", "flavor", "extract", "pure"},
}

_MEASURE = re.compile(r"\d+(?:[./]\d+)?\s*(?:g|gm|gms|kg|ml|l|ltr|pc|pcs|x)?\b")


def _canon(text):
    """Lower-case, phrases joined, words singular and in their canonical spelling."""
    t = (text or "").lower().replace("&", " and ")
    t = _MEASURE.sub(" ", t)
    for pattern, rep in _PHRASES:
        t = pattern.sub(rep, t)
    words = []
    for w in re.findall(r"[a-z0-9]+", t):
        if w.isdigit():
            continue
        w = singular(w)
        words.append(SYNONYMS.get(w, w))
    return words


def _strip_brackets(text):
    return re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", text or "")


# ---------------------------------------------------------------------------------------------
# The ingredient
# ---------------------------------------------------------------------------------------------

# Ingredient -> what to buy. Applied before anything else (the ingredient side only).
REWRITES = [
    (r"\b(?:lemon|lime) (?:juice|zest|wedges?|slices?)\b|\bjuice of (?:a |one |half a )?(?:lemon|lime)s?\b", "lemon"),
    (r"\borange (?:juice|zest)\b", "orange"),
    (r"\begg (?:yolks?|whites?)\b", "egg"),
    (r"\b(?:fresh )?(?:heavy|double|whipping|cooking|thick|single|light)(?: whipping)? cream\b", "fresh cream"),
    (r"\b(?:neutral|vegetable|cooking|refined|flavou?rless) oil\b", "refined oil"),
    (r"\bground (cumin|coriander|cinnamon|turmeric|cardamom|ginger|nutmeg|clove)s?\b", r"\1 powder"),
    (r"\bground black pepper\b", "black pepper"),
    (r"\b(?:red|yellow|brown|purple) onions?\b", "onion"),
    (r"\b(?:plum|roma|vine|beefsteak|heirloom|ripe) tomato(?:es)?\b", "tomato"),
    (r"\b(?:kosher|table|sea|fine|coarse|iodi[sz]ed) salt\b", "salt"),
    (r"\benglish cucumbers?\b|\bpersian cucumbers?\b|\bhothouse cucumbers?\b", "cucumber"),
    (r"\bfrench baguettes?\b", "baguette"),
    (r"\b(?:raw|whole|unsalted|roasted) (cashew|almond|walnut|peanut|pistachio)(?:s| nuts?)?\b", r"\1"),
    (r"\bcashew ?nuts?\b", "cashew"),
    (r"\b(?:green|black) cardamom(?:s| pods?)?\b", "cardamom"),
    (r"\bcinnamon sticks?\b|\bcinnamon quills?\b", "cinnamon"),
    (r"\bcumin seeds?\b", "cumin seed"),
    (r"\bsugar or honey\b", "sugar"),
    (r"\bhoney or sugar\b", "honey"),
    (r"\bkashmiri (?:red )?chil+i(?:es)? powder\b|\bdeggi mirch\b", "kashmiri chilli powder"),
    (r"\bred chil+i(?:es)? powder\b|\bchil+i(?:es)? powder\b|\bcayenne(?: pepper)?\b", "chilli powder"),
    (r"\b(?:fresh )?dill(?: weed| leaves| sprigs?)?\b", "fresh dill"),
    (r"\b(?:fresh )?(coriander|cilantro|mint|basil|parsley) (?:leaves|sprigs?)\b", r"\1"),
    (r"\bfresh (coriander|cilantro|mint|basil|parsley|ginger|garlic)\b", r"\1"),
    (r"\bmarinated artichoke(?: hearts?)?\b|\bartichoke hearts?\b", "artichoke"),
    (r"\b(?:fresh |grated |shredded )?(parmesan|romano|mozzarella|cheddar|feta|ricotta)(?: cheese)?\b", r"\1 cheese"),
    (r"\ball[ -]purpose flour\b", "maida"),
    (r"\bscallions?\b|\bgreen onions?\b", "spring onion"),
    (r"\bminced garlic\b", "garlic"),
    (r"\bfresh paneer\b", "paneer"),
    (r"\bunsalted butter\b", "unsalted butter"),
    (r"^cream$", "fresh cream"),
    (r"^vanilla$", "vanilla extract"),          # a recipe's bare "Vanilla" is the extract, never ice cream
    (r"\bvanilla (?:extract|essence)\b|\bpure vanilla\b", "vanilla extract"),
    (r"\b(?:plain |natural |thick |set )?(?:yogh?urt|curd|dahi)\b(?! cheese)", "yogurt"),
]
_REWRITES = [(re.compile(p), r) for p, r in REWRITES]

# What to search on Instamart when the plain words would search badly.
SEARCH_AS = {
    "refined oil": "sunflower oil",
    "fresh cream": "fresh cream",
    "kashmiri chilli powder": "kashmiri chilli powder",
    "yogurt": "curd",
}

# Ingredients that are a choice of products, not one word: (any of these foods) + required words.
ANY_OF = {
    "refined oil": ({"sunflower", "refined", "vegetable", "rice", "canola", "groundnut", "soyabean",
                     "soybean", "safflower"}, {"oil"}),
    # The bottle, not a vanilla-flavoured food ("French Vanilla" is ice cream).
    "vanilla extract": ({"extract", "essence", "flavour", "flavor"}, {"vanilla"}),
}


_AMOUNT = re.compile(r"^\s*(?:[\d/.½¼¾-]+\s*)+(?:(?:cups?|tbsps?|tablespoons?|tsps?|teaspoons?|g|gm|grams?|kg|ml|l|"
                     r"litres?|cloves?|pieces?|inch(?:es)?|pinch(?:es)?|sprigs?|stalks?|bunch(?:es)?|cans?|packs?|"
                     r"medium|large|small|whole)\b\s*)*")


class Ingredient:
    """What the cart needs for one grocery line, ready to compare with product names."""

    def __init__(self, name):
        raw = (name or "").lower().strip()
        # A whole recipe line works too: "3 cloves minced garlic" -> "minced garlic".
        text = _AMOUNT.sub("", raw)
        for pattern, rep in _REWRITES:
            text = pattern.sub(rep, text)
        text = re.sub(r"\s+", " ", text).strip()
        self.name = raw
        self.key = text
        words = [w for w in _canon(text) if w not in PREP]
        self.any_of = None
        if text in ANY_OF:
            choices, must = ANY_OF[text]
            self.any_of = {SYNONYMS.get(singular(c), singular(c)) for c in choices}
            self.required = set(must)
            self.soft = set()
        else:
            self.required = {w for w in words if w not in SOFT}
            self.soft = {w for w in words if w in SOFT}
            if not self.required and self.soft:          # "green" alone: it's the food
                self.required, self.soft = self.soft, set()
        self.words = set(words)
        # Search wide ("fresh dill" -> "dill"); the match itself still prefers fresh.
        search = []
        for w in re.findall(r"[a-z]+", text):
            if w not in PREP and w != "fresh" and w not in search:
                search.append(w)
        self.search = SEARCH_AS.get(text) or " ".join(search) or raw
        self.non_veg = bool(self.words & NON_VEG)
        self.food = not (self.words & NON_FOOD)
        allowed = set()
        for w in self.words:
            allowed |= ALLOWED_EXTRA.get(w, set())
        self.allowed = allowed

    def __repr__(self):
        return f"Ingredient({self.name!r} -> need {sorted(self.required)}, prefer {sorted(self.soft)}, search {self.search!r})"


# ---------------------------------------------------------------------------------------------
# Matching
# ---------------------------------------------------------------------------------------------

def _is_non_veg(product):
    for v in product.get("variations") or []:
        tag = str(v.get("vegClassifier") or "").upper().replace("-", "").replace("_", "")
        if tag in ("NONVEG", "NONVEGETARIAN", "EGG", "EGGETARIAN", "CONTAINSEGG"):
            return True
    return False


def judge(product, ing):
    """(ok, score, why). ok False means it's a different food from the ingredient."""
    name = product.get("displayName") or ""
    full = set(_canon(name))
    for v in product.get("variations") or []:
        full |= set(_canon(v.get("displayName") or ""))
    outside = set(_canon(_strip_brackets(name)))
    if full & NON_FOOD:
        return False, 0, "not food"
    brand = set(_canon(product.get("brand") or ""))
    # 2. every food word of the ingredient is on the product
    missing = {w for w in ing.required if w not in full}
    if missing:
        return False, 0, "missing " + ",".join(sorted(missing))
    if ing.any_of is not None and not (full & ing.any_of):
        return False, 0, "not one of " + ",".join(sorted(ing.any_of))
    # 3. and it names no other food
    extra = {w for w in full - brand - ing.words - ing.allowed - NEUTRAL if w in FOODS}
    if ing.any_of is not None:
        extra -= ing.any_of
    if extra:
        return False, 0, "also " + ",".join(sorted(extra))
    for w in ing.words:
        clash = ANTONYMS.get(w, set()) & outside
        if clash:
            return False, 0, f"{w} vs " + ",".join(sorted(clash))
    # A fresh herb comes from the produce shelf, not a sweet named after it ("Tic Tac Mint").
    if ing.required and ing.required <= FRESH_HERBS and not (
            "fruits and vegetables" in (product.get("brand") or "").lower()
            or outside & {"leaf", "fresh", "bunch", "sprig", "organic", "herb"}):
        return False, 0, "not the fresh herb"
    # 4. nothing non-veg for a veg ingredient
    if not ing.non_veg and (_is_non_veg(product) or (outside - brand) & NON_VEG):
        return False, 0, "non-veg"
    # 5. closest name: preferences it shares, minus words it adds
    others = outside - brand - ing.words - NEUTRAL
    score = 2 * len(ing.soft & full) - 0.1 * len(others)
    return True, score, ""


def candidates(products, ing):
    """In-stock products that are this ingredient, best first: [(score, product)]."""
    out = []
    for p in products:
        if not (p.get("inStock", True) and p.get("isAvail", True)):
            continue
        if not any(v.get("isInStockAndAvailable") for v in p.get("variations") or []):
            continue
        ok, score, _ = judge(p, ing)
        if ok:
            out.append((score, p))
    out.sort(key=lambda sp: -sp[0])
    return out
