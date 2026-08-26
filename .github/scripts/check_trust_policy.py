#!/usr/bin/env python3
"""Evaluate who a change would allow to touch this AWS account.

This is the control point of the foundation repo. It is the counterpart of the
cost gate in the application repos: same shape -- run per environment, produce
a verdict, refuse when a rule is broken -- but the thing being guarded is
different. Nothing here costs money. What it grants is access.

The subject list is derived from the tfvars the same way locals.tf derives it,
so this runs with no AWS credentials at all. The gate is fully live even in a
repository that is not wired to an account.

Rules:

  no wildcard           a subject of `repo:org/*` grants the role to every
                        repository the org will ever contain
  apply is not a PR     the apply role must never trust the pull_request
                        context; that is the whole reason the roles are split
  aud is pinned         without it a token minted for another audience passes

Exit codes: 0 pass, 1 blocked. A block is overridden with --override, which
the workflow only passes when a human applied the label.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys

TRUST_FILE = "locals.tf"


def strip_comments(text: str) -> str:
    """Drop HCL comments, leaving anything inside a string literal alone."""
    out = []
    for line in text.split("\n"):
        result, i, quote = [], 0, None
        while i < len(line):
            c = line[i]
            if quote:
                if c == "\\":
                    result.append(line[i:i + 2]); i += 2; continue
                if c == quote:
                    quote = None
            elif c in "\"'":
                quote = c
            elif c == "#" or line[i:i + 2] == "//":
                break
            result.append(c)
            i += 1
        out.append("".join(result))
    return "\n".join(out)


def read_hcl_list(text: str, name: str) -> list[str]:
    """Pull a simple `name = [ "a", "b" ]` list out of a tfvars file."""
    m = re.search(rf'^\s*{name}\s*=\s*\[(.*?)\]', text, re.S | re.M)
    if not m:
        return []
    return re.findall(r'"([^"]*)"', m.group(1))


def read_hcl_scalar(text: str, name: str) -> str | None:
    m = re.search(rf'^\s*{name}\s*=\s*"([^"]*)"', text, re.M)
    return m.group(1) if m else None


def subjects(org: str, repos: list[str], envs: list[str]) -> dict:
    """Mirror of the plan_subjects / apply_subjects locals."""
    plan, apply = [], []
    for repo in repos:
        plan.append(f"repo:{org}/{repo}:pull_request")
        plan.append(f"repo:{org}/{repo}:ref:refs/heads/main")
        apply.append(f"repo:{org}/{repo}:ref:refs/heads/main")
        for env in envs:
            apply.append(f"repo:{org}/{repo}:environment:{env}")
    return {"plan": plan, "apply": apply}


def evaluate(args) -> dict:
    tfvars_path = f"environments/{args.environment}.tfvars"
    if not os.path.exists(tfvars_path):
        return {
            "environment": args.environment,
            "verdict": "blocked",
            "reasons": [f"{tfvars_path} does not exist"],
            "subjects": {"plan": [], "apply": []},
            "repositories": [],
        }

    text = open(tfvars_path, encoding="utf-8").read()
    org = read_hcl_scalar(text, "github_org") or ""
    repos = read_hcl_list(text, "trusted_repositories")
    envs = read_hcl_list(text, "trusted_environments")
    subs = subjects(org, repos, envs)

    reasons, verdict = [], "ok"

    if not org:
        verdict = "blocked"
        reasons.append("github_org is not set")

    if not repos:
        verdict = "blocked"
        reasons.append("trusted_repositories is empty: nothing could assume the roles")

    for repo in repos:
        if "*" in repo:
            verdict = "blocked"
            reasons.append(
                f"'{repo}' contains a wildcard. A subject of repo:{org}/* grants "
                "the role to every repository this organisation will ever contain."
            )
        if "/" in repo:
            verdict = "blocked"
            reasons.append(f"'{repo}' looks like org/repo; use the bare name")

    for s in subs["apply"]:
        if s.endswith(":pull_request"):
            verdict = "blocked"
            reasons.append(
                f"the apply role would trust a pull request ({s}). Splitting the "
                "roles is pointless if a PR can reach the one that changes things."
            )

    # The audience condition lives in locals.tf, not in the tfvars, so it is
    # checked once rather than per environment -- but a missing one is fatal
    # everywhere, so it is reported on every verdict.
    if os.path.exists(TRUST_FILE):
        # Comments only, stripped: locals.tf names StringLike in prose to say
        # why it is not used, and a checker that cannot tell code from a
        # comment about the code is worse than no checker.
        trust = strip_comments(open(TRUST_FILE, encoding="utf-8").read())
        if '"sts.amazonaws.com"' not in trust:
            verdict = "blocked"
            reasons.append("the aud condition is not pinned to sts.amazonaws.com")
        if "StringLike" in trust:
            verdict = "blocked"
            reasons.append(
                "locals.tf uses StringLike in a trust policy; subjects must be "
                "matched with StringEquals over an explicit list"
            )

    overridden = False
    if verdict == "blocked" and args.override:
        overridden, verdict = True, "overridden"
        reasons.append(f"overridden by {args.override}")

    if verdict == "ok" and not reasons:
        reasons.append(
            f"{len(repos)} repository(ies) trusted, "
            f"{len(subs['plan'])} plan subject(s), {len(subs['apply'])} apply subject(s)"
        )

    return {
        "environment": args.environment,
        "verdict": verdict,
        "overridden": overridden,
        "reasons": reasons,
        "github_org": org,
        "repositories": repos,
        "environments": envs,
        "subjects": subs,
    }


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--environment", required=True)
    p.add_argument("--override", help="who authorised bypassing a block")
    p.add_argument("--out", help="write the verdict as JSON here")
    args = p.parse_args()

    verdict = evaluate(args)

    if args.out:
        os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
        with open(args.out, "w", encoding="utf-8") as fh:
            json.dump(verdict, fh, indent=2)

    mark = {"ok": "PASS", "overridden": "OVERRIDDEN", "blocked": "BLOCKED"}[verdict["verdict"]]
    print(f"[{mark}] {args.environment}")
    for reason in verdict["reasons"]:
        print(f"  - {reason}")
    for role in ("plan", "apply"):
        for s in verdict["subjects"][role]:
            print(f"    {role:5} {s}")

    return 1 if verdict["verdict"] == "blocked" else 0


if __name__ == "__main__":
    sys.exit(main())
