variable "credential" {
  sensitive = true
  default = "fixture-secret-marker"
}
locals { secret = "prefix-${var.credential}" }
resource "custom_service" "demo" {
  provider = custom.west
  credential = local.secret
  description = <<-TEXT
    A multiline
    description.
  TEXT
  unknown = file("fixture-sensitive-path")
}
