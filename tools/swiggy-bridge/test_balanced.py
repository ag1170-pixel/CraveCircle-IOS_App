"""Save money + quality ("balanced"): skips the lowest-quality brands among the same-food products,
then picks the lowest price among the rest. Never a different food."""
import unittest

import bridge


def prod(name, price, size="500 g"):
    return {"displayName": name, "variations": [
        {"quantityDescription": size, "price": {"offerPrice": price}, "isInStockAndAvailable": True, "spinId": name}]}


BUTTER = [prod("Amul Butter", 56), prod("Local Butter", 40),
          prod("Organic Premium Butter", 120), prod("Britannia Butter", 58)]


def pick(products, query, mode, need="100 g"):
    variation, count = bridge.best_match(products, query, need, mode)
    return (variation or {}).get("spinId"), count


class BalancedModeTests(unittest.TestCase):
    def test_three_modes_differ_as_promised(self):
        self.assertEqual(pick(BUTTER, "butter", "value")[0], "Local Butter")             # lowest price
        self.assertEqual(pick(BUTTER, "butter", "quality")[0], "Organic Premium Butter")  # premium first
        self.assertEqual(pick(BUTTER, "butter", "balanced")[0], "Amul Butter")           # good brand, fair price

    def test_two_choices_take_the_better_one_only_at_a_fair_price(self):
        fair = [prod("Local Ghee", 300), prod("Amul Ghee", 400)]       # 1.33x per gram: worth it
        steep = [prod("Local Ghee", 300), prod("A2 Organic Ghee", 900)]  # 3x per gram: too much
        self.assertEqual(pick(fair, "ghee", "balanced")[0], "Amul Ghee")
        self.assertEqual(pick(steep, "ghee", "balanced")[0], "Local Ghee")

    def test_still_the_same_food_or_nothing(self):
        self.assertEqual(pick([prod("Butter Cookies", 30), prod("Peanut Butter", 150)], "butter", "balanced"), (None, 0))

    def test_a_product_listed_twice_counts_once(self):
        twice = [prod("Double Horse Vinegar", 43), prod("Double Horse Vinegar", 43), prod("Harima Vinegar", 90)]
        self.assertEqual(len(bridge._distinct(twice)), 2)

    def test_unknown_modes_from_old_apps_shop_as_save_money(self):
        self.assertEqual(pick(BUTTER, "butter", "something-new")[0], pick(BUTTER, "butter", "value")[0])


class RealSearchesTests(unittest.TestCase):
    """The saved Instamart searches (fixtures/instamart-search-corpus.json)."""

    def setUp(self):
        import json, os
        path = os.path.join(os.path.dirname(__file__), "fixtures", "instamart-search-corpus.json")
        with open(path) as f:
            self.corpus = json.load(f)

    def test_finds_something_whenever_save_money_does(self):
        for query, products in self.corpus.items():
            if bridge.best_match(products, query, None, "value")[0]:
                self.assertIsNotNone(bridge.best_match(products, query, None, "balanced")[0], query)

    def test_never_the_lowest_quality_when_there_is_a_choice(self):
        checked = 0
        for query, products in self.corpus.items():
            found = bridge.matcher.candidates(products, bridge.matcher.Ingredient(query))
            if not found:
                continue
            top = found[0][0]
            pool = bridge._distinct([p for score, p in found if score >= top - 0.2][:6])
            grades = [bridge._quality(p) for p in pool]
            if len(pool) < 3 or min(grades) == max(grades):
                continue          # no choice, or no way to tell quality apart (eggs by the piece)
            checked += 1
            worst_ids = {v.get("spinId") for p, g in zip(pool, grades) if g == min(grades)
                         for v in p.get("variations") or []}
            variation, _ = bridge.best_match(products, query, None, "balanced")
            self.assertNotIn(variation.get("spinId"), worst_ids, query)
        self.assertGreater(checked, 5)


if __name__ == "__main__":
    unittest.main()
