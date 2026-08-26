#!/usr/bin/env python3
"""Check that the state bucket name agrees in all three places it appears.

It has to appear three times, and the repetition is not an accident:

  environments/<env>.env          the bootstrap script runs before Terraform
                                  exists, so it cannot read a tfvars file
  environments/<env>.tfvars       Terraform needs it to write the IAM policy
                                  granting access to the bucket
  backend/<env>.backend.hcl       the backend itself

A mismatch does not fail loudly. The bootstrap script would create one bucket,
the backend would try to use another, and the error surfaces as an opaque
permissions or not-found failure at `terraform init`. Cheaper to catch here.

Also verifies the state key is foundation.tfstate: application repositories
share this bucket, so a collision on the key would have one repo's state
silently overwrite another's.
"""

from __future__ import annotations

import glob
import os
import re
import sys

EXPECTED_KEY = "foundation.tfstate"


def read_env(path: str) -> dict:
    """Parse a KEY=value file, ignoring comments and blanks."""
    out = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, _, v = line.partition("=")
            out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def read_hcl_scalars(path: str) -> dict:
    """Pull `key = "value"` pairs out of a flat HCL file."""
    text = open(path, encoding="utf-8").read()
    return dict(re.findall(r'^\s*([a-z_]+)\s*=\s*"([^"]*)"', text, re.M))


def main() -> int:
    envs = sorted(
        os.path.basename(p).removesuffix(".env")
        for p in glob.glob("environments/*.env")
    )
    if not envs:
        print("check_consistency: no environments/*.env found", file=sys.stderr)
        return 1

    problems = []
    for env in envs:
        env_file = f"environments/{env}.env"
        tfvars = f"environments/{env}.tfvars"
        backend = f"backend/{env}.backend.hcl"

        missing = [p for p in (env_file, tfvars, backend) if not os.path.exists(p)]
        if missing:
            problems.append(f"{env}: missing {', '.join(missing)}")
            continue

        from_env = read_env(env_file).get("BUCKET")
        from_tfvars = read_hcl_scalars(tfvars).get("state_bucket_name")
        backend_cfg = read_hcl_scalars(backend)
        from_backend = backend_cfg.get("bucket")
        key = backend_cfg.get("key")

        names = {"env": from_env, "tfvars": from_tfvars, "backend": from_backend}
        distinct = {v for v in names.values() if v}

        if None in names.values():
            absent = [k for k, v in names.items() if v is None]
            problems.append(f"{env}: bucket name absent from {', '.join(absent)}")
        elif len(distinct) != 1:
            problems.append(
                f"{env}: bucket names disagree -> "
                + ", ".join(f"{k}={v}" for k, v in names.items())
            )
        else:
            print(f"  ok  {env}: {from_env}")

        if key != EXPECTED_KEY:
            problems.append(f"{env}: backend key is {key!r}, expected {EXPECTED_KEY!r}")

        # The region is also duplicated between the .env and the backend.
        env_region = read_env(env_file).get("REGION")
        backend_region = backend_cfg.get("region")
        if env_region and backend_region and env_region != backend_region:
            problems.append(
                f"{env}: region disagrees -> env={env_region}, backend={backend_region}"
            )

    if problems:
        print("\nPROBLEMS:", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        return 1

    print(f"\n{len(envs)} environment(s) consistent across .env, .tfvars and backend")
    return 0


if __name__ == "__main__":
    sys.exit(main())
