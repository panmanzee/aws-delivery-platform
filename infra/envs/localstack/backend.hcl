bucket                      = "adp-tfstate"
key                         = "envs/localstack/terraform.tfstate"
region                      = "ap-southeast-1"
dynamodb_table              = "adp-tf-lock"
access_key                  = "test"
secret_key                  = "test"
skip_credentials_validation = true
skip_metadata_api_check     = true
skip_requesting_account_id  = true
use_path_style              = true
endpoints = {
  s3       = "http://localhost:4566"
  dynamodb = "http://localhost:4566"
}
