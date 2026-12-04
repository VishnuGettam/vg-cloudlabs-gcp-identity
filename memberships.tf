locals {
  memberships = merge([
    for g, v in var.groups : merge(
      { for m in v.owners : "${g}|${m}" => { group = g, email = m, roles = ["MEMBER", "OWNER"] } },
      { for m in v.members : "${g}|${m}" => { group = g, email = m, roles = ["MEMBER"] } }
    )
  ]...)
}

resource "google_cloud_identity_group_membership" "this" {
  for_each = local.memberships

  group = google_cloud_identity_group.this[each.value.group].id

  preferred_member_key {
    id = each.value.email
  }

  dynamic "roles" {
    for_each = each.value.roles
    content {
      name = roles.value
    }
  }
}