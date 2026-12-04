output "groups" {
  description = "Group email → Cloud Identity group resource name."
  value       = { for k, g in google_cloud_identity_group.this : k => g.name }
}

output "group_members" {
  description = "Group email → owners and members, as managed by Terraform."
  value = {
    for g, v in var.groups : g => {
      owners  = sort(tolist(v.owners))
      members = sort(tolist(v.members))
    }
  }
}