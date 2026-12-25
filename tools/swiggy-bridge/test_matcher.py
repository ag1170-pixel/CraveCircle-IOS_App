"""
Matcher tests: python3 -m unittest tools/swiggy-bridge/test_matcher.py  (no network)

Two kinds:
  * Real Instamart search results (fixtures/instamart-search-corpus.json, captured from Swiggy
    MCP search_products at one address, 2026-12-03): what the cart would get for each search.
  * Single product names: same food or not.
"""

import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import bridge   # noqa: E402
import matcher  # noqa: E402

CORPUS = json.load(open(os.path.join(HERE, "fixtures", "instamart-search-corpus.json")))


def pick(query, mode="value", need=None):
    """The product name the cart would get for `query` from its captured search, or None."""
    ing = matcher.Ingredient(query)
    products = CORPUS.get(ing.search) or CORPUS[query]
    variation, _ = bridge.best_match(products, ing, need, mode)
    return variation.get("displayName") if variation else None


def same(query, name, brand=""):
    ok, _, _ = matcher.judge({"displayName": name, "brand": brand, "variations": []}, matcher.Ingredient(query))
    return ok


class RealSearches(unittest.TestCase):
    # query -> a word the picked product's name must contain, or None for "not on Instamart"
    # (the right product exists but was out of stock, or Instamart doesn't sell it).
    EXPECTED = {
        "tomato": "Tomato",
        "plum tomato": "Tomato",
        "cherry tomato": "Cherry Tomato",
        "red onion": "Onion",
        "onion": "Onion",
        "garlic": "Garlic",
        "mayonnaise": "Mayonnaise",
        "parmesan cheese": "Parmesan",
        "olive oil": "Olive Oil",
        "extra virgin olive oil": "Extra Virgin Olive Oil",
        "vinegar": "Vinegar",
        "salt": "Salt",
        "almond": "Almond",
        "milk": "Milk",
        "paneer": "Paneer",
        "cashew": "Cashew",
        "green cardamom": ("Cardamom", "Elaichi"),   # elaichi is green cardamom
        "bay leaf": "Bay Leaf",
        "cinnamon stick": "Cinnamon",
        "unsalted butter": ("Unsalted Butter", "Butter - Unsalted"),
        "butter": "Butter",
        "neutral oil": "Sunflower",
        "cumin seeds": "Cumin",
        "kashmiri red chili powder": "Kashmiri",
        "coriander powder": "Coriander Powder",
        "garam masala": "Garam Masala",
        "sugar": "Sugar",
        "honey": "Honey",
        "heavy cream": None,                   # searched as "fresh cream": out of stock at capture
        "kasuri methi": "Kasuri Methi",
        "coconut milk": "Coconut Milk",
        "egg": "Egg",
        "lemon": "Lemon",
        "mozzarella cheese": "Mozzarella",
        "peanut butter": "Peanut Butter",
        "soy sauce": "Soy",
        "chickpeas": "Kabuli Chana",
        "potato": "Potato",
        "sweet potato": "Sweet Potato",
        "corn": "Corn",
        "capsicum": "Capsicum",
        "mushroom": "Mushroom",
        "oregano": "Oregano",
        "chili flakes": "Chilli Flakes",
        "vanilla extract": "Vanilla",
        "baking powder": "Baking Powder",
        "all purpose flour": "Maida",
        "rice": "Rice",
        "pasta": "Pasta",
        "cheese": "Cheese",
        "cream": None,                         # same search; never a face cream
        "bread": "Bread",
        "yogurt": "Curd",                      # searched as "curd"
        # Not on Instamart there (or out of stock at capture): never a stand-in.
        "marinated artichoke heart": None,     # was "Meatigo Marinated Chicken"
        "artichoke": None,
        "romano cheese": None,                 # parmesan is a different cheese
        "french baguette": None,
        "baguette": None,
        "sour cream": None,                    # was ice cream / cream cheese
        "english cucumber": None,              # out of stock
        "cucumber": None,                      # only sambhar (yellow) cucumber in stock
        "red wine vinegar": None,              # was rice vinegar
        "dill": None,                          # only a dill tzatziki dip
        "ginger": None,                        # out of stock
        "fresh cream": None,                   # out of stock
        "vegetable stock": None,
        "spring onion": None,                  # out of stock
        "coriander": None,                     # out of stock (mixed bunches are not coriander)
        "mint": None,                          # only mint sweets in stock
        "green chilli": None,                  # out of stock
        "spinach": None,
        "basil": None,
    }

    def test_every_capture_has_an_expectation(self):
        missing = [q for q in CORPUS if q not in self.EXPECTED and q not in OTHER_SEARCHES]
        self.assertEqual(missing, [], "add these captured searches to EXPECTED")

    def test_picks(self):
        for query, want in self.EXPECTED.items():
            for mode in ("value", "quality"):
                with self.subTest(query=query, mode=mode):
                    got = pick(query, mode)
                    if want is None:
                        self.assertIsNone(got)
                    else:
                        self.assertIsNotNone(got, f"nothing for {query}")
                        wants = want if isinstance(want, tuple) else (want,)
                        self.assertTrue(any(w.lower() in got.lower() for w in wants), f"{got!r} is none of {wants}")

    def test_never_a_different_food_anywhere(self):
        """Over every captured search, nothing chosen names a food the ingredient doesn't."""
        forbidden = {
            "sour cream": ["ice", "cheese", "chip"], "red onion": ["sambhar", "spring", "powder"],
            "tomato": ["cherry", "ketchup", "puree"], "marinated artichoke heart": ["chicken"],
            "red wine vinegar": ["rice"], "milk": ["coconut", "chocolate", "powder"],
            "butter": ["peanut", "garlic", "spread"], "cream": ["face", "moistur", "ice"],
            "mint": ["tic tac", "paan", "gum"], "cucumber": ["sambhar"], "yogurt": ["mango", "berry"],
            "cashew": ["salted", "flavoured"], "garlic": ["paste", "bread"],
        }
        for query, words in forbidden.items():
            name = (pick(query) or "").lower()
            for word in words:
                self.assertNotIn(word, name, f"{query} -> {name}")


