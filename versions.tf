terraform {

  # Any 1.x from 1.16 onwards; blocks 2.0
  required_version = "~> 1.16"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
  }
}
