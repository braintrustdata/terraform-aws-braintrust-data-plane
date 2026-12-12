variable "deployment_name" {
  type        = string
  description = "Data plane deployment name."
}

variable "vpc_id" {
  type        = string
  description = "Data plane VPC ID."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "Subnets for the private load balancer."
}

variable "node_security_group_id" {
  type        = string
  description = "Security group used by managed EKS nodes."
}

variable "services_autoscaling_group" {
  type        = string
  description = "Auto Scaling group for the managed EKS service nodes."
}

variable "loop_runtime_security_group_id" {
  type        = string
  description = "Loop Runtime task security group authorized to reach the listeners."
}

variable "custom_tags" {
  type        = map(string)
  description = "Tags for the managed AWS resources."
}
