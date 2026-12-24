resource "aws_security_group" "web" { vpc_id = aws_vpc.main.id }
resource "aws_instance" "web" {
  subnet_id = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]
  depends_on = [aws_internet_gateway.main]
}
