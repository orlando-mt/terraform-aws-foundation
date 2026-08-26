# terraform-aws-foundation

AWS account foundation: GitHub OIDC and the CI roles for every application
repo. State bucket bootstrapped by script.

Applied once per account, then maintained. It is the counterpart to the
application repos — `wallet-infra` and the ones that follow — which are applied
and destroyed freely. Nothing here is meant to be destroyed.

---

## What is here, and what deliberately is not

| | where | why |
|---|---|---|
| state bucket | `scripts/bootstrap-state-bucket.sh` | it is the backend Terraform stores itself in |
| GitHub OIDC provider | Terraform | |
| `terraform-plan` role | Terraform | |
| `terraform-apply` role | Terraform | |

The state bucket is the one resource that cannot be managed by the Terraform
that uses it: the backend has to exist before `terraform init` can run. Rather
than the usual dance — apply with a local backend, then `init -migrate-state` —
it is created imperatively and Terraform is never told it exists.

That has a second benefit worth more than the first: **no `terraform destroy`
in this repository can take out the backend that every other repository
depends on.** Terraform cannot destroy what is not in its state.

Everything else is Terraform, because everything else is where mistakes are
made. The trust policy in particular has to be reviewable in a diff.

## Structure

```
main.tf                      OIDC provider, and the roles via the iam module
locals.tf                    the trust policies and the permission policies
variables.tf                 the contract
outputs.tf                   the role ARNs the application repos need
backend/<env>.backend.hcl    bucket and key, key = foundation.tfstate
environments/<env>.tfvars    trusted repositories per account
environments/<env>.env       bucket name for the bootstrap script
scripts/
  bootstrap-state-bucket.sh  creates the backend; idempotent
  check_consistency.py       the bucket name agrees in all three places
```

## Bootstrapping a new account

The first apply is run by a human with administrator credentials. It has to
be: this repository creates the OIDC provider and the roles the pipeline
assumes, and on a new account neither exists yet, so there is nothing for the
workflow to assume. That ordering is a property of bootstrapping, not a
shortcut.

```bash
# 1. the backend, imperatively
./scripts/bootstrap-state-bucket.sh dev

# 2. everything else
terraform init -backend-config=backend/dev.backend.hcl
terraform apply -var-file=environments/dev.tfvars

# 3. wire the outputs into each trusted repository
terraform output -raw terraform_plan_role_arn    # -> AWS_PLAN_ROLE_ARN
terraform output -raw terraform_apply_role_arn   # -> AWS_APPLY_ROLE_ARN
```

From then on the pipeline maintains it.

The bootstrap script is safe to re-run. It creates the bucket only when
missing and re-applies every setting each time, so a bucket whose versioning
someone turned off in the console is repaired rather than left to drift.

## The trust policy is the whole point

Everything else here is plumbing. This is the security boundary:

```hcl
Condition = {
  StringEquals = {
    "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
    "token.actions.githubusercontent.com:sub" = [
      "repo:orlando-mt/wallet-infra:ref:refs/heads/main",
      "repo:orlando-mt/wallet-infra:pull_request",
    ]
  }
}
```

Three things make it work, and each of them is a way it commonly fails:

**`StringEquals` over an explicit list, never `StringLike` with a wildcard.**
A subject of `repo:orlando-mt/*` grants the role to every repository the
account will ever contain, including ones added years from now by someone who
never read this file. `trusted_repositories` rejects a `*` outright.

**`aud` is pinned.** Without it, a token minted for a different audience
would satisfy the policy.

**The two roles are split by what can run them.** `plan` trusts the
`pull_request` context and is read-only; `apply` trusts only `refs/heads/main`
and the named GitHub environments. A pull request therefore cannot reach the
role that can change anything — which is what makes it safe to run a plan
automatically on every PR.

The `trusted_subjects` output prints both lists. It is worth reading in a plan
diff: it is the answer to "who can change this account".

## Why plan is not read-only

`plan` gets `ReadOnlyAccess` plus write access to the state bucket, which
looks contradictory. It is not: with native S3 locking — Terraform 1.11, no
DynamoDB table — a plan writes and deletes a `.tflock` object and refreshes
state. A genuinely read-only role cannot plan at all.

## The bucket name lives in three places

`environments/<env>.env` for the script, `environments/<env>.tfvars` for the
IAM policy, `backend/<env>.backend.hcl` for the backend. The repetition is
unavoidable — the script runs before Terraform exists and cannot read a tfvars
file — so `.github/scripts/check_consistency.py` runs in CI and fails if they diverge.

A mismatch would not fail loudly on its own: the script would create one
bucket, the backend would look for another, and the error would surface as an
opaque not-found at `init`.

## Pipeline

The same trunk-based shape as the application repos. `main` is never pushed to
directly; `pipeline.yml` is the only workflow with triggers and the other three
are reusable, so the order lives in one file.

```
pull_request       ─▶ quality ─▶ assess(dev,qa,prod) ─▶ report
merge_group        ─▶ quality ─▶ assess(dev,qa,prod)
push to main       ─▶ quality ─▶ plan ─▶ [gate] ─▶ apply     dev, on merge
workflow_dispatch  ─▶ quality ─▶ plan ─▶ [gate] ─▶ apply     promotion to qa / prod
```

### The one difference from an application repo

Inside `terraform-apply.yml`, the gated `apply` job runs the bootstrap script
before `terraform init`:

```
apply job   bootstrap-state-bucket.sh  ─▶  terraform init  ─▶  terraform apply tfplan
            └─ the backend, imperatively    └─ against it       └─ the approved plan
```

Everything else — the two-job split, the environment gate between a visible
plan and the apply, applying the saved `tfplan` rather than re-planning — is
identical.

The script runs only on the deploy path. On a pull request the bucket must
already exist, or `init` could not run at all, and the plan role deliberately
lacks the permissions to create or configure a bucket.

### Control points

| control | scope | effect |
|---|---|---|
| fmt · validate · tflint · checkov · shellcheck | repo | blocks the merge |
| bucket name consistent across three files | repo | blocks the merge |
| plan | per account | blocks on error |
| trust policy | **per account** | blocks; override with the `trust-approved` label |

The access check is this repo's equivalent of the cost gate in the application
repos, and it has the same useful property: it needs **no AWS credentials**.
The subject lists are derived from the tfvars exactly as `locals.tf` derives
them, so the gate is fully live and can genuinely block a PR today.

It refuses a wildcard repository, an empty trusted list, an `aud` that is not
pinned, a `StringLike` subject match, and any change that would let the apply
role trust a pull request.

Without `AWS_ENABLED=true` set as a repository variable, the Terraform steps
run in dry run: `validate` only, and every job summary says so.

## What is missing

- [ ] The apply role is broad: `PowerUserAccess` plus IAM, KMS and Secrets
      Manager. It has to create the IAM roles the application repos need, and
      `PowerUserAccess` excludes IAM entirely. Scoping it properly means
      permissions boundaries and a path convention — real work, not done here,
      and the two checkov suppressions in `.checkov.yml` record that honestly.
- [ ] No account-level guardrails: no SCPs, no Config rules, no AWS Budgets
      alarm. Those belong with Control Tower rather than here.
- [ ] Only `dev` has been applied. `qa` and `prod` exist as configuration so
      the differences are explicit in a diff.
- [ ] The state bucket has no replication. For a single-account portfolio that
      is fine; for anything real, state deserves a copy in another account.

## License

MIT.
