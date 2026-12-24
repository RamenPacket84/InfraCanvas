variable "vpc" {}
resource "aws_subnet" "app" { vpc_id = var.vpc }
output "id" { value = aws_subnet.app.id }
