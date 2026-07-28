# pitflow-bootstrap

Bootstrap da infraestrutura compartilhada do Pitflow na AWS.

Este repositório cria o bucket usado pelo backend do Terraform e o secret
`pitflow/bootstrap` no AWS Secrets Manager e a mensageria compartilhada da SAGA.
O Terraform gerencia somente o contêiner do secret. O conteúdo JSON é atualizado
pelo GitHub Actions para que outros repositórios possam alterar apenas as chaves
sob sua responsabilidade.

## Responsabilidades

- `pitflow-bootstrap`: cria o secret e mescla credenciais, nomes dos bancos e
  configurações compartilhadas; também cria as filas, DLQs e alarmes da SAGA.
- `pitflow-database`: cria o RDS e atualiza os hosts e portas dos bancos sem
  substituir as outras chaves do secret.

Essa separação impede que uma nova execução do bootstrap restaure os hosts para
valores vazios depois que o RDS for criado.

## Terraform

Os arquivos ficam em `infra/terraform`:

- `provider.tf`: configura Terraform, provider AWS e região.
- `secret.tf`: cria o secret `pitflow/bootstrap`, sem gerenciar uma versão.
- `outputs.tf`: expõe o nome do secret.
- `sqs.tf`: cria filas SQS Standard, DLQs, redrive, criptografia e alarmes.
- `backend.tf`: armazena o state no bucket S3
  `tfstate-backend-fiap-pitflow`.

## Contrato da SAGA

- [Diagrama geral da arquitetura](docs/ARCHITECTURE.md);
- [ADR — SAGA orquestrada e mensageria SQS](docs/adr/ADR-001-saga-messaging.md);
- [Contrato AsyncAPI](contracts/asyncapi/pitflow-saga-v1.yaml).

## Documentação das APIs publicadas

