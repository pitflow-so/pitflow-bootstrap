# Arquitetura geral do PitFlow

Este diagrama representa a arquitetura final implantada na AWS, incluindo os
microsserviços, seus bancos, a entrada pública e a comunicação síncrona e
assíncrona da SAGA de pagamento.

```mermaid
flowchart TB
    user["Cliente / Mecânico"]

    subgraph external["Serviços externos"]
        mp["Mercado Pago<br/>Checkout Pro + Webhook"]
        mail["Provedor SMTP<br/>e-mail com orçamento e checkout"]
        dd["Datadog SaaS<br/>APM, logs, métricas e dashboards"]
    end

    subgraph aws["AWS"]
        subgraph edge["Entrada pública"]
            api["Amazon API Gateway<br/>HTTP API"]
            alb["Application Load Balancer<br/>Ingress compartilhado"]
        end

        subgraph lambda["AWS Lambda"]
            auth["Auth Lambda<br/>autenticação do cliente"]
            budget["Budget Form Lambda<br/>aprovação / rejeição"]
        end

        subgraph eks["Amazon EKS"]
            registry["Registry<br/>clientes, veículos e mecânicos"]
            inventory["Inventory<br/>serviços, peças e estoque"]
            operation["Operation<br/>ordens e orçamentos"]
            payment["Payment<br/>checkout e pagamentos"]
            orchestrator["Orchestrator<br/>SAGA de pagamento"]
            agent["Datadog Agent<br/>APM / logs / métricas"]
        end

        subgraph messaging["Amazon SQS Standard"]
            sagaQueue["service-order-orchestrator-queue"]
            paymentQueue["payment-command-queue"]
            operationQueue["operation-command-queue"]
            sagaDlq["orchestrator DLQ"]
            paymentDlq["payment DLQ"]
            operationDlq["operation DLQ"]
        end

        subgraph data["Persistência por serviço"]
            subgraph rds["Amazon RDS PostgreSQL"]
                registryDb[("Registry DB")]
                inventoryDb[("Inventory DB")]
                operationDb[("Operation DB<br/>+ Outbox / Inbox")]
                paymentDb[("Payment DB<br/>+ Outbox / Inbox")]
            end
            orchestratorDb[("Amazon DynamoDB<br/>SAGA + History + Outbox / Inbox")]
        end

        secrets["AWS Secrets Manager<br/>pitflow/bootstrap"]
    end

    user -->|"HTTPS"| api
    api -->|"POST /auth/customer"| auth
    api -->|"GET/POST /customer/budget"| budget
    api -->|"demais rotas HTTP"| alb
    alb --> registry
    alb --> inventory
    alb --> operation
    alb --> payment

    budget -->|"decisão do orçamento"| operation
    operation -->|"HTTP interno: clientes e veículos"| registry
    operation -->|"HTTP interno: catálogo e estoque"| inventory

    registry --> registryDb
    inventory --> inventoryDb
    operation --> operationDb
    payment --> paymentDb
    orchestrator --> orchestratorDb
    auth -->|"consulta de autenticação"| registryDb

    operation -.->|"eventos via Outbox"| sagaQueue
    payment -.->|"eventos via Outbox"| sagaQueue
    sagaQueue -.-> orchestrator
    orchestrator -.->|"CreatePayment"| paymentQueue
    paymentQueue -.-> payment
    orchestrator -.->|"comandos de atualização / compensação"| operationQueue
    operationQueue -.-> operation

    sagaQueue -.->|"após 5 falhas"| sagaDlq
    paymentQueue -.->|"após 5 falhas"| paymentDlq
    operationQueue -.->|"após 5 falhas"| operationDlq

    payment <-->|"API de checkout / consulta"| mp
    mp -->|"Webhook HTTPS"| api
    operation -->|"orçamento e link de pagamento"| mail
    mail --> user

    secrets -.->|"configuração e credenciais"| lambda
    secrets -.->|"configuração e credenciais"| eks
    registry -.-> agent
    inventory -.-> agent
    operation -.-> agent
    payment -.-> agent
    orchestrator -.-> agent
    agent -.->|"telemetria"| dd

    classDef actor fill:#fff4cc,stroke:#a66f00,color:#332200;
    classDef edgeNode fill:#e6f2ff,stroke:#2f6fad,color:#102a43;
    classDef service fill:#e8f5e9,stroke:#388e3c,color:#173b19;
    classDef message fill:#fff3e0,stroke:#ef6c00,color:#4e2600;
    classDef database fill:#f3e5f5,stroke:#7b1fa2,color:#32103d;
    classDef externalNode fill:#f5f5f5,stroke:#616161,color:#212121;
    classDef platform fill:#e0f7fa,stroke:#00838f,color:#123b40;

    class user actor;
    class api,alb edgeNode;
    class auth,budget,registry,inventory,operation,payment,orchestrator service;
    class sagaQueue,paymentQueue,operationQueue,sagaDlq,paymentDlq,operationDlq message;
    class registryDb,inventoryDb,operationDb,paymentDb,orchestratorDb database;
    class mp,mail,dd externalNode;
    class secrets,agent platform;
```

## Leitura do diagrama

- Setas contínuas representam chamadas síncronas por HTTPS/HTTP ou acesso ao
  banco pertencente ao componente.
- Setas pontilhadas entre serviços e filas representam mensagens assíncronas
  publicadas e consumidas via SQS.
- Registry, Inventory, Operation e Payment possuem persistência PostgreSQL
  isolada. Nenhum microsserviço acessa o banco de outro microsserviço.
- O Orchestrator não possui API REST de negócio. Ele coordena a SAGA por SQS e
  mantém estado, histórico, Inbox e Outbox no DynamoDB.
- Operation e Payment gravam eventos em Outbox no mesmo commit da alteração
  local. Os consumidores usam Inbox e `messageId` para idempotência.
- Cada fila principal possui DLQ e move a mensagem após cinco falhas de
  processamento.
- O webhook do Mercado Pago entra pela mesma API pública e é processado pelo
  Payment.
- A Lambda de autenticação é uma exceção de borda da solução acadêmica: ela
  consulta diretamente o banco do Registry. As comunicações entre os
  microsserviços permanecem restritas a HTTP e SQS.

## Documentos relacionados

- [ADR da SAGA orquestrada e mensageria SQS](adr/ADR-001-saga-messaging.md)
- [Contrato AsyncAPI da SAGA](../contracts/asyncapi/pitflow-saga-v1.yaml)
- [Modelo DynamoDB do Orchestrator](https://github.com/pitflow-so/pitflow-orchestrator/blob/main/docs/DYNAMODB_DATA_MODEL.md)
