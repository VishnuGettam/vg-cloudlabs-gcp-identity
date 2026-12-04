# vg-cloudlabs-gcp-identity

Google Groups and group memberships for the **vg-cloudlabs.in** organization, managed with Terraform and
deployed by GitHub Actions through Workload Identity Federation (no keys).

`terraform.tfvars` is the **source of truth**: every group, owner and member is listed there.
Changes go through a pull request – plan on the PR, apply after merge with approval.

For the step-by-step procedure, validations and troubleshooting see **[identity-RUNBOOK.md](identity-RUNBOOK.md)**.

---

## Environment

| Item | Value |
| --- | --- |
| Domain / organization | `vg-cloudlabs.in` – org ID `889349489199` |
| Directory customer ID | `C00gx94sx` |
| Project (quota / billing) | `alpha-dev-514516` (number `866498288421`) |
| Region (provider default) | `europe-west2` |
| State | `gs://alpha-dev-514516-tfstate-euw2/terraform/identity/default.tfstate` |
| Pipeline identity | `svc-iam-grp-creator@alpha-dev-514516.iam.gserviceaccount.com` |
| Groups Admin (Admin console) | assigned to `svc-iam-grp-creator` – all OUs, no expiry |
| WIF provider | `projects/866498288421/locations/global/workloadIdentityPools/iac-github-pool/providers/github-provider` |
| Approval environment | `identity-apply` |
| Terraform / provider | `~> 1.16` (CI pins `1.16.1`) / `hashicorp/google ~> 8.0` |
| Created by | [vg-cloudlabs-gcp-bootstrap](https://github.com/VishnuGettam/vg-cloudlabs-gcp-bootstrap) (SA, roles, state prefix, WIF binding) |

## Managed groups

| Group | Owners | Members |
| --- | --- | --- |
| `gcp-vg-cloudlabs-admins@vg-cloudlabs.in` – *list of admins for vg-cloudlabs organization* | `admin@vg-cloudlabs.in` | `vihaangettam@vg-cloudlabs.in` |
| `gcp-vg-cloudlabs-readers@vg-cloudlabs.in` – *list of readers for vg-cloudlabs organization* | `admin@vg-cloudlabs.in` | `honeygettam@vg-cloudlabs.in`, `divyashreemv@vg-cloudlabs.in` |

> This table is a snapshot. The current state is always `terraform.tfvars` / `terraform output group_members`.

Both groups were **imported** on 2026-12-04 (2 groups, 5 memberships) – nothing was recreated.

## Repository layout

```text
.github/workflows/
  oidc-smoke-test.yml   read-only check: identity, state prefix, Groups Admin, plan = no changes
  terraform.yml         plan on every PR, apply on main behind identity-apply
backend.tf / backend.hcl   GCS backend, prefix terraform/identity
versions.tf / providers.tf user_project_override + billing_project (Cloud Identity needs a quota project)
variables.tf               project_id, region, customer_id, groups (no defaults)
groups.tf                  google_cloud_identity_group     – one per group email
memberships.tf             google_cloud_identity_group_membership – one per group|person
outputs.tf                 groups, group_members
terraform.tfvars(.example) groups, owners, members
```

## Making a change

```powershell
git checkout main ; git pull
git checkout -b feat/<short-name>
# edit terraform.tfvars
terraform fmt -recursive
git add terraform.tfvars ; git commit -m "feat: <change>"
git push -u origin feat/<short-name>
gh pr create --fill --repo VishnuGettam/vg-cloudlabs-gcp-identity
```

1. **PR** – `Plan identity` runs; the plan is posted as a PR comment
   (`gh pr view feat/<short-name> --comments --repo VishnuGettam/vg-cloudlabs-gcp-identity`).
2. **Merge** – squash and merge.
3. **Approve** – Actions → *Terraform identity* → run on `main` → **Review deployments** → `identity-apply` → **Approve and deploy**.
   If the plan has no changes, the apply job is skipped automatically.

| Change | Edit in `terraform.tfvars` | Expected plan |
| --- | --- | --- |
| Add a member | email in `members` | 1 to add |
| Add an owner | email in `owners` | 1 to add |
| Promote to owner | move email `members` → `owners` | role update on that membership |
| Remove a person | delete the email | 1 to destroy |
| New group | new block keyed by the group email | group + memberships to add |
| Rename display name / description | edit value | 1 to change |

**Rules**

- New people must exist in the Admin console **before** they are added here – Terraform doesn't create users.
- Don't edit these groups in the Groups UI; the next apply reverts manual changes.
- A person is in `owners` **or** `members`, never both (validated).
- Removing a group block **deletes the group** in Google.
- The access repo will read the `groups` output – don't rename it.

## Checks

```powershell
# what Terraform manages
terraform output group_members

# what Google has
gcloud identity groups memberships list --group-email=gcp-vg-cloudlabs-admins@vg-cloudlabs.in  --format="table(preferredMemberKey.id,roles[].name.list())"
gcloud identity groups memberships list --group-email=gcp-vg-cloudlabs-readers@vg-cloudlabs.in --format="table(preferredMemberKey.id,roles[].name.list())"

# pipeline health / drift (read-only)
gh workflow run oidc-smoke-test.yml --repo VishnuGettam/vg-cloudlabs-gcp-identity
```

## Local runs (break-glass only)

Normal changes go through the pipeline. To run locally as the operator:

```powershell
gcloud auth application-default login                       # admin@vg-cloudlabs.in
gcloud auth application-default set-quota-project alpha-dev-514516
terraform init "-backend-config=backend.hcl"
terraform plan
```

If you see `invalid_rapt`, the Google Cloud session expired – log in again.

## Repository protection

- Ruleset `protect-main`: pull request required, no force pushes/deletions, required check **`Plan identity`**.
- Environment `identity-apply`: approval by `@VishnuGettam`, `main` only, no admin bypass.
- `CODEOWNERS`: `* @VishnuGettam`.

## Related repositories

| Repository | Role |
| --- | --- |
| `vg-cloudlabs-gcp-bootstrap` | APIs, state bucket, pipeline service accounts, WIF |
| `vg-cloudlabs-gcp-identity` (this repo) | Google Groups and memberships – **who** |
| `vg-cloudlabs-gcp-access` | Group → IAM roles on `Sandbox-OU` and its projects – **what they can do** |
