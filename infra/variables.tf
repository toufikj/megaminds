variable "aws_region" {
  description = "AWS region"
  default     = "ap-south-1"
}

variable "project_name" {
  description = "Project base name"
  default     = "event-pipeline"
}

variable "subnet_ids" {
  description = "Subnets for ECS service"
  type        = list(string)
  default     = ["subnet-0c36554e3f44b70e6"]
}

variable "security_group_id" {
  description = "Security group for ECS service"
  type        = string
  default     = "sg-0a0fd7f608fd0fb3d"
}
