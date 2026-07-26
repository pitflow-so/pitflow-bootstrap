output "secret_pitflow_name" {
  value = aws_secretsmanager_secret.secret_pitflow.name
}

output "saga_queue_names" {
  description = "Names of the SQS queues used by the PitFlow SAGA."
  value       = { for key, queue in aws_sqs_queue.saga : key => queue.name }
}

output "saga_queue_urls" {
  description = "URLs of the SQS queues used by the PitFlow SAGA."
  value       = { for key, queue in aws_sqs_queue.saga : key => queue.url }
}

output "saga_queue_arns" {
  description = "ARNs of the SQS queues used by the PitFlow SAGA."
  value       = { for key, queue in aws_sqs_queue.saga : key => queue.arn }
}

output "saga_dlq_arns" {
  description = "ARNs of the dead-letter queues used by the PitFlow SAGA."
  value       = { for key, queue in aws_sqs_queue.saga_dlq : key => queue.arn }
}

output "eks_saga_workloads_policy_json" {
  description = "Identity policy to attach manually to LabEksNodeRole in the Learner Lab."
  value       = data.aws_iam_policy_document.eks_saga_workloads.json
}
