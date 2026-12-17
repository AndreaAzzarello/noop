"""Fork-only: `swift_fork_table_role` and the Fork.xcstrings lookup in `scan_ios`."""
import re
import unittest

import i18n_audit as audit


def role(src: str, literal: str) -> str | None:
    return audit.swift_fork_table_role(src, src.index(f'"{literal}"'), literal)


class ForkTableRoleTests(unittest.TestCase):
    def test_table_argument_value_is_not_copy(self):
        src = 'Text("Hi", tableName: "Fork")'
        self.assertEqual("value", audit.swift_fork_table_role(src, src.index('"Fork"'), "Fork"))
        src = 'String(localized: "Hi", table: "Fork")'
        self.assertEqual("value", audit.swift_fork_table_role(src, src.index('"Fork"'), "Fork"))

    def test_literal_in_fork_table_call(self):
        self.assertEqual("fork", role('Text("Hi", tableName: "Fork")', "Hi"))
        self.assertEqual("fork", role('Text(String(localized: "Hi", table: "Fork"))', "Hi"))
        self.assertEqual("fork", role('Text(on ? "A" : "B", tableName: "Fork")', "A"))

    def test_call_without_table_is_still_checked_upstream(self):
        self.assertIsNone(role('Text("Hi")', "Hi"))
        self.assertIsNone(role('Text("Hi", tableName: "Other")', "Hi"))
        self.assertIsNone(role('Text("Fork")', "Fork"))

    def test_sibling_call_table_does_not_leak(self):
        self.assertIsNone(role('Foo(Text("Hi"), bar: Text("x", tableName: "Fork"))', "Hi"))

    def test_remaining_fork_table_findings_are_truly_absent_from_fork_catalog(self):
        hardcoded, _ = audit.scan_ios()
        fork = audit.load_catalog(audit.FORK_CATALOG)
        pat = re.compile(r'(?:tableName|table):\s*"Fork"')
        leaked = [(f, n, lit) for f, n, lit in hardcoded
                  if pat.search((audit.ROOT / f).read_text().splitlines()[n - 1])
                  and audit.swift_catalog_lookup(fork, lit) is not None]
        self.assertEqual([], leaked)


if __name__ == "__main__":
    unittest.main()
