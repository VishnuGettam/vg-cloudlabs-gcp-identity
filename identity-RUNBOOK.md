# Identity stack – Runbook (generic)

Operator runbook for an **identity repository**: Google Groups and their memberships managed with Terraform,
deployed by GitHub Actions through Workload Identity Federation (WIF).

> This runbook is **generic**. Values in angle brackets are placeholders – replace them with your own.
> See [Placeholders](#placeholders). Run commands from the **repository root**.

---

## Contents

- [What this stack does](#what-this-stack-does)
- [Placeholders](#placeholders)
- [Prerequisites (from the bootstrap repo)](#prerequisites-from-the-bootstrap-repo)
- [Repository layout](#repository-layout)
- [Design rules](#design-rules)
- [Phase 1 – Operator authentication](#phase-1--operator-authentication)
- [Phase 2 – Inventory existing groups](#phase-2--inventory-existing-groups)
- [Phase 3 – Describe groups in tfvars](#phase-3--describe-groups-in-tfvars)
- [Phase 4 – Import existing groups and memberships](#phase-4--import-existing-groups-and-memberships)
- [Phase 5 – GitHub repository and variables](#phase-5--github-repository-and-variables)
- [Phase 6 – OIDC smoke test](#phase-6--oidc-smoke-test)
- [Phase 7 – Protect main and approval environment](#phase-7--protect-main-and-approval-environment)
- [Phase 8 – First change through a pull request](#phase-8--first-change-through-a-pull-request)
- [Day-2 changes](#day-2-changes)
- [Pipeline behaviour](#pipeline-behaviour)
- [Troubleshooting](#troubleshooting)
- [Do not](#do-not)

---

## What this stack does

| Resource | Terraform type | Keyed by |
| --- | --- | --- |
| Google Group | `google_cloud_identity_group.this` | group email |
| Group membership (owner or member) | `google_cloud_identity_group_membership.this` | `<group-email>\|<member-email>` |

- **Source of truth:** `terraform.tfvars`. Every group, owner and member is listed there.
- **Scope:** groups and memberships only. **Users are not created here** – they must already exist in Cloud Identity / Workspace.
- **Access rights:** what a group may do in GCP (IAM roles on folders/projects) belongs to the **access** repository, not here.

## Placeholders

| Placeholder | Meaning | How to find it |
| --- | --- | --- |
| `<domain>` | Cloud Identity / Workspace domain | – |
| `<operator_email>` | Super admin used for the first run | – |
| `<customer_id>` | Directory customer ID (`C0xxxxxxx`) | `gcloud organizations list` → `DIRECTORY_CUSTOMER_ID` |
| `<gcp_projectid>` | Project used as quota/billing project | – |
| `<gcp_project_number>` | Numeric project number | `gcloud projects describe <gcp_projectid> --format="value(projectNumber)"` |
| `<region>` | Default provider region | – |
| `<bucket_name>` | Shared Terraform state bucket (created by bootstrap `core/`) | bootstrap `core` output |
| `<identity_sa_email>` | Identity pipeline SA: `<identity_sa_id>@<gcp_projectid>.iam.gserviceaccount.com` | bootstrap `service-accounts` output |
| `<wif_provider>` | `projects/<gcp_project_number>/locations/global/workloadIdentityPools/<pool_id>/providers/<provider_id>` | bootstrap `workload-identity` output |
| `<github_owner>` / `<identity_repo>` | GitHub owner and repository name | – |
| `<approval_env>` | GitHub environment that gates apply, e.g. `identity-apply` | – |
| `<tf_version>` | Terraform version pinned in CI (must satisfy `~> 1.16`) | – |
| `<group_email>`, `<member_email>` | A group / user email | – |
| `<group_id>`, `<membership_id>` | Cloud Identity resource IDs (`groups/…`, `…/memberships/…`) | Phase 2 |

## Prerequisites (from the bootstrap repo)

These are created once by the bootstrap repository. Verify all of them before starting.

| Prerequisite | Validate | Expected |
| --- | --- | --- |
| Cloud Identity API enabled | `gcloud services list --enabled --project=<gcp_projectid> --filter="config.name=cloudidentity.googleapis.com"` | listed |
| Identity SA exists | `gcloud iam service-accounts describe <identity_sa_email>` | found |
| SA can use the project as quota project | `gcloud projects get-iam-policy <gcp_projectid> --flatten="bindings[].members" --filter="bindings.members:<identity_sa_email>" --format="table(bindings.role)"` | `roles/serviceusage.serviceUsageConsumer` |
| SA can write its state prefix | `gcloud storage buckets get-iam-policy gs://<bucket_name> --format=json` | `roles/storage.objectAdmin` with condition on `…/objects/terraform/identity/` |
| WIF binding for this repo | `gcloud iam service-accounts get-iam-policy <identity_sa_email>` | `roles/iam.workloadIdentityUser` → `principalSet://…/attribute.repository/<github_owner>/<identity_repo>` |
| **Groups Admin** (manual, Admin console) | admin.google.com → Account → Admin roles → Groups Admin → Admins | SA listed, type *Service account*, all OUs, no expiry |

> Groups Admin is a Cloud Identity admin role – GCP IAM cannot grant it. Assign it once in the Admin console:
> **Assign service accounts** → `<identity_sa_email>` → **Assign role**. Propagation can take minutes (rarely up to an hour).

## Repository layout

```text
<identity_repo>/
├── .github/workflows/
│   ├── oidc-smoke-test.yml     read-only: identity, state, Groups Admin, plan = no changes
│   └── terraform.yml           plan on every PR, apply on main behind <approval_env>
├── backend.tf                  backend "gcs" {}
├── backend.hcl                 bucket = "<bucket_name>", prefix = "terraform/identity"
├── versions.tf                 terraform ~> 1.16, google ~> 8.0
├── providers.tf                user_project_override + billing_project (required by Cloud Identity API)
├── variables.tf                project_id, region, customer_id, groups (no defaults)
├── groups.tf                   google_cloud_identity_group (for_each over var.groups)
├── memberships.tf              google_cloud_identity_group_membership (owners + members flattened)
├── outputs.tf                  groups (email → groups/…), group_members (email → owners/members)
├── terraform.tfvars / terraform.tfvars.example
├── identity-RUNBOOK.md  README.md
└── .gitignore  .gitattributes  CODEOWNERS
```

`imports.tf` exists **only** during the first import (Phase 4) and is deleted afterwards.

## Design rules

| Rule | Why |
| --- | --- |
| Group key = group email (lowercase) | Stable, human-readable `for_each` key; validated in `variables.tf` |
| Membership key = `<group-email>\|<member-email>` | One resource per person per group; adding/removing one never touches others |
| Owners get roles `MEMBER` + `OWNER`; members get `MEMBER` | Mirrors how Google stores owners |
| A person is in `owners` **or** `members`, never both | Enforced by a validation (`setintersection`) |
| `description` is optional | An empty string plans as a change against a group with no description |
| `labels = { "cloudidentity.googleapis.com/groups.discussion_forum" = "" }` | This label sets the **group type**; it is required |
| No provider `default_labels` | Cloud Identity group labels are not metadata labels; extra keys break the group |
| `user_project_override = true`, `billing_project = <gcp_projectid>` | Cloud Identity API calls need a quota project |
| `ignore_changes = [initial_group_config]` | Input-only field, not returned on import |
| Every value in tfvars, no defaults | A missing value stops the plan instead of silently defaulting |

---

## Phase 1 – Operator authentication

```powershell
gcloud auth login <operator_email>
gcloud auth application-default login
gcloud auth application-default set-quota-project <gcp_projectid>
```

**Validate**

```powershell
gcloud config list                                   # account = <operator_email>
gcloud auth application-default print-access-token   # returns a token
gcloud organizations list                            # shows DIRECTORY_CUSTOMER_ID = <customer_id>
```

> `invalid_grant … reauth related error (invalid_rapt)` → the session expired (Google Cloud session control).
> Re-run the three login commands. Pipelines are not affected (OIDC tokens are short-lived).

## Phase 2 – Inventory existing groups

```powershell
# all groups in the organization
gcloud identity groups search --organization=<domain> `
  --labels="cloudidentity.googleapis.com/groups.discussion_forum" `
  --format="table(groupKey.id,displayName,name)"

# per group: name, display name, description
gcloud identity groups describe <group_email> --format="value(name,displayName,description)"

# per group: members, roles and membership IDs
gcloud identity groups memberships list --group-email=<group_email> `
  --format="table(preferredMemberKey.id,roles[].name.list(),name)"
```

**Record for every group**

| Field | Goes to |
| --- | --- |
| `groupKey.id` (email) | tfvars map key |
| `displayName` | `display_name` – **exact** match |
| `description` | `description` – exact match; omit if empty |
| `name` (`groups/<group_id>`) | import ID of the group |
| members with `OWNER,MEMBER` | `owners` |
| members with `MEMBER` only | `members` |
| membership `name` (`groups/<group_id>/memberships/<membership_id>`) | import ID of the membership |

> If any member has the `MANAGER` role, model it before importing (the reference code supports `OWNER` and `MEMBER`).

## Phase 3 – Describe groups in tfvars

```hcl
project_id  = "<gcp_projectid>"
region      = "<region>"
customer_id = "<customer_id>"

groups = {
  "<group_email>" = {
    display_name = "<display name exactly as today>"
    description  = "<description exactly as today>"   # omit the line if the group has none
    owners       = ["<owner_email>"]
    members      = ["<member_email>", "<member_email>"]
  }
}
```

`backend.hcl`:

```hcl
bucket = "<bucket_name>"
prefix = "terraform/identity"
```

> The prefix must sit under `terraform/identity/` – the identity SA can only write there.

## Phase 4 – Import existing groups and memberships

Create a temporary `imports.tf` – one block per group and one per membership:

```hcl
import {
  to = google_cloud_identity_group.this["<group_email>"]
  id = "groups/<group_id>"
}

import {
  to = google_cloud_identity_group_membership.this["<group_email>|<member_email>"]
  id = "groups/<group_id>/memberships/<membership_id>"
}
```

> Check for **trailing spaces** in IDs and **real emails** in every `to` key – placeholder or duplicate keys fail with *duplicate import*.
> The same membership ID can appear in several groups (it belongs to the member); the group part makes it unique.

```powershell
terraform init "-backend-config=backend.hcl"
terraform fmt -recursive
terraform validate
terraform plan -out tfplan
terraform show tfplan | Select-String -Pattern "will be|description|roles" -Context 0,2
```

**Validate the plan before applying**

| Plan line | Meaning |
| --- | --- |
| `N to import, 0 to add, 0 to change, 0 to destroy` | Perfect match (N = groups + memberships) |
| `to change` on a group | `display_name` / `description` differ – fix tfvars, or accept if intended |
| `to change` on a membership `roles` | Owner listed as member (or vice versa) |
| `to add` on something you imported | The import `to` key doesn't match the tfvars key |
| any `to destroy` | **Stop** – something in tfvars is missing |

> In an import plan Terraform prints the full resource. `roles { … }` lines **without** `+`, `-` or `~` are current values, not changes.

```powershell
terraform apply tfplan
Remove-Item tfplan -ErrorAction SilentlyContinue
Remove-Item imports.tf
terraform plan                 # must say: No changes
```

**Validate**

```powershell
gcloud storage ls gs://<bucket_name>/terraform/identity/     # default.tfstate
terraform output groups                                     # email → groups/<group_id>
terraform output group_members                              # email → owners / members
```

## Phase 5 – GitHub repository and variables

```powershell
git remote -v                                   # must be <github_owner>/<identity_repo> (exact name!)
git add -A ; git status                         # no tfplan / *.tfstate / .terraform / imports.tf
git commit -m "feat(identity): groups and memberships under Terraform"
git push -u origin main

gh variable set GCP_WIF_PROVIDER --repo <github_owner>/<identity_repo> --body "<wif_provider>"
gh variable set GCP_SA_EMAIL     --repo <github_owner>/<identity_repo> --body "<identity_sa_email>"
gh variable list --repo <github_owner>/<identity_repo>
```

> The WIF binding trusts the **exact** repository name. A different name fails later with `getAccessToken denied`.
> Commit `terraform.tfvars`, `backend.hcl` and `.terraform.lock.hcl`; never commit state, plans or `.terraform/`.

## Phase 6 – OIDC smoke test

```powershell
gh workflow run oidc-smoke-test.yml --repo <github_owner>/<identity_repo>
Start-Sleep -Seconds 10
$run = gh run list --workflow=oidc-smoke-test.yml --repo <github_owner>/<identity_repo> --limit 1 --json databaseId --jq ".[0].databaseId"
gh run watch $run --repo <github_owner>/<identity_repo> --exit-status
gh run view  $run --repo <github_owner>/<identity_repo> --log-failed      # only if red
```

**Validate**

| Step | Expected |
| --- | --- |
| Show active identity | `Active SA : <identity_sa_email>` |
| Check state bucket access | lists `terraform/identity/default.tfstate` |
| Check Groups Admin | prints `groups/<group_id>` and the display name |
| fmt / validate | pass |
| Plan | *no changes* |

> `gcloud auth list` shows *No credentialed accounts* in CI – expected with `auth@v3`; the workflow checks identity via `tokeninfo`.

## Phase 7 – Protect main and approval environment

**Ruleset** – Settings → Rules → Rulesets → New branch ruleset:

| Field | Value |
| --- | --- |
| Name / enforcement | `protect-main` / Active |
| Target | Default branch |
| Rules | Restrict deletions, Block force pushes, Require a pull request (0 approvals for a single maintainer) |
| Required status check | `Plan identity` (add after its first PR run) |

**Environment** – Settings → Environments → New environment `<approval_env>`:

| Field | Value |
| --- | --- |
| Required reviewers | maintainer(s) |
| Allow administrators to bypass | off |
| Deployment branches | `main` only |

**Validate:** a direct `git push` to `main` is rejected; the environment shows 2 protection rules.

> GitHub Free enforces rulesets / required reviewers only on **public** repositories; private repos need Pro/Team.

## Phase 8 – First change through a pull request

```powershell
git checkout main ; git pull
git checkout -b feat/<short-name>
# edit terraform.tfvars, then:
terraform fmt -recursive
git add terraform.tfvars ; git commit -m "feat: <change>"
git push -u origin feat/<short-name>
gh pr create --fill --repo <github_owner>/<identity_repo>
gh pr view feat/<short-name> --comments --repo <github_owner>/<identity_repo>
gh pr merge feat/<short-name> --squash --delete-branch --repo <github_owner>/<identity_repo>
# Actions → Terraform identity → run on main → Review deployments → Approve and deploy
```

**Validate**

```powershell
gcloud identity groups memberships list --group-email=<group_email> `
  --format="table(preferredMemberKey.id,roles[].name.list())"
```

---

## Day-2 changes

All changes: **edit `terraform.tfvars` → PR → read plan comment → merge → approve**.

| Change | Edit | Expected plan |
| --- | --- | --- |
| Add a member | add email to `members` | 1 to add (membership) |
| Add an owner | add email to `owners` | 1 to add (membership with `OWNER` + `MEMBER`) |
| Promote member → owner | move email from `members` to `owners` | role update on that membership (read the plan) |
| Remove a person | delete the email | 1 to destroy (that membership only) |
| New group | new block keyed by group email | 1 group + 1 per owner/member to add |
| Change display name / description | edit the value | 1 to change (in place) |
| Delete a group | remove the block | group **and** its memberships destroyed – permanent |

Rules:

1. **Users must exist first.** Create new people in the Admin console, then add them to tfvars.
2. **No manual edits** in the Groups UI for managed groups – the next apply reverts them (a manually added member is removed).
3. **Optional safety:** add `prevent_destroy = true` to `lifecycle` in `groups.tf` so deleting a group needs a deliberate code change.
4. **Format before committing:** `terraform fmt -recursive` (or format-on-save for `[terraform]` and `[terraform-vars]` in VS Code).
5. **The access repo** reads the `groups` output – don't rename or reshape it; add new outputs instead.

## Pipeline behaviour

| Event | `terraform.yml` |
| --- | --- |
| Every pull request to `main` | fmt-check, validate, plan; plan posted as PR comment + job summary; never applies |
| Push to `main` touching `*.tf`, `terraform.tfvars`, `backend.hcl`, lock file or the workflow | re-plan; if changes → save plan, **Apply** waits for approval in `<approval_env>`; if no changes → apply job skipped |
| `workflow_dispatch` | manual run of the same flow |

`oidc-smoke-test.yml` – manual, read-only health/drift check. Both workflows share one concurrency group.

## Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `invalid_grant … invalid_rapt` | Session control expired the login – re-authenticate (Phase 1) |
| `No positional arguments are expected` | PowerShell split a dotted flag – quote it: `"-backend-config=backend.hcl"` |
| *duplicate import* / import not found | Placeholder or duplicate `to` key; trailing space in the ID |
| Plan changes a group's `description` | tfvars doesn't match exactly; omit `description` if the group has none |
| Plan changes membership `roles` | Owner/member swapped in tfvars |
| Validation: *either owners or members, not both* | Remove the person from one list |
| `403` / `PERMISSION_DENIED` on groups in CI | Groups Admin missing or not yet propagated; check the Admin console, wait, retry |
| `USER_PROJECT_DENIED` / quota project errors | `user_project_override` / `billing_project` missing, or SA lacks Service Usage Consumer |
| `403` on state | Backend prefix not under `terraform/identity/` |
| `getAccessToken denied` | Repo name differs from the WIF binding |
| `Unable to get ACTIONS_ID_TOKEN_REQUEST_URL` | `permissions: id-token: write` missing |
| CI: `fmt -check` exit 3 | Run `terraform fmt -recursive`, commit |
| PR stuck *waiting for status* | `paths:` on the `pull_request` trigger – plan must run on every PR |
| PR *Comments* tab empty | `gh pr view <branch> --comments --repo <github_owner>/<identity_repo>` |
| Plan wants to remove a member nobody removed | Member was added manually in the Groups UI – add them to tfvars or let the apply remove them |
| Adding a member fails: entity not found | The user doesn't exist in Cloud Identity yet |

## Do not

- Create or manage users here – only groups and memberships.
- Edit managed groups in the Groups UI or Admin console.
- Add provider `default_labels` or extra labels to Cloud Identity groups.
- Create service-account keys – pipelines use OIDC only.
- Commit `*.tfstate*`, `tfplan`, `.terraform/` or a leftover `imports.tf`.
- Rename the `groups` output (the access repo depends on it).
