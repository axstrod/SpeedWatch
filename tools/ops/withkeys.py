#!/usr/bin/env python3
"""Runs a command with the keys it needs:  withkeys.py NAME [NAME...] -- command

John saved the Codemagic, Cloudflare and Supabase keys as "NAME: value" lines in
one GitHub secret called BUILD. A separate secret with the exact name wins.
Only the named keys reach the command.
"""
import os, re, sys

if __name__ == "__main__":
    split = sys.argv.index("--")
    names, command = sys.argv[1:split], sys.argv[split + 1:]
    env = dict(os.environ)
    bundle = dict(m.groups() for m in re.finditer(r"^\s*([A-Z_]+)[\s=:]+(\S+)\s*$", env.pop("BUILD", ""), re.M))
    missing = []
    for name in names:
        value = env.get(name) or bundle.get(name)
        if value:
            env[name] = value
        else:
            missing.append(name)
    if missing:
        sys.exit("FAILED: GitHub has no " + ", ".join(missing))
    os.execvpe(command[0], command, env)
