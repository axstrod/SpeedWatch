#!/usr/bin/env python3
"""Checks, against a pretend Apple, that a submission is complete before it can be sent."""
import contextlib, io
import asc

items, sent, state = [], [], {"build": "5", "sub": "READY_TO_SUBMIT", "draft": None}


def get(path, **query):
    if path.endswith("/build"):
        return {"data": state["build"] and {"attributes": {"version": state["build"]}}}
    if path.endswith("/subscriptionGroups"):
        return {"data": [{"id": "g"}]}
    if path.endswith("/subscriptions"):
        return {"data": [{"id": "s", "attributes": {"productId": "weekly", "state": state["sub"]}}]}
    if path.endswith("/inAppPurchasesV2"):
        return {"data": [{"id": "l", "attributes": {"productId": "lifetime", "state": "READY_TO_SUBMIT"}}]}
    if path.endswith("/versions"):
        owner = path.split("/")[-2]
        return {"data": [{"id": "v" + owner, "attributes": {"state": "PREPARE_FOR_SUBMISSION"}}] if owner != "l" else []}
    if path.endswith("/reviewSubmissions"):
        return {"data": state["draft"] and [{"id": "d", "attributes": {"state": state["draft"]}}] or []}
    if path.endswith("/items"):
        return {"data": [{"attributes": {"state": "READY_FOR_REVIEW"}, "relationships": {r: {"data": {"id": i}}}} for r, i in items]}
    return {"data": {"attributes": {"state": "WAITING_FOR_REVIEW"}}}


def call(method, path, body=None, **query):
    if path == "/v1/reviewSubmissions":
        state["draft"] = "READY_FOR_REVIEW"
        return {"data": {"id": "d"}}
    if path == "/v1/reviewSubmissionItems":
        [(relation, r)] = [x for x in body["data"]["relationships"].items() if x[0] != "reviewSubmission"]
        assert r["data"]["type"] == relation + "s"
        items.append((relation, r["data"]["id"]))
    elif method == "PATCH":
        assert body["data"]["attributes"] == {"submitted": True}
        sent.append(path)
        state["draft"] = "WAITING_FOR_REVIEW"
    else:
        return {"data": {"id": "vl"}}


asc.get, asc.call, asc.app_id = get, call, lambda: "a"
asc.versions = lambda app: {"data": [{"id": "v", "attributes": {"appVersionState": "PREPARE_FOR_SUBMISSION", "versionString": "1.0"}}]}


def works(f, *a):
    with contextlib.redirect_stdout(io.StringIO()):
        try:
            f(*a)
            return True
        except asc.ApiError:
            return False


assert not works(asc.review_submit, "5") and not sent       # no draft yet
state["build"] = None
assert not works(asc.review_draft) and not items            # no build
state.update(build="5", sub="MISSING_METADATA")
assert not works(asc.review_draft) and not items            # a product isn't ready
state["sub"] = "READY_TO_SUBMIT"
assert works(asc.review_draft) and len(items) == 4 and not sent
assert works(asc.review_draft) and len(items) == 4          # twice adds nothing
assert not works(asc.review_submit, "4") and not sent       # another build's number
gone = items.pop()
assert not works(asc.review_submit, "5") and not sent       # a product is missing
items.append(gone)
assert works(asc.review_submit, "5") and len(sent) == 1
assert not works(asc.review_submit, "5") and len(sent) == 1  # already sent
print("review submission: ok")

# An update: approved products stay out of the submission.
items.clear(); sent.clear(); state.update(draft=None, sub="APPROVED")
real = get
asc.get = lambda path, **q: ({"data": [{"id": "l", "attributes": {"productId": "lifetime", "state": "APPROVED"}}]}
                             if path.endswith("/inAppPurchasesV2") else real(path, **q))
assert works(asc.review_draft) and items == [("appStoreVersion", "v")] and not sent
assert works(asc.review_submit, "5") and len(sent) == 1
assert not works(asc.new_version, "1.2")                     # one is already being prepared
print("review of an update: ok")