# Searches captured for the ingredient's search term rather than as an ingredient themselves.
OTHER_SEARCHES = {"curd", "sunflower oil", "kashmiri chilli powder", "cardamom", "cinnamon", "maida",
                  "dill leaves", "coriander leaves", "chicken", "ice cream", "fresh cream"}


class SameFood(unittest.TestCase):
    CASES = [
        # (ingredient, product, brand, same food?)
        ("marinated artichoke hearts", "Meatigo Everyday Marinated Chicken", "Meatigo", False),
        ("marinated artichoke hearts", "Artichoke Hearts in Brine", "Del Monte", True),
        ("sour cream", "Amul Ice Cream - Vanilla", "Amul", False),
        ("sour cream", "D'lecta Cream Cheese", "D'lecta", False),
        ("sour cream", "Amul Fresh Cream", "Amul", False),
        ("sour cream", "Lay's Sour Cream & Onion Chips", "Lay's", False),
        ("sour cream", "Amul Sour Cream", "Amul", True),
        ("1 medium diced red onion", "Peeled Sambhar Onion (Uritha Sambar Vengayam)", "", False),
        ("red onion", "Onion (Pyaz)", "Fruits and Vegetables", True),
        ("onion", "Spring Onion", "", False),
        ("onion", "Catch Onion Powder", "Catch", False),
        ("onion", "Onion, Tomato & Potato Combo", "", False),
        ("2 cups tomatoes", "Cherry Tomato", "", False),
        ("tomato", "Tomato - Hybrid", "Fruits and Vegetables", True),
        ("tomato", "Kissan Fresh Tomato Ketchup", "Kissan", False),
        ("tomato", "Tomato Puree", "Del Monte", False),
        ("red wine vinegar", "Ong's Rice Vinegar", "Ong's", False),
        ("red wine vinegar", "Borges Red Wine Vinegar", "Borges", True),
        ("milk", "Real Thai Coconut Milk", "Real Thai", False),
        ("milk", "Amul Taaza Toned Milk", "Amul", True),
        ("milk", "Cadbury Dairy Milk Chocolate", "Cadbury", False),
        ("milk", "Amul Buttermilk", "Amul", False),
        ("milk", "Nestle Everyday Dairy Whitener", "Nestle", False),
        ("unsalted butter", "Amul Salted Butter", "Amul", False),
        ("unsalted butter", "Amul Unsalted Butter", "Amul", True),
        ("butter", "Pintola Peanut Butter", "Pintola", False),
        ("butter", "Amul Garlic & Herbs Butter", "Amul", False),
        ("3 cloves minced garlic", "Garlic (Poondu)", "Fruits and Vegetables", True),
        ("garlic", "Peeled Garlic", "Fruits and Vegetables", True),
        ("garlic", "Ginger Garlic Paste", "Smith & Jones", False),
        ("garlic", "Garlic Bread", "Modern", False),
        ("ginger", "Ginger (Inji)", "Fruits and Vegetables", True),
        ("ginger", "Dry Ginger Powder", "Catch", False),
        ("coriander", "Coriander Leaves (Dhaniya)", "Fruits and Vegetables", True),
        ("coriander", "Coriander Powder", "Catch", False),
        ("coriander", "Mint Leaves & Coriander Leaves", "Fruits and Vegetables", False),
        ("fresh cilantro", "Coriander Leaves", "Fruits and Vegetables", True),
        ("mint", "Tic Tac Mint", "Tic Tac", False),
        ("mint", "Mint Leaves (Pudina)", "Fruits and Vegetables", True),
        ("fresh dill", "Dill Leaves (Sowa)", "Fruits and Vegetables", True),
        ("fresh dill", "Dried Dill", "Keya", False),
        ("cream", "Cetaphil Moisturising Cream", "Cetaphil", False),
        ("heavy cream", "Amul Fresh Cream", "Amul", True),
        ("heavy cream", "D'lecta Dairy Whipping Cream", "D'lecta", True),
        ("heavy cream", "Amul Ice Cream", "Amul", False),
        ("cucumber", "Sambhar Cucumber (Vellarikkai)", "Fruits and Vegetables", False),
        ("english cucumber", "English Cucumber", "Fruits and Vegetables", True),
        ("yogurt", "Epigamia Mango Flavoured Yogurt", "Epigamia", False),
        ("yogurt", "Milky Mist Set Curd", "Milky Mist", True),
        ("curd", "Amul Masti Dahi", "Amul", True),
        ("greek yogurt", "Epigamia Greek Yogurt - Natural", "Epigamia", True),
        ("cashew", "Lightly Salted Roasted Flavoured Cashew", "Bazana", False),
        ("cashew nuts", "Happilo Whole Cashews", "Happilo", True),
        ("almonds", "Almond Milk", "So Good", False),
        ("almonds", "Badam Giri", "Tata Sampann", True),
        ("salt", "Black Salt (Kala Namak)", "Catch", False),
        ("salt", "Tata Salt", "Tata", True),
        ("salt", "Puro Healthy Salt (Sendha namak)", "Puro", False),
        ("salt", "Tata Salt Superlite (30% less sodium)", "Tata", False),
        ("sugar", "Sugar Free Gold", "Sugar Free", False),
        ("sugar", "Brown Sugar", "Urban Platter", False),
        ("honey", "Kellogg's Honey Oats", "Kellogg's", False),
        ("cumin seeds", "Jeera (Cumin Seeds)", "Catch", True),
        ("cumin seeds", "Cumin Powder", "Catch", False),
        ("ground cumin", "Jeera Powder", "Everest", True),
        ("kashmiri red chili powder", "Kashmiri Mirch Powder", "Catch", True),
        ("kashmiri red chili powder", "Red Chilli Whole", "Catch", False),
        ("chilli powder", "Chilli Flakes", "Snapin", False),
        ("1 tbsp neutral oil", "Fortune Sunflower Oil", "Fortune", True),
        ("1 tbsp neutral oil", "Fortune Rice Bran Oil", "Fortune", True),
        ("1 tbsp neutral oil", "Fortune Kachi Ghani Mustard Oil", "Fortune", False),
        ("1 tbsp neutral oil", "Figaro Olive Oil", "Figaro", False),
        ("olive oil", "Borges Extra Virgin Olive Oil", "Borges", True),
        ("olive oil", "Black Olives", "Figaro", False),
        ("paneer", "Amul Malai Paneer", "Amul", True),
        ("paneer", "Paneer Tikka (Ready to Cook)", "Licious", False),
        ("egg", "Eggoz Farm Fresh Eggs", "Eggoz", True),
        ("egg", "Egg Noodles", "Ching's", False),
        ("mayonnaise", "Veeba Eggless Mayonnaise", "Veeba", True),
        ("mayonnaise", "Veeba Mint Mayonnaise", "Veeba", False),
        ("lemon juice", "Lemon", "Fruits and Vegetables", True),
        ("all-purpose flour", "Refined Wheat Flour (Maida)", "Aashirvaad", True),
        ("all-purpose flour", "Besan", "Tata Sampann", False),
        ("cornstarch", "Weikfield Corn Flour", "Weikfield", True),
        ("baking soda", "Baking Powder", "Weikfield", False),
        ("chickpeas", "Kabuli Chana", "Tata Sampann", True),
        ("chickpeas", "Chickpea Flour (Besan)", "", False),
        ("bell pepper", "Green Capsicum", "Fruits and Vegetables", True),
        # Instamart's "Capsicum" broom brand went into a real cart for green bell pepper (2026-12-16).
        ("green bell pepper", "Capsicum Broom Phool Jhadu Natural Grass with Long Handle", "Capsicum", False),
        ("green bell pepper", "Green Capsicum (Pachai Kudai Milagai)", "Fruits and Vegetables", True),
        ("makhana", "Phool Makhana", "Farmley", True),
        ("eggplant", "Brinjal - Bharta", "Fruits and Vegetables", True),
        ("scallions", "Spring Onion", "Fruits and Vegetables", True),
        ("scallions", "Onion", "Fruits and Vegetables", False),
        ("chicken breast", "Licious Chicken Breast Boneless", "Licious", True),
        ("vegetable stock", "Maggi Chicken Stock Cubes", "Maggi", False),
        ("parmesan", "Old Hill Parmesan Cheese", "Old Hill", True),
        ("romano cheese", "Old Hill Parmesan Cheese", "Old Hill", False),
        ("pasta", "Disano Penne Pasta", "Disano", True),
        ("pasta", "Maggi Pazzta Instant Masala Penne", "Maggi", False),
        ("bread", "Modern Sandwich Bread", "Modern", True),
        ("bread", "Garlic Bread", "Modern", False),
        ("vanilla extract", "Vanilla Flavour Essence", "The Select Aisle", True),
        ("vanilla extract", "Amul Vanilla Ice Cream", "Amul", False),
        ("Vanilla", "Milky Mist French Vanilla", "Milky Mist", False),
        ("Vanilla", "Vanilla Flavour Essence", "The Select Aisle", True),
    ]

    def test_cases(self):
        for query, name, brand, want in self.CASES:
            with self.subTest(query=query, product=name):
                self.assertEqual(same(query, name, brand), want)


