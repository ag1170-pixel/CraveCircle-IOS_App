"""Swiggy refusing our sign-in (403 page from its front door) is told apart from an outage."""
import unittest
from unittest import mock

import bridge


class FakeBackoff:
    def check(self): pass
    def ok(self): pass


class FakeAuth:
    user_key = "u1"
    backoff = FakeBackoff()
    def access_token(self): return "token"
    def refresh(self): return False


class RefusedTests(unittest.TestCase):
    def setUp(self):
        bridge.SwiggyAccess.last_ok = bridge.SwiggyAccess.last_refused = None
        self.server = bridge.MCPServer(FakeAuth(), "im")

    def post(self, status, text):
        with mock.patch.object(bridge, "_http_json", return_value=(status, {}, text)), \
             mock.patch.object(bridge._Limiter, "acquire"), mock.patch.object(bridge._Limiter, "answered"):
            return self.server._post({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})

    def test_403_page_is_a_refusal_not_an_outage(self):
        with self.assertRaises(bridge.SwiggyRefused):
            self.post(403, "<html>Order food online</html>")
        self.assertEqual(bridge.SwiggyAccess.snapshot()["state"], "refused")

    def test_an_answer_after_a_refusal_clears_it(self):
        with self.assertRaises(bridge.SwiggyRefused):
            self.post(403, "<html></html>")
        try:
            self.post(200, '{"jsonrpc":"2.0","id":1,"result":{}}')
        except Exception:
            pass                                   # parsing the reply is not what this test checks
        self.assertEqual(bridge.SwiggyAccess.snapshot()["state"], "ok")

    def test_unknown_until_the_first_call(self):
        self.assertEqual(bridge.SwiggyAccess.snapshot(), {"state": "unknown", "lastOkAt": None, "lastRefusedAt": None})


if __name__ == "__main__":
    unittest.main()
