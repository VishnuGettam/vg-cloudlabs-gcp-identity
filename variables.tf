variable "project_id" {
  description = "Project used as quota/billing project for Cloud Identity API calls."
  type        = string
}

variable "region" {
  description = "Default region for the Google provider (Cloud Identity itself is global)."
  type        = string
}

variable "customer_id" {
  description = "Cloud Identity directory customer ID, e.g. C00gx94sx (gcloud organizations list → DIRECTORY_CUSTOMER_ID)."
  type        = string

  validation {
    condition     = can(regex("^C[0-9a-z]+$", var.customer_id))
    error_message = "customer_id must look like C0xxxxxxx."
  }
}

variable "groups" {
  description = "Google Groups keyed by group email, with owners and members."
  type = map(object({
    display_name = string
    description  = optional(string)
    owners       = optional(set(string), [])
    members      = optional(set(string), [])
  }))

  validation {
    condition     = alltrue([for k in keys(var.groups) : can(regex("^[a-z0-9._-]+@[a-z0-9.-]+$", k))])
    error_message = "Every group key must be a lowercase group email."
  }

  validation {
    condition     = alltrue([for g in values(var.groups) : length(setintersection(g.owners, g.members)) == 0])
    error_message = "A user must be listed in either owners or members, not both."
  }
}