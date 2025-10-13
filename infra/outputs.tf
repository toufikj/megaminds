output "s3_bucket_name" {
  value = aws_s3_bucket.data_bucket.bucket
}

output "log_processor_lambda" {
  value = aws_lambda_function.log_processor.function_name
}

output "report_generator_lambda" {
  value = aws_lambda_function.report_generator.function_name
}
