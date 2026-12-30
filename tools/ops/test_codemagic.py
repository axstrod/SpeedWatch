#!/usr/bin/env python3
"""Checks that a build is refused when it would eat into the spare minutes."""
import contextlib, datetime, io
import codemagic as c

# The older API answers with 30 builds at a time; all of this month's must count.
month = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m")
many = [{"_id": n, "status": "finished", "workflowId": "tests", "startedAt": f"{month}-01T00:00:00+00:00",
         "finishedAt": f"{month}-01T00:02:00+00:00"} for n in range(65)]
with contextlib.redirect_stdout(io.StringIO()):
    pages = c.month_builds({"id": "a"}, lambda q: many[int(q.partition("&skip=")[2] or 0):][:30])
    stuck = c.month_builds({"id": "a"}, lambda q: many[:30])
assert len(pages[0]) == 65 and round(c.likely_total(pages[1])) == 130
assert stuck is None                                               # can't see them all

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
c.PAY_AS_YOU_GO = False
assert starts([T, ("premium", "finished", True, 200)])             # 210 + 10 = 220
assert not starts([T, ("premium", "finished", True, 201)])         # 211 + 10
assert not starts([T, ("premium", "canceled", True, 195), ("tests", "building", False, 1)])  # running one counts as 10
assert not starts([("premium", "finished", True, 205)], "new")     # unknown workflow counts as 20
assert starts([])
assert not starts(None)                                            # minutes unknown
c.PAID_MINUTES = 100
c.PAY_AS_YOU_GO = True                                             # 250 free + 100 paid, never more
assert starts([T, ("premium", "finished", True, 330)])             # 340 + 10 = 350
assert not starts([T, ("premium", "finished", True, 331)])
assert not starts(None)
c.PAY_AS_YOU_GO = False
assert not starts([T, ("premium", "finished", True, 201)])
print("build limit: ok")

log = "CompileSwift a.swift\n/x/A.swift:3:1: error: bad\nTest Case '-[T a]' passed (1 s).\nTest Case '-[T b]' failed (2 s).\n** TEST FAILED **\n" + "noise\n" * 2000
found = c.failures(log).split("-- end")[0]
assert "error: bad" in found and "[T b]' failed" in found and "TEST FAILED" in found and "passed" not in found
print("test log summary: ok")
