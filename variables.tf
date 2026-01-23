variable "aws_region" {
  type    = string
  default = "eu-west-2" # London - change if your class uses a different region
}

variable "az" {
  type    = string
  default = "eu-west-2a"
}

variable "name_prefix" {
  type    = string
  default = "unit13"
}
