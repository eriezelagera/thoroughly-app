"""Check a proposed commit or PR title and optionally compare GitHub's exact readback."""

import argparse
import re


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("title")
    parser.add_argument("--actual", help="Title returned by GitHub after the write")
    args = parser.parse_args()

    match = re.fullmatch(
        r"[a-z][a-z0-9-]*(?:\([a-z0-9][a-z0-9._/-]*\))?!?: (\S(?:.*\S)?) 🐈",
        args.title,
    )
    if not match or not args.title.isprintable() or re.search("[🐈🐱😺😸😹😻😼😽🙀😿😾]", match[1]):
        parser.error("Expected a Conventional Commit with one final 🐈, e.g. 'fix(review): restore focus 🐈'")
    if args.actual is not None and args.actual != args.title:
        parser.error("GitHub title differs from the checked title")


if __name__ == "__main__":
    main()
