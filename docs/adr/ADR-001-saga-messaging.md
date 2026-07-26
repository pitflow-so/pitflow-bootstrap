# ADR-001 — SAGA orquestrada e mensageria do pagamento

- Status: Aceita
- Data: 26/07/2026
- Escopo: Operation, Orchestrator e Payment

## Contexto

A aprovação de um orçamento inicia um fluxo distribuído que cria um checkout no
Mercado Pago, aguarda o pagamento e libera a ordem de serviço. Não existe
transação ACID entre PostgreSQL, DynamoDB, SQS e Mercado Pago.

O projeto precisa atender ao prazo acadêmico, operar no AWS Learner Lab e manter
um caminho realista de evolução comercial. Nesta entrega não haverá serviço nem
fila exclusiva de notificações.

## Decisão

1. Usar SAGA orquestrada pelo `pitflow-orchestrator`.
2. Persistir a SAGA em DynamoDB single-table, com escrita condicional.
3. Usar SQS Standard e assumir entrega pelo menos uma vez, duplicatas e ordem
   eventual.
4. Usar três filas de entrada:
   - `service-order-orchestrator-queue`;
   - `payment-command-queue`;
   - `operation-command-queue`.
5. Cada fila terá DLQ, long polling, criptografia gerenciada pelo SQS e
   `maxReceiveCount=5`.
6. Operation e Payment usarão transactional outbox no PostgreSQL.
7. Orchestrator usará outbox no DynamoDB e `TransactWriteItems`.
8. Todo consumidor manterá inbox/idempotência por `messageId`.
9. Todo envelope terá `schemaVersion`, `messageId`, `type`, `occurredAt`,
   `correlationId`, `sagaId`, `serviceOrderId` e `payload`.
10. A primeira decisão de orçamento vence. Duplicatas da mesma decisão não
    repetem efeitos; decisão oposta não sobrescreve a anterior.
11. O Operation enviará o e-mail com o link do pagamento ao consumir
    `MarkServiceOrderAwaitingPayment`. Não haverá fila de notificação no MVP.
12. O Orchestrator só concluirá a SAGA após receber
    `ServiceOrderReadyForExecution`.

## Fluxo principal

```text
ServiceOrderBudgetApproved
  -> CreatePayment
  -> PaymentLinkCreated
  -> MarkServiceOrderAwaitingPayment
  -> ServiceOrderAwaitingPayment
  -> PaymentApproved
  -> MarkServiceOrderReadyForExecution
  -> ServiceOrderReadyForExecution
  -> SAGA COMPLETED
```

## Semântica operacional

- O consumidor confirma a mensagem somente após persistir seu efeito local.
- Erro transitório não confirma a mensagem; o SQS realiza nova entrega.
- Erro definitivo deve ser registrado e, após cinco entregas, seguir para DLQ.
- Mensagens duplicadas retornam o resultado lógico já persistido.
- Evento fora de ordem não avança a máquina de estados.
- Publishers usam claim/lease para permitir múltiplas réplicas sem publicação
  concorrente do mesmo item.
- A tentativa `AFTER_COMMIT` é apenas otimização; o scheduler recupera itens
  `PENDING` após queda.
- Payloads não carregam JWT, senha, credencial do Mercado Pago ou dados
  sensíveis de cartão.

## IAM no laboratório

Como optei por utilizar minha conta da AWS o workflow do bootstrap usa `LabRole` que eu criei tentando replicar o laboratório, que não deve criar ou anexar políticas
IAM. O Terraform gera `eks_saga_workloads_policy_json`; essa política deverá ser
criada/anexada manualmente à `LabEksNodeRole` (também criada por mim tentando simular o laboratório) no console. Em ambiente comercial,
substituir pelo EKS Pod Identity ou IRSA, com uma role por serviço e permissões
por fila.

## Consequências

### Positivas

- fluxo e compensações ficam explícitos e auditáveis;
- serviços permanecem desacoplados no tempo;
- falhas não perdem eventos após o commit local;
- escala horizontal é possível com idempotência e leases;
- arquitetura atende mensageria, NoSQL e SAGA exigidos na entrega.

### Negativas

- consistência passa a ser eventual;
- cada serviço precisa de outbox/inbox, retry e observabilidade;
- SQS Standard exige tratamento rigoroso de duplicatas e eventos fora de ordem;
- três filas compartilham tipos diferentes de mensagens e exigem validação do
  campo `type`.

## Alternativas rejeitadas

- **SAGA coreografada:** reduz o componente central, mas torna o fluxo e as
  compensações mais difíceis de entender e demonstrar.
- **SQS FIFO:** simplifica parte da ordenação, mas não elimina idempotência e
  adiciona regras de grupo/deduplicação sem benefício suficiente para o MVP.
- **Chamadas HTTP síncronas entre os três serviços:** menor código inicial,
  porém acopla disponibilidade e amplia risco de estado parcial.
- **Serviço/fila de notificação agora:** melhor separação futura, mas aumenta
  infraestrutura e prazo sem ser requisito do fluxo mínimo.

## Pontos de revisão

- Migrar da role do node para Pod Identity/IRSA antes de uso comercial.
- Avaliar FIFO apenas se uma métrica real demonstrar custo relevante de
  reordenação.
- Extrair notificações quando houver mais canais, templates ou requisitos de
  entrega.

