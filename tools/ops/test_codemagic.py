#!/usr/bin/env python3
"""Checks that a build is refused when it would eat into the spare minutes."""
import contextlib, io
import codemagic as c

sent = []
c.app = lambda: {"id": "a"}
c.call = lambda method, path, body=None: sent.append(path) or {}


def starts(month, workflow="tests"):
    sent.clear()
    c.month_builds = lambda a: month if month is None else ([], month)
    with contextlib.redirect_stdout(io.StringIO()):
        try:
            c.start(workflow, "main")
        except SystemExit:
            assert not sent
            return False
    assert len(sent) == 1
    return True


T = ("tests", "finished", True, 10)
assert starts([T, ("premium", "finished", True, 200)])             # 210 + 10 = 220
assert not starts([T, ("premium", "finished", True, 201)])         # 211 + 10
assert not starts([T, ("premium", "canceled", True, 195), ("tests", "building", False, 1)])  # running one counts as 10
assert not starts([("premium", "finished", True, 205)], "new")     # unknown workflow counts as 20
assert starts([])
assert not starts(None)                                            # minutes unknown
print("build limit: ok")
