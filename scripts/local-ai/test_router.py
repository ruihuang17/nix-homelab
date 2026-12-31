import unittest

from router import compare_prompts, prompt_snapshot, stream_usage


class DiagnosticsTest(unittest.TestCase):
    def test_append_and_edit(self):
        first = {"role": "user", "content": "private"}
        second = {"role": "assistant", "content": "answer"}
        old = prompt_snapshot({"messages": [first]})
        new = prompt_snapshot({"messages": [first, second]})
        self.assertIn("shared=1 first_diff=end->assistant", compare_prompts(old, new))
        self.assertIn("shared=1 first_diff=assistant->end", compare_prompts(new, old))
        edited = prompt_snapshot({"messages": [dict(first, content="changed"), second]})
        self.assertIn("shared=0 first_diff=user->user", compare_prompts(new, edited))

    def test_no_payload_in_log(self):
        old = prompt_snapshot({"messages": []})
        new = prompt_snapshot({"messages": [{"role": "private", "content": "private"}],
                               "tools": [{"name": "private"}], "reasoning_effort": "private"})
        self.assertEqual(compare_prompts(old, new),
                         "messages=0->1 shared=0 first_diff=end->other changed=tools,reasoning_effort")

    def test_final_usage(self):
        tail = bytearray(b'partial\n\ndata: {"usage": {"prompt_tokens": 42, '
                         b'"prompt_tokens_details": {"cached_tokens": 30}}}\n\ndata: [DONE]\n\n')
        self.assertEqual(stream_usage(tail), (42, 30))
        for invalid in (b"", b'data: {"usage":null}', b'data: {"usage":', b'data: [DONE]'):
            self.assertIsNone(stream_usage(invalid))


if __name__ == "__main__":
    unittest.main()
