terraform {
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}
provider "aws" { region = "us-east-1" }

locals {
  public = { "us-east-1a" = "10.42.0.0/24", "us-east-1b" = "10.42.1.0/24" }
  app    = { "us-east-1a" = "10.42.10.0/24", "us-east-1b" = "10.42.11.0/24" }
  db     = { "us-east-1a" = "10.42.20.0/24", "us-east-1b" = "10.42.21.0/24" }
}
resource "aws_vpc" "main" {
  cidr_block = "10.42.0.0/16"
  enable_dns_hostnames = true
}
resource "aws_internet_gateway" "edge" { vpc_id = aws_vpc.main.id }
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.edge.id
  }
}

resource "aws_subnet" "public" {
  for_each = local.public
  availability_zone = each.key
  cidr_block = each.value
  vpc_id = aws_vpc.main.id
}

resource "aws_subnet" "app" {
  for_each = local.app
  availability_zone = each.key
  cidr_block = each.value
  vpc_id = aws_vpc.main.id
}

resource "aws_subnet" "db" {
  for_each = local.db
  availability_zone = each.key
  cidr_block = each.value
  vpc_id = aws_vpc.main.id
}
resource "aws_route_table_association" "public" {
  for_each = local.public
  subnet_id = aws_subnet.public[each.key].id
  route_table_id = aws_route_table.public.id
}
