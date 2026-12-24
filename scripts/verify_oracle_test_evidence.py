#!/usr/bin/env python3
"""Fail closed on incomplete database test evidence, even when SQL*Plus exits zero."""
import re
import sys
from pathlib import Path

def verify(source, log):
    expected = set(re.findall(r"aferp_test\.(?:ok|expect_code|no_error|skip)\(\s*'([A-Z]+-\d+)\b", source))
    records = re.findall(r"(?m)^\s*(PASS|FAIL|SKIP)\s+([A-Z]+-\d+)\b", log)
    passed = {case for status, case in records if status == "PASS"}
    missing = sorted(expected - passed)
    failed = [case for status, case in records if status != "PASS"]
    summaries = re.findall(r"(?m)^\s*RESULT:\s*(\d+) passed,\s*(\d+) failed,\s*(\d+) skipped\s*$", log)
    errors = re.findall(r"(?m)^\s*(?:ORA|PLS|SP2)-\d+[^\n]*", log)
    print(f"Expected unique assertions: {len(expected)}; observed passed IDs: {len(passed)}")
    print("Missing:", ", ".join(missing) or "none")
    print("Failed/skipped:", ", ".join(failed) or "none")
    print("Summary:", summaries or "MISSING")
    for error in errors[:30]:
        print(error)
    counts = tuple(sum(status == kind for status, _ in records) for kind in ("PASS", "FAIL", "SKIP"))
    return bool(expected and not missing and not failed and not errors and
                len(summaries) == 1 and tuple(map(int, summaries[0])) == counts and
                counts[1:] == (0, 0))

if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--self-test":
        src = "aferp_test.ok('ABC-01 sample',true);"
        good = "PASS  ABC-01 sample\nRESULT: 1 passed, 0 failed, 0 skipped\n"
        assert verify(src, good)
        assert not verify(src, good.split("RESULT:")[0])
        assert not verify(src, "RESULT: 0 passed, 0 failed, 0 skipped\n")
        assert not verify(src, good + "ORA-20001: error\n")
        assert not verify(src, good.replace("1 passed", "2 passed"))
        print("5 evidence-gate checks passed")
    elif len(sys.argv) == 3:
        sys.exit(0 if verify(Path(sys.argv[1]).read_text(), Path(sys.argv[2]).read_text(errors="replace")) else 1)
    else:
        sys.exit("Usage: verify_oracle_test_evidence.py SQL_FILE LOG_FILE")
