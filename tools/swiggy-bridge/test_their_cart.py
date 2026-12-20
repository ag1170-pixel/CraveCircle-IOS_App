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
    sw._apply = lambda items, not_found, skipped, top_up=None: sorted((i["spinId"], i["quantity"]) for i in items)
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


class MoreServingsMorePacks(unittest.TestCase):
    def test_food_that_cant_be_weighed_grows_with_servings(self):
        sw = swiggy([], record=[])
        sw._match = lambda name, need, mode="value": ({"spinId": name, "skuId": name + "-sku"}, 1)
        cart = sw.instamart_cart(["turmeric", "tomato", "rajma"], {"rajma": "500g"}, scale={"turmeric": 2.75, "tomato": 1.25})
        self.assertEqual(cart, [("rajma", 1), ("tomato", 1), ("turmeric", 3)])

    def test_weighed_food_keeps_its_own_count(self):
        sw = swiggy([], record=[])
        sw._match = lambda name, need, mode="value": ({"spinId": name, "skuId": name + "-sku"}, 2)
        cart = sw.instamart_cart(["onion"], people={"onion": 11}, scale={"onion": 2.75})
        self.assertEqual(cart, [("onion", 2)])          # about 660 g: the pack chooser's count stands

    def test_two_dishes_add_up(self):
        sw = swiggy([], record=[])
        sw._match = lambda name, need, mode="value": ({"spinId": "jeera", "skuId": "jeera-sku"}, 1)
        # Rajma for 4 cooked for 4, chole for 2 cooked for 3: one jeera line, 1 + 1.5 -> 3 packs.
        self.assertEqual(sw.instamart_cart(["jeera", "cumin seeds"], scale={"jeera": 1.0, "cumin seeds": 1.5}),
                         [("jeera", 3)])

    def test_rounding_and_cap(self):
        self.assertEqual([bridge.servings_count(x) for x in (0.5, 1.25, 1.5, 2.75, 40)], [1, 1, 2, 3, 10])


class StockedInstamart:
    """update_cart keeps at most `stock` of each pack, like Swiggy's "That's all we have"."""
    def __init__(self, stock):
        self.stock, self.updates = stock, []

    def call(self, tool, arguments):
        if tool == "get_cart":
            return {"items": []}
        self.updates.append(arguments["items"])
        return {"items": [{"spinId": i["spinId"], "skuId": i["skuId"], "itemName": i["spinId"],
                           "quantity": min(i["quantity"], self.stock.get(i["spinId"], 99))}
                          for i in arguments["items"]]}


def product(name, *packs):
    return {"displayName": name, "variations": [
        {"spinId": spin, "skuId": spin + "-sku", "quantityDescription": size,
         "price": {"offerPrice": price}, "isInStockAndAvailable": True} for spin, size, price in packs]}


CREAM_CHEESE = [product("Amul Cream Cheese", ("amul", "180 g", 100)),
                product("Britannia Cream Cheese", ("britannia", "180 g", 110))]


def stocked(stock, products):
    sw = swiggy([], record=[])
    del sw._apply, sw._match                     # the real cart update and match
    sw.im = StockedInstamart(stock)
    sw._search = lambda query: products
    return sw


class OutOfStockTopUp(unittest.TestCase):
    def test_short_pack_is_topped_up_from_the_next_match(self):
        sw = stocked({"amul": 1}, CREAM_CHEESE)
        cart = sw.instamart_cart(["cream cheese"], {"cream cheese": "360 g"})
        got = {l["spinId"]: (l["quantity"], l["stockNote"], l["need"]) for l in cart["lines"]}
        self.assertEqual(got, {"amul": (1, "Only 1 in stock", "180 g"), "britannia": (1, None, "about 180 g")})
        self.assertEqual(len(sw.im.updates), 2)
        self.assertEqual(set(bridge._load(sw.ours_path)["ours"]), {"amul", "britannia"})

    def test_nothing_else_to_buy_says_so(self):
        sw = stocked({"amul": 1}, CREAM_CHEESE[:1])
        cart = sw.instamart_cart(["cream cheese"], {"cream cheese": "360 g"})
        self.assertEqual([(l["quantity"], l["stockNote"]) for l in cart["lines"]], [(1, "Only 1 in stock")])
        self.assertEqual(len(sw.im.updates), 1)            # no second call when there's nothing to add

    def test_counted_food_tops_up_the_missing_packs(self):
        jeera = [product("Tata Jeera", ("tata", "100 g", 50)), product("Catch Jeera", ("catch", "100 g", 55))]
        sw = stocked({"tata": 1}, jeera)
        cart = sw.instamart_cart(["jeera"], scale={"jeera": 3.0})
        self.assertEqual({l["spinId"]: l["quantity"] for l in cart["lines"]}, {"tata": 1, "catch": 2})

    def test_enough_stock_one_call(self):
        sw = stocked({}, CREAM_CHEESE)
        cart = sw.instamart_cart(["cream cheese"], {"cream cheese": "360 g"})
        self.assertEqual([(l["spinId"], l["quantity"], l["stockNote"]) for l in cart["lines"]], [("amul", 2, None)])
        self.assertEqual(len(sw.im.updates), 1)


class CountFromTheCart(unittest.TestCase):
    def test_reads_the_count_or_keeps_what_was_asked(self):
        self.assertEqual(bridge._cart_quantity({"quantity": 3}), 3)
        self.assertEqual(bridge._cart_quantity({"itemQuantity": "4"}), 4)
        self.assertEqual(bridge._cart_quantity({"itemName": "Paneer"}, asked=2), 2)   # no count: not 1
        self.assertEqual(bridge._cart_quantity({}), 1)


class AddressSelection(unittest.TestCase):
    def _sw(self, addresses, default_id=None):
        sw = object.__new__(bridge.Swiggy)
        sw.address_path = os.path.join(tempfile.mkdtemp(), "addr.json")
        sw.address = None
        sw.address_at = 0.0
        class FakeAddrServer:
            def call(self, tool, arguments):
                assert tool == "get_addresses"
                return {"addresses": addresses, "resolution": {"defaultAddressId": default_id}}
        sw.im = FakeAddrServer()
        return sw

    def test_prefers_saved_or_requested_address_and_falls_back_to_default(self):
        addrs = [
            {"id": "a1", "annotation": "Old", "addressLine": "Excello Estancia"},
            {"id": "a2", "annotation": "HOME", "addressLine": "Unnati Griham Apartments"},
        ]
        sw = self._sw(addrs, default_id="a1")
        # No preference -> Swiggy's default
        self.assertEqual(sw.list_addresses()["selectedId"], "a1")
        # Explicit selection -> saved and preferred on future calls
        sw._remember_address_id("a2")
        listed = sw.list_addresses()
        self.assertEqual(listed["selectedId"], "a2")
        self.assertEqual([a["label"] for a in listed["addresses"]], ["Old", "HOME"])
        self.assertEqual(sw._address(sw.im)["id"], "a2")
        # Removed/stale saved address -> falls back cleanly to default
        sw._remember_address_id("deleted-id")
        self.assertEqual(sw._address(sw.im)["id"], "a1")


if __name__ == "__main__":
    unittest.main()
