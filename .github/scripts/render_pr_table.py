#!/usr/bin/env python3
"""Render the per-account access verdicts as one PR comment.

The counterpart of the cost table in the application repos. There the question
is what a change costs; here it is who it lets in. Both are read the same way:
one table, every environment side by side, because the environments differ and
a verdict against dev says nothing about prod.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys

ORDER = {"dev": 0, "qa": 1, "uat": 2, "prod": 3}
MARK = {"ok": "ok", "overridden": "overridden", "blocked": "**blocked**"}


def load(patterns: list[str]) -> list[dict]:
    verdicts = []
    for pattern in patterns:
        for path in sorted(glob.glob(pattern)):
            try:
                with open(path, encoding="utf-8") as fh:
                    verdicts.append(json.load(fh))
            except (OSError, json.JSONDecodeError) as exc:
                print(f"render_pr_table: skipping {path}: {exc}", file=sys.stderr)
    return sorted(verdicts, key=lambda v: ORDER.get(v.get("environment"), 99))


def render(verdicts: list[dict]) -> str:
    if not verdicts:
        return "_No access assessment was produced for this change._"

    lines = [
        "### Account access assessment",
        "",
        "| account | repositories | plan subjects | apply subjects | verdict |",
        "|---|---:|---:|---:|---|",
    ]
    for v in verdicts:
        subs = v.get("subjects") or {}
        lines.append(
            f"| `{v.get('environment')}` "
            f"| {len(v.get('repositories') or [])} "
            f"| {len(subs.get('plan') or [])} "
            f"| {len(subs.get('apply') or [])} "
            f"| {MARK.get(v.get('verdict'), v.get('verdict'))} |"
        )

    # The subjects themselves, not just the counts. A count going from 2 to 3
    # tells you something changed; only the list tells you what.
    lines += ["", "<details><summary>Who can assume each role</summary>", ""]
    for v in verdicts:
        lines.append(f"**{v.get('environment')}**")
        lines.append("")
        subs = v.get("subjects") or {}
        for role in ("plan", "apply"):
            for s in subs.get(role) or []:
                lines.append(f"- `{role}` — `{s}`")
        lines.append("")
    lines.append("</details>")

    notes = [
        f"- **{v['environment']}** — {reason}"
        for v in verdicts
        for reason in v.get("reasons", [])
        if v.get("verdict") != "ok"
    ]
    if notes:
        lines += ["", "**Notes**", ""] + notes

    if any(v.get("verdict") == "blocked" for v in verdicts):
        lines += [
            "",
            "> A trust rule was broken. Either narrow what this change grants, or "
            "add the `trust-approved` label so the widening is a deliberate, "
            "recorded act.",
        ]

    lines += [
        "",
        "<sub>Subjects are derived from the tfvars exactly as `locals.tf` derives "
        "them, so this check needs no AWS credentials. It is the list of GitHub "
        "identities allowed to change the account.</sub>",
    ]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("verdicts", nargs="+", help="verdict JSON files or globs")
    p.add_argument("--out", default="pr-comment.md")
    args = p.parse_args()

    body = render(load(args.verdicts))
    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as fh:
        fh.write(body + "\n")
    print(body)
    return 0


if __name__ == "__main__":
    sys.exit(main())
