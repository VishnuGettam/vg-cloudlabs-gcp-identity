resource "google_cloud_identity_group" "this" {
  for_each = var.groups

  parent       = "customers/${var.customer_id}"
  display_name = each.value.display_name
  description  = each.value.description

  group_key {
    id = each.key
  }

  labels = {
    "cloudidentity.googleapis.com/groups.discussion_forum" = ""
  }

  lifecycle {
    ignore_changes = [initial_group_config] # input-only, not returned on import
  }
}