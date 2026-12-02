import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('random_verify', Path(__file__).parents[1] / 'random_verify.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class SignatureTests(unittest.TestCase):
    def test_exact_state_required(self):
        reference = ['00000000', '12345678', 'ffffffff']
        self.assertTrue(runner.signatures_match(reference, reference, 3))
        for index in range(3):
            corrupt = reference.copy()
            corrupt[index] = 'deadbeef'
            self.assertFalse(runner.signatures_match(corrupt, reference, 3))

    def test_truncated_or_empty_state_fails(self):
        self.assertFalse(runner.signatures_match([], [], 0))
        self.assertFalse(runner.signatures_match(['00000000'], ['00000000'], 3))
        self.assertFalse(runner.signatures_match(['00000000'], ['00000000', '12345678'], 1))


if __name__ == '__main__':
    unittest.main()
