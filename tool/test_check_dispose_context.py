import tempfile
import unittest
from pathlib import Path

from check_dispose_context import check

BAD_DIRECT = """
class _S extends State<W> {
  @override
  void dispose() {
    final a = context.read<AuthCubit>().state;
    super.dispose();
  }
}
"""

BAD_HELPER = """
class _S extends State<W> {
  void _updatePresence() {
    final a = context.read<AuthCubit>().state;
  }

  @override
  void dispose() {
    _updatePresence();
    super.dispose();
  }
}
"""

GOOD = """
class _S extends State<W> {
  late final AuthCubit _authCubit;

  @override
  void initState() {
    super.initState();
    _authCubit = context.read<AuthCubit>();
  }

  void _updatePresence() {
    final a = _authCubit.state;
  }

  @override
  void dispose() {
    _updatePresence();
    super.dispose();
  }
}
"""


class CheckDisposeContextTest(unittest.TestCase):
    def _check(self, source):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "s.dart"
            path.write_text(source, encoding="utf-8")
            return check(path)

    def test_direct_lookup_in_dispose_fails(self):
        self.assertEqual(len(self._check(BAD_DIRECT)), 1)

    def test_helper_lookup_called_from_dispose_fails(self):
        problems = self._check(BAD_HELPER)
        self.assertEqual(len(problems), 1)
        self.assertIn("_updatePresence", problems[0])

    def test_cached_cubit_passes(self):
        self.assertEqual(self._check(GOOD), [])


if __name__ == "__main__":
    unittest.main()
