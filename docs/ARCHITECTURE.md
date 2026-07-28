# Arquitetura geral do PitFlow

Este documento apresenta a arquitetura final em dois níveis. A primeira visão
é indicada para apresentação e leitura rápida. A segunda detalha os componentes
implantados na AWS e as integrações da SAGA de pagamento.

## Visão geral simplificada

```mermaid
flowchart LR
    client["Clientes e mecânicos"]
    edge["API Gateway<br/>+ ALB / Ingress"]

    subgraph services["Microsserviços no EKS"]
        registry["Registry<br/>cadastros"]
        inventory["Inventory<br/>catálogo e estoque"]
        operation["Operation<br/>ordens e orçamentos"]
        payment["Payment<br/>checkout e pagamentos"]
        orchestrator["Orchestrator<br/>SAGA"]
    end

    subgraph databases["Persistência isolada"]
        registryDb[("PostgreSQL<br/>Registry")]
        inventoryDb[("PostgreSQL<br/>Inventory")]
        operationDb[("PostgreSQL<br/>Operation")]
        paymentDb[("PostgreSQL<br/>Payment")]
        sagaDb[("DynamoDB<br/>Orchestrator")]
    end

    subgraph queues["Filas SQS da SAGA"]
        sagaQueue["Eventos para<br/>Orchestrator"]
        paymentQueue["Comandos para<br/>Payment"]
        operationQueue["Comandos para<br/>Operation"]
    end

    client -->|"HTTPS"| edge
    edge --> registry
    edge --> inventory
    edge --> operation
    edge --> payment

    registry --> registryDb
    inventory --> inventoryDb
    operation --> operationDb
    payment --> paymentDb
    orchestrator --> sagaDb

    operation -.->|"eventos"| sagaQueue
    payment -.->|"eventos"| sagaQueue
    sagaQueue -.-> orchestrator
    orchestrator -.-> paymentQueue
    paymentQueue -.-> payment
    orchestrator -.-> operationQueue
    operationQueue -.-> operation

    classDef actor fill:#FFF6D8,stroke:#C6A84B,color:#3F3515;
    classDef edgeNode fill:#E8F3FF,stroke:#79A8D8,color:#173B5F;
    classDef registryNode fill:#E5F7EE,stroke:#75B798,color:#204C38;
    classDef inventoryNode fill:#FFF4D9,stroke:#D8B76A,color:#574319;
    classDef operationNode fill:#FDE9DF,stroke:#D89A7B,color:#59301F;
    classDef paymentNode fill:#EEE8FF,stroke:#A996D8,color:#382A64;
    classDef orchestratorNode fill:#FFE8F0,stroke:#D494AB,color:#5F283B;
    classDef databaseNode fill:#F3F0F7,stroke:#A69AAF,color:#39323F;
    classDef queueNode fill:#E5F5F7,stroke:#75B3BB,color:#20484D;

    class client actor;
    class edge edgeNode;
    class registry registryNode;
    class inventory inventoryNode;
    class operation operationNode;
    class payment paymentNode;
    class orchestrator orchestratorNode;
    class registryDb,inventoryDb,operationDb,paymentDb,sagaDb databaseNode;
    class sagaQueue,paymentQueue,operationQueue queueNode;
```

As setas contínuas representam acesso síncrono e persistência. As setas
pontilhadas representam a comunicação assíncrona da SAGA. Registry e Inventory
atendem ao domínio de ordens de forma síncrona, mas não participam diretamente
da SAGA de pagamento.

## Visão técnica da implantação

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

    classDef actor fill:#FFF6D8,stroke:#C6A84B,color:#3F3515;
    classDef edgeNode fill:#E8F3FF,stroke:#79A8D8,color:#173B5F;
    classDef lambdaNode fill:#E6F5FF,stroke:#7BAFCB,color:#214659;
    classDef registryNode fill:#E5F7EE,stroke:#75B798,color:#204C38;
    classDef inventoryNode fill:#FFF4D9,stroke:#D8B76A,color:#574319;
    classDef operationNode fill:#FDE9DF,stroke:#D89A7B,color:#59301F;
    classDef paymentNode fill:#EEE8FF,stroke:#A996D8,color:#382A64;
    classDef orchestratorNode fill:#FFE8F0,stroke:#D494AB,color:#5F283B;
    classDef message fill:#E5F5F7,stroke:#75B3BB,color:#20484D;
    classDef database fill:#F3F0F7,stroke:#A69AAF,color:#39323F;
    classDef externalNode fill:#F3F4F6,stroke:#9CA3AF,color:#30343B;
    classDef platform fill:#E4F6F3,stroke:#77B6AC,color:#214B45;

    class user actor;
    class api,alb edgeNode;
    class auth,budget lambdaNode;
    class registry registryNode;
    class inventory inventoryNode;
    class operation operationNode;
    class payment paymentNode;
    class orchestrator orchestratorNode;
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
