terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  backend "s3" {
    bucket = "event-pipeline-tfstate"
    key    = "event-pipeline/terraform.tfstate"
    region = "ap-south-1"
  }
}

provider "aws" {
  region = var.aws_region
}

# -----------------------------
# S3 bucket for ECS logs and reports
# -----------------------------
resource "aws_s3_bucket" "data_bucket" {
  bucket = "${var.project_name}-data-${random_id.suffix.hex}"
  force_destroy = true
}

resource "random_id" "suffix" {
  byte_length = 4
}

# -----------------------------
# IAM roles for ECS and Lambdas
# -----------------------------
data "aws_iam_policy_document" "ecs_task_execution_policy" {
  statement {
    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "s3:PutObject"
    ]
    resources = ["*"]
  }
}
resource "aws_iam_role" "ecs_task_execution_role" {
  name = "${var.project_name}-ecs-execution-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ecs_task_execution_policy" {
  name   = "${var.project_name}-ecs-policy"
  role   = aws_iam_role.ecs_task_execution_role.id
  policy = data.aws_iam_policy_document.ecs_task_execution_policy.json
}

# -----------------------------
# ECS Cluster and Task Definition
# -----------------------------
resource "aws_ecs_cluster" "main" {
  name = "${var.project_name}-cluster"
}

resource "aws_iam_role" "ecs_task_role" {
  name = "${var.project_name}-task-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action = "sts:AssumeRole"
    }]
  })
}


resource "aws_ecs_task_definition" "nginx" {
  family                   = "${var.project_name}-nginx"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "512"
  memory                   = "1024"
  execution_role_arn       = aws_iam_role.ecs_task_execution_role.arn
  task_role_arn            = aws_iam_role.ecs_task_role.arn

  container_definitions = jsonencode([
    {
      name      = "nginx"
      image     = "nginx:latest"
      essential = true
      portMappings = [{ containerPort = 80, hostPort = 80 }]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.ecs_log_group.name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "nginx"
        }
      }
    }
  ])
}

# -----------------------------
# ECS Service with Fargate
# -----------------------------
resource "aws_ecs_service" "nginx_service" {
  name            = "${var.project_name}-service"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.nginx.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets         = var.subnet_ids
    assign_public_ip = true
    security_groups = [var.security_group_id]
  }
}

# -----------------------------
# Lambda: Log Processor
# -----------------------------
resource "aws_iam_role" "lambda_role" {
  name = "${var.project_name}-lambda-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_basic_execution" {
  role       = aws_iam_role.lambda_role.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# Log processor Lambda (CloudWatch trigger)
resource "aws_lambda_function" "log_processor" {
  filename         = "../artifacts/log_processor.zip"
  function_name    = "${var.project_name}-log-processor"
  role             = aws_iam_role.lambda_role.arn
  handler          = "lambda_function.handler"
  runtime          = "python3.9"

  environment {
    variables = {
      BUCKET = aws_s3_bucket.data_bucket.bucket
    }
  }
}

# Permission for CloudWatch to invoke Lambda
resource "aws_lambda_permission" "allow_cloudwatch" {
  statement_id  = "AllowExecutionFromCloudWatch"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.log_processor.function_name
  # CloudWatch Logs uses the principal "logs.amazonaws.com" regardless of region.
  principal     = "logs.amazonaws.com"
  # When granting permission for log subscriptions, include the stream wildcard
  # so the source ARN matches log streams under the log group.
  source_arn    = "${aws_cloudwatch_log_group.ecs_log_group.arn}:*"
}

# CloudWatch Logs subscription filter
resource "aws_cloudwatch_log_subscription_filter" "ecs_to_lambda" {
  name            = "${var.project_name}-ecs-to-lambda"
  log_group_name  = aws_cloudwatch_log_group.ecs_log_group.name
  destination_arn = aws_lambda_function.log_processor.arn
  filter_pattern  = ""

  depends_on = [
    aws_lambda_permission.allow_cloudwatch,
    aws_lambda_function.log_processor,
    aws_cloudwatch_log_group.ecs_log_group
  ]
}


# S3 Event trigger for Lambda
# resource "aws_s3_bucket_notification" "s3_trigger" {
#   bucket = aws_s3_bucket.data_bucket.id
#   lambda_function {
#     lambda_function_arn = aws_lambda_function.log_processor.arn
#     events              = ["s3:ObjectCreated:*"]
#     filter_prefix       = "logs/"
#   }
# }

# resource "aws_lambda_permission" "allow_s3" {
#   statement_id  = "AllowExecutionFromS3"
#   action        = "lambda:InvokeFunction"
#   function_name = aws_lambda_function.log_processor.function_name
#   principal     = "s3.amazonaws.com"
#   source_arn    = aws_s3_bucket.data_bucket.arn
# }

# -----------------------------
# Lambda: Daily Report Generator
# -----------------------------
resource "aws_lambda_function" "report_generator" {
  filename         = "../artifacts/report_generator.zip"
  function_name    = "${var.project_name}-report-generator"
  role             = aws_iam_role.lambda_role.arn
  handler          = "lambda_function.handler"
  runtime          = "python3.9"
  environment {
    variables = {
      BUCKET = aws_s3_bucket.data_bucket.bucket
    }
  }
}

# Daily EventBridge Trigger
resource "aws_cloudwatch_event_rule" "daily_rule" {
  name                = "${var.project_name}-daily-report"
  schedule_expression = "rate(1 day)"
}

resource "aws_cloudwatch_event_target" "daily_target" {
  rule = aws_cloudwatch_event_rule.daily_rule.name
  arn  = aws_lambda_function.report_generator.arn
}
resource "aws_cloudwatch_log_group" "ecs_log_group" {
  name              = "/ecs/event-pipeline"
  retention_in_days = 7
}

resource "aws_lambda_permission" "allow_eventbridge" {
  statement_id  = "AllowExecutionFromEventBridge"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.report_generator.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.daily_rule.arn
}

resource "aws_iam_role_policy" "lambda_s3_access" {
  name = "${var.project_name}-lambda-s3-policy"
  role = aws_iam_role.lambda_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      # List permissions - bucket-level only
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.data_bucket.arn
      },
      # Object-level permissions
      {
        Effect   = "Allow"
        Action   = [
          "s3:GetObject",
          "s3:PutObject"
        ]
        Resource = "${aws_s3_bucket.data_bucket.arn}/*"
      }
    ]
  })
}