"""Filling the cart from the grocery list keeps what the person put in their Swiggy cart."""
import os
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor

import bridge


class FakeInstamart:
    def __init__(self, items):
        self.items, self.calls = items, []

    def call(self, tool, arguments):
        self.calls.append(tool)
        assert tool == "get_cart"
        return {"items": self.items}


def swiggy(cart_items, record):
    sw = object.__new__(bridge.Swiggy)
    sw.ours_path = os.path.join(tempfile.mkdtemp(), "user.json")
    if record is not None:
        bridge._save_private(sw.ours_path, {"ours": record})
    sw.im = FakeInstamart(cart_items)
    sw.address, sw.address_at = {"id": "home"}, time.time()
    sw.state_lock = threading.Lock()
    sw.queries, sw.needs, sw.packs, sw.etas = {}, {}, {}, {}
    sw.search_pool = ThreadPoolExecutor(max_workers=1)
    picks = {"onion": ("onion-1kg", 1), "tomato": ("tomato-500g", 2)}
    sw._match = lambda name, need, mode="value": (
        ({"spinId": picks[name][0], "skuId": picks[name][0] + "-sku"}, picks[name][1]) if name in picks else (None, 0))
    sw._apply = lambda items, not_found, skipped: sorted((i["spinId"], i["quantity"]) for i in items)
    return sw


CHIPS = {"spinId": "chips", "skuId": "chips-sku", "quantity": 3}          # added by the person in Swiggy
OLD_TOMATO = {"spinId": "tomato-500g", "skuId": "tomato-500g-sku", "quantity": 1}
OLD_GARLIC = {"spinId": "garlic", "skuId": "garlic-sku", "quantity": 1}  # ours, since ticked off


class KeepTheirCart(unittest.TestCase):
    def test_their_items_stay_ours_are_replaced(self):
        sw = swiggy([CHIPS, OLD_TOMATO, OLD_GARLIC], record=["tomato-500g", "garlic"])
        cart = sw.instamart_cart(["onion", "tomato"])
        self.assertEqual(cart, [("chips", 3), ("onion-1kg", 1), ("tomato-500g", 2)])
        self.assertEqual(bridge._load(sw.ours_path), {"ours": ["onion-1kg", "tomato-500g"]})

    def test_same_product_takes_the_larger_count(self):
        theirs = {"spinId": "onion-1kg", "skuId": "onion-1kg-sku", "quantity": 3}
        sw = swiggy([theirs], record=[])
        self.assertIn(("onion-1kg", 3), sw.instamart_cart(["onion"]))

    def test_first_cart_without_a_record_reads_nothing(self):
        sw = swiggy([OLD_TOMATO], record=None)
        self.assertEqual(sw.instamart_cart(["tomato"]), [("tomato-500g", 2)])
        self.assertEqual(sw.im.calls, [])                   # no extra Swiggy call


if __name__ == "__main__":
    unittest.main()
