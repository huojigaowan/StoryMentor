import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("browser_runtime", HERE / "runtime.py")
runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runtime)


def command(operation="poll", **extra):
    value = {
        "type": "request", "id": "11111111-1111-4111-8111-111111111111",
        "provider": "deepSeekWeb", "operation": operation,
        "requestID": "22222222-2222-4222-8222-222222222222",
        "promptHash": "a" * 64, "prompt": "测试",
    }
    value.update(extra)
    return value


class ProtocolTests(unittest.TestCase):
    def test_validates_provider_operation_and_identifiers(self):
        self.assertEqual(runtime.validate_command(command()), (True, ""))
        self.assertEqual(runtime.validate_command(command(provider="https://evil.invalid"))[1], "invalid_provider")
        self.assertEqual(runtime.validate_command(command(promptHash="bad"))[1], "invalid_request")
        self.assertEqual(runtime.validate_command(command(operation="send", requestID="bad"))[1], "invalid_request")

    def test_open_and_probe_allow_empty_task_identifiers(self):
        open_command = command("open", requestID="", promptHash="")
        self.assertEqual(runtime.validate_command(open_command), (True, ""))
        self.assertEqual(runtime.validate_command(command("probe", requestID="", promptHash="")), (True, ""))

    def test_app_style_command_can_be_completed_with_local_transport_ids(self):
        app_style = command("poll")
        app_style.pop("type")
        app_style.pop("id")
        app_style.setdefault("sessionID", "")
        app_style.setdefault("tabURL", "")
        app_style["type"] = "request"
        app_style["id"] = "33333333-3333-4333-8333-333333333333"
        self.assertEqual(runtime.validate_command(app_style), (True, ""))

    def test_result_shape_has_no_transport_secret(self):
        value = runtime._result(command(), ok=True, status="running", response="partial")
        self.assertEqual(value["requestID"], command()["requestID"])
        self.assertEqual(value["promptHash"], "a" * 64)
        self.assertNotIn("apiKey", json.dumps(value))

    def test_profiles_are_separate_and_private(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            deep = runtime.ProviderSession("deepSeekWeb", root / "deep" / "profile", "")
            gem = runtime.ProviderSession("geminiSafari", root / "gem" / "profile", "")
            self.assertNotEqual(deep.profile, gem.profile)
            self.assertEqual(deep.origin, "https://chat.deepseek.com")
            self.assertEqual(gem.origin, "https://gemini.google.com")


if __name__ == "__main__":
    unittest.main()
