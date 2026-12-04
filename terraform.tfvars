project_id  = "alpha-dev-514516"
region      = "europe-west2"
customer_id = "C00gx94sx"

groups = {
  "gcp-vg-cloudlabs-admins@vg-cloudlabs.in" = {
    display_name = "gcp-vg-cloudlabs-admins"
    description  = "list of admins for vg-cloudlabs organization"
    owners       = ["admin@vg-cloudlabs.in"]
    members      = ["vihaangettam@vg-cloudlabs.in"]
  }
  "gcp-vg-cloudlabs-readers@vg-cloudlabs.in" = {
    display_name = "gcp-vg-cloudlabs-readers"
    description  = "list of readers for vg-cloudlabs organization"
    owners       = ["admin@vg-cloudlabs.in"]
    members      = ["honeygettam@vg-cloudlabs.in", "divyashreemv@vg-cloudlabs.in", "vihaangettam@vg-cloudlabs.in"]
  }
}