output "web_server_public_ip" {
  description = "Public IP of the web server EC2 instance"
  value       = aws_instance.web.public_ip
}

output "web_server_public_dns" {
  description = "Public DNS of the web server EC2 instance"
  value       = aws_instance.web.public_dns
}

output "db_server_private_ip" {
  description = "Private IP of the database EC2 instance (reachable only from the web server)"
  value       = aws_instance.db.private_ip
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_id" {
  value = aws_subnet.public.id
}

output "private_subnet_id" {
  value = aws_subnet.private.id
}
