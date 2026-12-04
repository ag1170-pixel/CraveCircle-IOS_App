"""More people, more packs: counts and missing amounts become grams the pack chooser can use."""
import unittest

import bridge


def pack(size, price, stock=True):
    return {"quantityDescription": size, "price": {"offerPrice": price}, "isInStockAndAvailable": stock}


class EstimateNeed(unittest.TestCase):
    def test_weights_stay_as_written(self):
        self.assertEqual(bridge.estimate_need("paneer", "400g"), "400g")
        self.assertEqual(bridge.estimate_need("salt", None), None)

    def test_counts_become_grams(self):
        self.assertEqual(bridge.estimate_need("tomato", "4"), "about 400 g")
        self.assertEqual(bridge.estimate_need("onion", "2 medium"), "about 240 g")
        self.assertEqual(bridge.estimate_need("garlic", "6 cloves"), "about 30 g")
        self.assertEqual(bridge.estimate_need("ginger", "1 inch"), "about 10 g")
        self.assertEqual(bridge.estimate_need("eggs", "6"), "about 300 g")

    def test_no_amount_scales_with_people(self):
        self.assertEqual(bridge.estimate_need("tomato", None, 2), "about 120 g")
        self.assertEqual(bridge.estimate_need("tomato", None, 6), "about 360 g")
        self.assertEqual(bridge.estimate_need("rajma", None, 12), "about 720 g")

    def test_spices_stay_one_pack(self):
        self.assertEqual(bridge.estimate_need("turmeric", None, 12), None)
        self.assertEqual(bridge.estimate_need("salt", None, 6), None)
        self.assertEqual(bridge.estimate_need("chili", None, 6), None)          # chili powder, not green chili

    def test_unknown_count_unchanged(self):
        self.assertEqual(bridge.estimate_need("bay leaf", "2"), "2")

    def test_longest_name_wins(self):
        self.assertEqual(bridge.estimate_need("green chili", None, 4), "about 12 g")
        self.assertEqual(bridge.estimate_need("chana dal", None, 2), "about 100 g")


class MorePeopleMorePacks(unittest.TestCase):
    TOMATO = [pack("500 g", 30), pack("1 kg", 55)]

    def count_for(self, name, need, people, packs):
        variation, count = bridge.choose_pack(packs, bridge.estimate_need(name, need, people))
        return variation["quantityDescription"], count

    def test_tomatoes_grow_with_people(self):
        self.assertEqual(self.count_for("tomato", None, 2, self.TOMATO), ("500 g", 1))
        self.assertEqual(self.count_for("tomato", None, 12, self.TOMATO), ("1 kg", 1))     # 720 g
        self.assertEqual(self.count_for("tomato", None, 30, self.TOMATO), ("1 kg", 2))     # 1.8 kg

    def test_rajma_grows_with_people(self):
        rajma = [pack("500 g", 90)]
        self.assertEqual(self.count_for("rajma", None, 4, rajma), ("500 g", 1))           # 240 g
        self.assertEqual(self.count_for("rajma", None, 12, rajma), ("500 g", 2))          # 720 g

    def test_eggs_sold_by_count(self):
        eggs = [{"itemVariant": "6 pcs", "price": {"offerPrice": 60}, "isInStockAndAvailable": True}]
        variation, count = bridge.choose_pack(eggs, bridge.estimate_need("eggs", "12"), piece=50)
        self.assertEqual(count, 2)


class SameFoodAddsUp(unittest.TestCase):
    def test_two_dishes_estimates_add(self):
        self.assertEqual(bridge._add_amounts(["about 360 g", "200 g"]), "about 560 g")


if __name__ == "__main__":
    unittest.main()