| Serviço HTTP | Swagger | OpenAPI |
|---|---|---|
| Operation | [Swagger](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/operation/swagger-ui/index.html) | [OpenAPI](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/operation/v3/api-docs) |
| Registry | [Swagger](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/registry/swagger-ui/index.html) | [OpenAPI](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/registry/v3/api-docs) |
| Inventory | [Swagger](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/inventory/swagger-ui/index.html) | [OpenAPI](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/inventory/v3/api-docs) |
| Payment | [Swagger](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/payment/swagger-ui/index.html) | [OpenAPI](https://85ufbygqvi.execute-api.us-east-1.amazonaws.com/payment/v3/api-docs) |

O Orchestrator não expõe API REST de negócio; seus contratos são assíncronos e
estão no AsyncAPI. Os quatro links Swagger foram validados com HTTP 200 em
27/07/2026.

O contrato v1 usa envelope com `schemaVersion`, `messageId`, `type`,
`occurredAt`, `correlationId`, `causationId`, `sagaId`, `serviceOrderId` e
`payload`. Valores monetários são strings decimais acompanhadas de `BRL`.

## Filas da SAGA

| Consumidor | Fila | Visibility timeout |
|---|---|---:|
| Orchestrator | `service-order-orchestrator-queue` | 60 s |
| Payment | `payment-command-queue` | 120 s |
| Operation | `operation-command-queue` | 60 s |

Todas são SQS Standard com:

- long polling de 20 segundos;
- retenção de quatro dias;
- criptografia gerenciada pelo SQS;
- DLQ com retenção de 14 dias;
- redrive após cinco recebimentos;
- alarme quando a DLQ possuir ao menos uma mensagem.

### Permissão do EKS no Learner Lab

O workflow não cria policies IAM porque a `LabRole` não deve administrar IAM.
Depois do primeiro apply, execute:

```bash
terraform output -raw eks_saga_workloads_policy_json
```

No console AWS, crie uma policy com esse JSON e associe-a à
`LabEksNodeRole`. Essa é uma limitação do laboratório. Em produção, usar EKS
Pod Identity ou IRSA com uma role por microsserviço.

Como os valores sensíveis não são enviados ao Terraform, eles não são
armazenados no state deste repositório. Na primeira execução, o Terraform cria
o contêiner vazio e o workflow publica a primeira versão com o conteúdo JSON.

## Conteúdo do secret

O secret contém as seguintes chaves:

```text
PITFLOW_OPERATION_DB_NAME
PITFLOW_OPERATION_DB_USERNAME
PITFLOW_OPERATION_DB_PASSWORD
PITFLOW_OPERATION_DB_HOST
PITFLOW_OPERATION_DB_PORT

PITFLOW_INVENTORY_DB_NAME
PITFLOW_INVENTORY_DB_USERNAME
PITFLOW_INVENTORY_DB_PASSWORD
PITFLOW_INVENTORY_DB_HOST
PITFLOW_INVENTORY_DB_PORT

PITFLOW_REGISTRY_DB_NAME
PITFLOW_REGISTRY_DB_USERNAME
PITFLOW_REGISTRY_DB_PASSWORD
PITFLOW_REGISTRY_DB_HOST
PITFLOW_REGISTRY_DB_PORT

PITFLOW_PAYMENT_DB_NAME
PITFLOW_PAYMENT_DB_USERNAME
PITFLOW_PAYMENT_DB_PASSWORD
PITFLOW_PAYMENT_DB_HOST
PITFLOW_PAYMENT_DB_PORT

PITFLOW_ORCHESTRATOR_TABLE_NAME
PITFLOW_ORCHESTRATOR_AWS_REGION

JWT_SECRET
MOCK_MESSAGE
MAIL_USERNAME
MAIL_PASSWORD
DATADOG_API_KEY
MERCADO_PAGO_ACCESS_TOKEN
MERCADO_PAGO_WEBHOOK_SECRET
```

Na primeira execução, os hosts são inicializados como string vazia e as portas
como `5432`. O bootstrap usa atribuição condicional para esses campos: valores
já publicados pelo `pitflow-database` são preservados.

As chaves genéricas antigas `DB_NAME`, `DB_USERNAME`, `DB_PASSWORD`, `DB_HOST`
e `DB_PORT` são removidas pelo merge.

## GitHub Secrets necessários

Credenciais dos bancos:

```text
PITFLOW_OPERATION_DB_USERNAME
PITFLOW_OPERATION_DB_PASSWORD
PITFLOW_INVENTORY_DB_USERNAME
PITFLOW_INVENTORY_DB_PASSWORD
PITFLOW_REGISTRY_DB_USERNAME
PITFLOW_REGISTRY_DB_PASSWORD
PITFLOW_PAYMENT_DB_USERNAME
PITFLOW_PAYMENT_DB_PASSWORD
```

Configurações compartilhadas:

```text
JWT_SECRET
MOCK_MESSAGE
MAIL_USERNAME
MAIL_PASSWORD
DATADOG_API_KEY
MERCADO_PAGO_ACCESS_TOKEN
MERCADO_PAGO_WEBHOOK_SECRET
```

`MERCADO_PAGO_ACCESS_TOKEN` deve receber o Access Token de teste da aplicação
Checkout Pro. A Public Key não é necessária no fluxo atual, pois o cliente é
redirecionado para o checkout hospedado e o backend não usa o SDK JavaScript.
`MERCADO_PAGO_WEBHOOK_SECRET` deve receber a assinatura secreta gerada em
**Suas integrações > Webhooks > Configurar notificações**.

Autenticação na AWS:

```text
AWS_ACCESS_KEY_ID
AWS_SECRET_ACCESS_KEY
AWS_SESSION_TOKEN
```

`AWS_SESSION_TOKEN` é necessário quando as credenciais AWS são temporárias.
Todos os valores sensíveis são passados pelo contexto `${{ secrets.NOME }}` do
GitHub Actions e não são impressos pelo workflow.

## Valores padronizados

O workflow define:

| Chave | Valor |
| --- | --- |
| `PITFLOW_OPERATION_DB_NAME` | `pitflow-operation-db` |
| `PITFLOW_INVENTORY_DB_NAME` | `pitflow-inventory-db` |
| `PITFLOW_REGISTRY_DB_NAME` | `pitflow-registry-db` |
| `PITFLOW_PAYMENT_DB_NAME` | `pitflow-payment-db` |
| `PITFLOW_*_DB_PORT` | `5432`, somente quando ausente |
| `PITFLOW_ORCHESTRATOR_TABLE_NAME` | `pitflow-orchestrator` |
| `PITFLOW_ORCHESTRATOR_AWS_REGION` | `us-east-1` |

## Execução pelo GitHub Actions

O workflow `.github/workflows/main.yml` executa em pushes para `main` ou
manualmente por `workflow_dispatch`.

1. Cria o bucket de state caso ele ainda não exista.
2. Executa `terraform fmt`, `validate` e `plan`.
3. Valida se todos os GitHub Secrets obrigatórios foram configurados.
4. Executa o `terraform apply` para criar ou atualizar o contêiner do secret.
5. Lê o JSON atual do Secrets Manager.
6. Mescla apenas as chaves pertencentes ao bootstrap e inicializa host/porta
   somente quando ainda não existem.
7. Publica uma nova versão do secret sem registrar seu conteúdo nos logs.

O principal da AWS usado pelo workflow precisa de acesso ao bucket de state e
das permissões necessárias para criar, descrever, ler e publicar versões em
`pitflow/bootstrap`.

## Execução local do Terraform

Configure credenciais AWS e execute:

É necessário Terraform `>= 1.5.0`.

```bash
cd infra/terraform
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out=main.tfplan
terraform apply main.tfplan
terraform output secret_pitflow_name
```

O merge do conteúdo do secret pertence ao workflow. Uma execução local do
Terraform cria ou atualiza somente o recurso `aws_secretsmanager_secret`.

## Segurança

- Não grave credenciais em `terraform.tfvars` ou no repositório.
- Não imprima o JSON atual ou o arquivo temporário criado pelo workflow.
- O arquivo temporário é removido ao término do passo, inclusive em falhas.
- Cada produtor deve ler e mesclar o JSON existente em vez de substituir todas
  as chaves.
- Restrinja `secretsmanager:GetSecretValue` e
  `secretsmanager:PutSecretValue` ao secret `pitflow/bootstrap`.
