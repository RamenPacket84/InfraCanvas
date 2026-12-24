variable "stage" { default = "test" }
locals {
  settings = { test = ["blue", "green"] }
  label = local.settings[var.stage][1]
}
resource "aws_vpc" "main" { tags = { Name = "vpc-${local.label}" } }
module "network" {
  source = "./network"
  vpc = aws_vpc.main.id
}
resource "aws_instance" "web" { subnet_id = module.network.id }
module "replica" {
  source = "./network"
  vpc = aws_vpc.main.id
  depends_on = [module.network]
}
