locals {
  saga_queues = {
    orchestrator = {
      name                       = "service-order-orchestrator-queue"
      visibility_timeout_seconds = 60
    }
    payment = {
      name                       = "payment-command-queue"
      visibility_timeout_seconds = 120
    }
    operation = {
      name                       = "operation-command-queue"
      visibility_timeout_seconds = 60
    }
  }

  common_tags = {
    Project   = "pitflow"
    ManagedBy = "terraform"
    Purpose   = "saga"
  }
}

resource "aws_sqs_queue" "saga_dlq" {
  for_each = local.saga_queues

  name                      = "${each.value.name}-dlq"
  message_retention_seconds = 1209600 # 14 days
  sqs_managed_sse_enabled   = true

  tags = merge(local.common_tags, {
    QueueRole = "dead-letter"
    Consumer  = each.key
  })
}

resource "aws_sqs_queue" "saga" {
  for_each = local.saga_queues

  name                       = each.value.name
  delay_seconds              = 0
  max_message_size           = 262144
  message_retention_seconds  = 345600 # 4 days
  receive_wait_time_seconds  = 20
  visibility_timeout_seconds = each.value.visibility_timeout_seconds
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.saga_dlq[each.key].arn
    maxReceiveCount     = 5
  })

  tags = merge(local.common_tags, {
    QueueRole = "main"
    Consumer  = each.key
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "saga" {
  for_each = local.saga_queues

  queue_url = aws_sqs_queue.saga_dlq[each.key].id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.saga[each.key].arn]
  })
}

data "aws_iam_policy_document" "saga_queue_resource" {
  for_each = local.saga_queues

  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions   = ["sqs:*"]
    resources = [aws_sqs_queue.saga[each.key].arn]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "saga" {
  for_each = local.saga_queues

  queue_url = aws_sqs_queue.saga[each.key].id
  policy    = data.aws_iam_policy_document.saga_queue_resource[each.key].json
}

resource "aws_cloudwatch_metric_alarm" "saga_dlq_has_messages" {
  for_each = local.saga_queues

  alarm_name          = "pitflow-${each.key}-dlq-has-messages"
  alarm_description   = "PitFlow ${each.key} DLQ contains one or more messages."
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 60
  statistic           = "Maximum"
  threshold           = 1
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.saga_dlq[each.key].name
  }

  tags = local.common_tags
}

data "aws_iam_policy_document" "eks_saga_workloads" {
  statement {
    sid = "ConsumeSagaQueues"
    actions = [
      "sqs:ChangeMessageVisibility",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage"
    ]
    resources = values(aws_sqs_queue.saga)[*].arn
  }

  statement {
    sid = "PublishSagaMessages"
    actions = [
      "sqs:GetQueueUrl",
      "sqs:SendMessage"
    ]
    resources = values(aws_sqs_queue.saga)[*].arn
  }
}
