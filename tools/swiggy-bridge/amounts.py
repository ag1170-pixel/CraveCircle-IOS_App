"""How much of a food to buy when the recipe gives a count ("4 tomatoes") or no amount at all
("tomato", from a reel that never said how much), so the cart grows with the number of people.

Only everyday foods are listed. Anything else (salt, spices, sauces) can't be weighed this way:
the bridge buys its pack once per the dish's own servings instead (see servings_count). Typical Indian home-cooking amounts, used only to choose how many
packs to buy; the cart line says "about" so nobody reads them as the recipe's own numbers.
"""
import re

# Grams one piece weighs ("2 onions", "4 eggs", "3 cloves garlic").
PIECE_GRAMS = {
    "tomato": 100, "onion": 120, "potato": 150, "sweet potato": 150, "carrot": 70,
    "capsicum": 150, "bell pepper": 150, "cucumber": 250, "brinjal": 150, "eggplant": 150,
    "beetroot": 120, "zucchini": 200, "lemon": 50, "lime": 40, "banana": 120, "apple": 180,
    "orange": 150, "mango": 250, "avocado": 200, "egg": 50, "green chili": 5, "green chilli": 5,
    "garlic": 5,   # "4 garlic" in a recipe means cloves; a head is handled below
    "ginger": 30,  # a thumb-sized piece; "inch" is handled below
}
CLOVE_GRAMS = 5      # one garlic clove
HEAD_GRAMS = 40      # one whole head of garlic
INCH_GRAMS = 10      # one inch of ginger or turmeric root
SIZE = {"small": 0.7, "medium": 1.0, "large": 1.4, "big": 1.4}

# Grams per person when the recipe gives no amount for a main ingredient.
PER_PERSON = {
    "rajma": 60, "kidney beans": 60, "rice": 80, "basmati rice": 80, "chickpeas": 60, "chana": 60,
    "kabuli chana": 60, "dal": 50, "toor dal": 50, "moong dal": 50, "masoor dal": 50,
    "chana dal": 50, "urad dal": 50, "lentils": 50, "paneer": 75, "tofu": 75, "chicken": 150,
    "mutton": 150, "fish": 150, "prawns": 120, "egg": 75, "potato": 100, "onion": 60,
    "tomato": 60, "capsicum": 40, "carrot": 40, "peas": 30, "green peas": 30, "cauliflower": 100,
    "cabbage": 80, "spinach": 80, "palak": 80, "mushroom": 60, "brinjal": 80, "pasta": 90,
    "noodles": 80, "oats": 40, "milk": 150, "curd": 50, "yogurt": 50, "cream": 25,
    "fresh cream": 25, "butter": 10, "ghee": 10, "oil": 10, "cheese": 30, "garlic": 5,
    "ginger": 5, "green chili": 3, "green chilli": 3, "lemon": 15,
}

_WORD = re.compile(r"[a-z]+")


def _lookup(table, name):
    """The longest key whose words all appear, in order, in the name: "green chili" before
    "chili"; "chana dal" before "dal". None when nothing fits."""
    words = " ".join(_WORD.findall(name.lower()))
    padded = f" {words} "
    best = None
    for key in table:
        for form in (key, key + "s", key + "es"):
            if f" {form} " in padded and (best is None or len(key) > len(best)):
                best = key
    return best


def piece_grams(name):
    key = _lookup(PIECE_GRAMS, name)
    return PIECE_GRAMS[key] if key else None


def per_person_grams(name):
    key = _lookup(PER_PERSON, name)
    return PER_PERSON[key] if key else None


_COUNT = re.compile(r"^\s*(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?)(?:\s*-\s*\d+(?:\.\d+)?)?\s*([a-z]*)")


def count_grams(name, amount, number):
    """Grams for a counted amount: "3 cloves" of garlic, "1 inch" ginger, "2 medium" onions,
    "4" eggs. None when the food or the unit is unknown. `number` parses "1 1/4"."""
    m = _COUNT.match(amount.lower())
    if not m:
        return None
    n = number(m.group(1))
    if not n:
        return None
    unit = m.group(2)
    if unit in ("clove", "cloves"):
        return n * CLOVE_GRAMS
    if unit in ("inch", "inches", "in"):
        return n * INCH_GRAMS
    if unit in ("head", "heads", "bulb", "bulbs") and _lookup({"garlic": 0}, name):
        return n * HEAD_GRAMS
    piece = piece_grams(name)
    if piece is None:
        return None
    if unit in SIZE:
        return n * piece * SIZE[unit]
    if unit in ("", "piece", "pieces", "pc", "pcs", "no", "nos", "whole"):
        return n * piece
    return None


_PACK_PIECES = re.compile(r"(\d+)\s*(?:pcs|pc|pieces|piece|nos|units|unit)\b")


def pack_pieces(variation):
    """A pack sold by count ("6 pcs", "Pack of 3 pieces"): how many pieces, else None."""
    for value in variation.values():
        if isinstance(value, str):
            m = _PACK_PIECES.search(value.lower())
            if m and int(m.group(1)) > 0:
                return int(m.group(1))
    return None
