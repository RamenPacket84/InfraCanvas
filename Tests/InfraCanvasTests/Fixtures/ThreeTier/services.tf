resource "aws_security_group" "front" {
  vpc_id = aws_vpc.main.id
  ingress {
    from_port = 80
    to_port = 80
    protocol = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port = 8080
    to_port = 8080
    protocol = "tcp"
    cidr_blocks = ["10.42.10.0/23"]
  }
}
resource "aws_security_group" "app" {
  vpc_id = aws_vpc.main.id
  ingress {
    from_port = 8080
    to_port = 8080
    protocol = "tcp"
    security_groups = [aws_security_group.front.id]
  }
  egress {
    from_port = 5432
    to_port = 5432
    protocol = "tcp"
    cidr_blocks = ["10.42.20.0/23"]
  }
}
resource "aws_security_group" "db" {
  vpc_id = aws_vpc.main.id
  ingress {
    from_port = 5432
    to_port = 5432
    protocol = "tcp"
    security_groups = [aws_security_group.app.id]
  }
}
resource "aws_lb" "front" {
  load_balancer_type = "application"
  security_groups = [aws_security_group.front.id]
  subnets = [aws_subnet.public["us-east-1a"].id, aws_subnet.public["us-east-1b"].id]
  depends_on = [aws_internet_gateway.edge]
}
resource "aws_lb_target_group" "app" {
  port = 8080
  protocol = "HTTP"
  vpc_id = aws_vpc.main.id
}
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.front.arn
  port = 80
  protocol = "HTTP"
  default_action {
    type = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}
variable "application_ami" {
  type = string
  description = "Application image serving HTTP on port 8080"
}
resource "aws_instance" "app" {
  for_each = local.app
  ami = var.application_ami
  instance_type = "t3.micro"
  subnet_id = aws_subnet.app[each.key].id
  vpc_security_group_ids = [aws_security_group.app.id]
}
resource "aws_lb_target_group_attachment" "app" {
  for_each = local.app
  target_group_arn = aws_lb_target_group.app.arn
  target_id = aws_instance.app[each.key].id
}
resource "aws_db_subnet_group" "db" {
  name = "three-tier-db"
  subnet_ids = [aws_subnet.db["us-east-1a"].id, aws_subnet.db["us-east-1b"].id]
}
resource "aws_db_instance" "postgres" {
  allocated_storage = 20
  engine = "postgres"
  instance_class = "db.t3.micro"
  username = "appadmin"
  manage_master_user_password = true
  storage_encrypted = true
  multi_az = true
  db_subnet_group_name = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.db.id]
}