class NonVeg(unittest.TestCase):
    def test_veg_ingredient_never_gets_meat(self):
        meat = [("Licious Chicken Salami", "Licious"), ("Meatigo Everyday Marinated Chicken", "Meatigo"),
                ("Maggi Chicken Stock Cubes", "Maggi"), ("Fish Sauce", "Real Thai")]
        for query in ("marinated artichoke heart", "stock", "seasoning", "sauce", "spread", "cube"):
            for name, brand in meat:
                with self.subTest(query=query, product=name):
                    self.assertFalse(same(query, name, brand))

    def test_meat_ingredient_gets_meat(self):
        self.assertTrue(same("chicken", "Licious Chicken Curry Cut", "Licious"))
        self.assertTrue(same("chicken stock", "Maggi Chicken Stock Cubes", "Maggi"))


class Packs(unittest.TestCase):
    def test_two_cups_of_tomatoes_is_enough_tomatoes(self):
        products = CORPUS["tomato"]
        variation, count = bridge.best_match(products, "tomato", "2 cups")
        self.assertIn("tomato", variation["displayName"].lower())
        self.assertNotIn("cherry", variation["displayName"].lower())
        self.assertGreaterEqual(bridge._pack_size(variation) * count, 480)


if __name__ == "__main__":
    unittest.main()
