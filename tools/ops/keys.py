"""Lists the names of the keys GitHub gives a job, never their contents."""
import json, os, subprocess

print("PLACE", os.environ["PLACE"] or "whole repository")
print("SECRETS", *(f"{k}{'' if v else ' (empty)'}" for k, v in sorted(json.loads(os.environ["SECRETS"]).items())), sep="\n  ")
print("PLAIN VARIABLES", *sorted(json.loads(os.environ["VARS"])), sep="\n  ")
print("ENVIRONMENTS")
print(subprocess.run(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/environments", "-q",
                      '.environments[] | "  \\(.name), created \\(.created_at)"'],
                     capture_output=True, text=True).stdout)
