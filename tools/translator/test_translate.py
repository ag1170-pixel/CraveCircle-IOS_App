"""
Translator glossary tests: python3 -m unittest tools/translator/test_translate.py  (no network)

The engines are replaced by a stand-in that records what it was asked and marks its output, so
each test checks what reaches Google and what comes back.
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import translate as T  # noqa: E402


class FakeEngine:
    def __init__(self, drop_placeholders=False):
        self.sent = []
        self.drop = drop_placeholders

    def __call__(self, text, target):
        self.sent.append(text)
        out = f"<{target}>{text}"
        if self.drop:
            out = out.replace("ZXQ1", "")
        return out


class Glossary(unittest.TestCase):
    def setUp(self):
        self.engine = FakeEngine()
        self.saved = (T._gtx_translate, T._mymemory, T._deep_translate)
        T._gtx_translate = self.engine
        T._mymemory = lambda *a: None
        T._deep_translate = lambda *a: None

    def tearDown(self):
        T._gtx_translate, T._mymemory, T._deep_translate = self.saved

    def one(self, text, target, source="en"):
        return T._translate_one(text, target, source)

    def test_a_bare_food_word_needs_no_engine(self):
        self.assertEqual(self.one("toast", "hi"), "टोस्ट")
        self.assertEqual(self.one("sage", "fr"), "sauge")
        self.assertEqual(self.engine.sent, [])

    def test_a_food_word_in_a_line_is_swapped_and_put_back(self):
        out = self.one("a pinch of sage", "hi")
        self.assertEqual(self.engine.sent, ["a pinch of ZXQ1"])
        self.assertEqual(out, "<hi>a pinch of सेज")

    def test_longest_term_first(self):
        self.assertIn("पनीर", self.one("200g cottage cheese", "hi"))
        self.assertNotIn("चीज़", self.one("200g cottage cheese", "hi"))

    def test_verbs_in_a_step_are_left_to_google(self):
        self.one("Toast the bread until golden.", "hi")
        self.one("Cook the onions until caramelised.", "mr")
        self.assertEqual(self.engine.sent, ["Toast the bread until golden.", "Cook the onions until caramelised."])

    def test_romance_languages_only_for_amount_plus_food(self):
        self.one("1 cup chicken stock", "fr")          # "bouillon de poulet" needs Google's word order
        self.one("2 slices toast", "fr")               # "de" needs Google
        self.assertEqual(self.engine.sent, ["1 cup chicken stock", "2 slices toast"])
        self.assertEqual(self.one("a pinch of sage", "fr"), "<fr>a pinch of sauge")

    def test_a_dropped_placeholder_falls_back_to_plain(self):
        self.engine.drop = True
        out = self.one("a pinch of sage", "hi")
        self.assertEqual(self.engine.sent[-1], "a pinch of sage")   # retried without the glossary
        self.assertTrue(out.endswith("a pinch of sage"))

    def test_misread_language_still_gets_the_glossary(self):
        self.assertEqual(self.one("toast", "hi", source="sv"), "टोस्ट")  # "toast mint stock sage" read as Swedish

    def test_whole_words_only_and_english_target_untouched(self):
        self.one("peppermint tea", "hi")
        self.one("1 cup stock", "en")
        self.assertEqual(self.engine.sent, ["peppermint tea", "1 cup stock"])

    def test_lists_keep_order_and_count(self):
        texts = ["toast", "", "1 tsp salt", "Toast the bread."]
        out = T.translate_texts(texts, "te")
        self.assertEqual(len(out), 4)
        self.assertEqual(out[0], "టోస్ట్")
        self.assertEqual(out[1], "")
        self.assertIn("టీస్పూన్", out[2])


if __name__ == "__main__":
    unittest.main()
