"""Same food from two dishes is one cart line with the amounts added (never a second brand)."""
import unittest

import bridge


class SameFoodOneLine(unittest.TestCase):
    def test_mixed_fractions(self):
        self.assertEqual(bridge._base_amount("1 1/4 cups"), 300)
        self.assertEqual(bridge._base_amount("2 x 200 g"), 400)
        self.assertEqual(bridge._base_amount("1/4 cup"), 60)

    def test_two_dishes_same_cheese(self):
        names, needs = bridge._merge_same_food(
            ["1/4 cup cream cheese", "1 cup cream cheese", "0.5 cup grated parmesan cheese"],
            {"1/4 cup cream cheese": "1/4 cup", "1 cup cream cheese": "1 cup",
             "0.5 cup grated parmesan cheese": "0.5 cup"})
        self.assertEqual(names, ["1/4 cup cream cheese", "0.5 cup grated parmesan cheese"])
        self.assertEqual(needs["1/4 cup cream cheese"], "300 g")       # one cream cheese, 300 g
        self.assertEqual(needs["0.5 cup grated parmesan cheese"], "0.5 cup")   # parmesan stays its own

    def test_cream_words_are_one_cream(self):
        names, _ = bridge._merge_same_food(["1 cup heavy cream", "Cream", "fresh cream"], {})
        self.assertEqual(names, ["1 cup heavy cream"])

    def test_counts_kept_side_by_side(self):
        self.assertEqual(bridge._add_amounts(["2", "3 cloves"]), "2 + 3 cloves")

    def test_different_foods_stay_apart(self):
        names, _ = bridge._merge_same_food(["butter", "peanut butter", "milk", "coconut milk"], {})
        self.assertEqual(len(names), 4)


if __name__ == "__main__":
    unittest.main()
