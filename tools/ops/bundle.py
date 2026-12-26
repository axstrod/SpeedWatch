"""Describes the shape of the BUILD secret without showing any of its contents."""
import os, re

NAMES = ("CODEMAGIC_API_TOKEN", "CLOUDFLARE_API_TOKEN", "CLOUDFLARE_ACCOUNT_ID", "SUPABASE_ACCESS_TOKEN")


def kind(word):
    if word.upper().strip(":=") in NAMES:
        return "name " + word.upper().strip(":=")
    if word.startswith("sbp_"):
        return "Supabase-style key"
    if re.fullmatch(r"[0-9a-f]{32}", word):
        return "32 hex digits (Cloudflare account id style)"
    return f"{len(word)} characters" + (", letters only" if word.isalpha() else "")


if __name__ == "__main__":
    for n, line in enumerate(os.environ["BUILD"].splitlines(), 1):
        print(f"line {n}:", " | ".join(kind(w) for w in re.split(r"[\s=:]+", line.strip()) if w) or "blank")
