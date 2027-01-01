# Explicação — IDoc/ALE ancorado em mensageria e SQL/Python

Roteiro pra replicar o projeto sozinho e entender o porquê de cada bloco. A âncora aqui não é SQL: é **mensageria**. Se você já operou fila com dead-letter, consumidor idempotente e retry com orçamento, você já sabe IDoc — só não sabe os nomes SAP ainda. Este documento traduz.

## 1. O mapa de tradução

| Você já conhece | No SAP chama | Onde aparece aqui |
|---|---|---|
| Mensagem na fila | IDoc | `EDIDC` (envelope) + `EDIDD` (payload) |
| Envelope/headers | Registro de controle | `ty_control`: `MESTYP`, `IDOCTP`, `SNDPRN`, `DIRECT` |
| Schema do payload | Tipo básico + segmentos | `ORDERS05`, `E1EDK01`, `E1EDP01`… |
| Campo discriminador (`type: "customer_po"`) | Qualificador | `E1EDK02-QUALF = '001'`, `E1EDK14-QUALF = '006'` |
| Objeto aninhado | Hierarquia de segmentos | `SEGNUM`/`PSGNUM`: `E1EDP19` é filho do `E1EDP01` |
| Consumidor | Código de processo + FM inbound | documentado, não criado aqui |
| Ack / nack | Status do IDoc | `53` postado, `51` erro de aplicação |
| Histórico de tentativas | Registros de status | `EDIDS` |
| DLQ + replay | Status de erro + `BD87` | `ZCL_SD_IDOC_STATUS_POLICY` |
| Idempotency key | PO do cliente | `E1EDK02/001` → `VBAK-BSTNK` |
| Routing/subscription | Perfil de parceiro + modelo de distribuição | `WE20`/`BD64`, documentados |
| Schema registry | Definição de segmento | `WE31` |

A diferença que importa: numa fila moderna o broker guarda a mensagem e o consumidor decide; no ALE o **banco guarda tudo** (`EDIDC`/`EDIDD`/`EDIDS` são tabelas) e o status é uma coluna. Por isso monitorar IDoc é `SELECT`, e por isso o histórico de tentativas é consultável — vantagem real do desenho antigo.

## 2. Parser: schema explícito, não achismo (`ZCL_SD_IDOC_ORDERS_PARSER`)

Em Python você faria `Order.model_validate(payload)` e deixaria o Pydantic rejeitar o resto. Aqui o payload é uma tabela de registros crus: cada `EDIDD-SDATA` é uma string de 1000 caracteres onde os campos moram em **offsets fixos** definidos pelo segmento. Não existe nome de campo no fio — existe posição.

Por isso o parser define estruturas locais espelhando o layout (`ty_e1edk01` etc.) e atribui `ls_k01 = ls_segment-sdata`: estrutura só de campos `C` é character-like, então a atribuição fatia a string nos offsets certos. É o equivalente a um `struct.unpack` com formato declarado — e, como lá, se o formato estiver errado, tudo desloca. Daí o aviso no código e no README: confirmar em `WE31` no sistema alvo.

Três decisões pra replicar entendendo:

1. **Qualificador manda.** `E1EDK02` sem olhar o `QUALF` é como ler `payload["reference"]` sem olhar `payload["type"]`: você pega o número errado com confiança. PO do cliente é `001`; área de vendas é `E1EDK14` `006/007/008`. O resto dos qualificadores é ignorado de propósito.
2. **Hierarquia, não posição.** Material (`E1EDP19`) se liga ao item por `PSGNUM = SEGNUM do item`. Ligar por "o próximo segmento depois do item" funciona até o parceiro mandar um segmento a mais no meio — o teste `material_attaches_via_hierarchy` embaralha a ordem pra provar que posição não importa.
3. **Segmento desconhecido avisa, não quebra.** É o `extra = "ignore"` com log: parceiro adiciona segmento, seu inbound não pode cair. Mas segmento standard conhecido e não lido (`E1EDS01` totais etc.) é ignorado **silenciosamente** — senão o aviso vira ruído e ninguém lê o que é novo de verdade. A lista `is_known_ignored` é essa fronteira, explícita.

Quantidade merece nota: `MENGE` viaja como **caractere** no segmento. Converter sem `TRY/CATCH` transforma dado ruim do parceiro em dump da FM inbound — o equivalente a deixar `int(payload["qty"])` estourar no consumidor e derrubar o worker. Aqui vira achado `QUANTITY_NOT_NUMERIC` e status `51` com texto legível.

## 3. Severidade: o que bloqueia e o que só reporta

Mesma disciplina dos degraus anteriores, agora com consequência operacional: achado `E` vira status `51` (IDoc fica em erro, alguém corrige e reprocessa); achado `W` posta com aviso no texto de status.

- **Erro**: sem cabeçalho, cabeçalho duplicado, sem moeda, sem `AG`, sem itens, item sem material, quantidade ≤ 0 ou não numérica, item duplicado, tipo de mensagem/direção errados (erro de roteamento — fail-closed antes de interpretar segmento).
- **Aviso**: sem `WE` (o SD propõe o `AG`), sem área de vendas (determinação pode suprir), segmento desconhecido, sem unidade, sem PO do cliente **no parser**.

O último é a pegadinha didática: no parser é aviso, no handler é bloqueio. Separação de responsabilidade — o parser sabe ler a mensagem; quem sabe que sem chave de idempotência não pode postar é o handler. Igual validação de schema (Pydantic) vs regra de negócio (service).

## 4. Handler: consumidor idempotente (`ZCL_SD_IDOC_INBOUND_HANDLER`)

A ordem das operações é o desenho inteiro:

```
parse → válido? → tem chave? → store: já vi? → creator (≤ 1 vez)
```

- Erro de parse **nem pergunta ao store**: mensagem inválida não merece consulta.
- Store antes do creator, sempre. É o `INSERT ... ON CONFLICT DO NOTHING` conceitual, mas com quatro respostas em vez de duas, porque "já existe" tem sabores: mesmo conteúdo (reenvio, sucesso), conteúdo diferente (conflito, humano), existe-não-sei (assume duplicado).
- Creator no máximo uma vez, e sucesso sem número de documento **não é sucesso** — fail-closed, igual BAPI que retorna limpo sem documento no degrau 7.

O fingerprint é a parte que você já fez em Python: identidade canônica do conteúdo pra comparar reenvio. Aqui é string concatenada ordenada (`parceiro|PO|moeda|item:material:qtd:unidade;…`) em vez de hash — legível no status text e suficiente pra igualdade. Num sistema real ele moraria numa tabela Z com chave única `(parceiro, referência)`, gravada na mesma LUW da criação do pedido: é isso que fecha a corrida entre dois IDocs paralelos, coisa que `SELECT` em `VBAK` não fecha (o clássico check-then-act sem constraint).

Status devolvido como **valor**, não efeito colateral: quem grava `EDIDS` é a FM do código de processo. Handler puro = testável com fakes, igual service com repository injetado. Os testes contam chamadas do creator (`mv_calls`) porque "criou exatamente uma vez" é o contrato — assert no contador, não só no retorno.

## 5. Policy de status: DLQ com orçamento (`ZCL_SD_IDOC_STATUS_POLICY`)

A tabela do README é a tradução direta de operação de fila:

- `WAIT` = mensagem ainda na fila, não é falha. Reprocessar `64` é como dar replay numa mensagem que o consumidor ainda vai pegar: corrida.
- `FIX_FIRST` = poison message determinística: payload/master data errado falha igual toda vez. Replay sem correção é loop com log. `51` é isso; `56` é erro de configuração do consumidor (perfil), nem é o payload.
- `REPROCESS` = falha transitória de infraestrutura (porta/RFC). Só outbound tem essa classe limpa aqui — inbound `51` nunca é "transitório" por si só, porque a aplicação já julgou o conteúdo.
- Orçamento de tentativas vindo do **histórico** (`EDIDS`), não do status atual: status atual não distingue primeira falha da nona idêntica. Passou do limite → `MANUAL`, que é o seu alerta de DLQ com idade/tentativas.

Repara que `FIX_FIRST` não marca `reprocessable = true`. Depois da correção ele reprocessa — mas "corrigi" é afirmação de quem corrigiu. A policy não finge saber. Em Python seria a diferença entre `retryable=True` no erro e o botão de replay que um humano aperta depois do fix.

## 6. Adaptadores: onde o mundo real encosta

`ZCL_SD_IDOC_BAPI_CREATOR` concentra as conversões que IDoc traz de brinde:

- **ALPHA**: número de parceiro/material vem em formato externo (`1000123`), o banco guarda interno com zeros (`0001000123`). Esquecer isso é o bug clássico de "cliente não existe" com cliente existindo. Em SQL seria comparar `varchar` com `char(10)` acolchoado.
- **ISO ≠ SAP**: unidade `PCE` (ISO) vs `ST` (SAP), moeda `EUR` ISO vs código interno. Traduzir via `T006-ISOCODE`; moeda ficou com determinação padrão porque forçar exige decisão + `TCURC` — dito, não escondido.
- **`BSART` ≠ `AUART`**: tipo do PO do cliente não é tipo de ordem de venda. Copiar um pro outro é mapping preguiçoso que quebra em produção. `AUART` é configuração.
- **Commit/rollback**: só commita com `BAPIRET2` limpo **e** número de documento; qualquer `E`/`A` → rollback. Mesma regra do degrau 7.

`ZCL_SD_IDOC_VBAK_STORE` é o adaptador honesto-sobre-o-limite: prova existência por `BSTNK`, não identidade. Por isso retorna `UNKNOWN` e o handler assume duplicado. Quando replicar, escreve esse limite no código como está aqui — limite documentado é engenharia; limite escondido é incidente futuro.

## 7. Monitor: `SELECT` com decisão (`ZSD_IDOC_MONITOR`)

Duas queries set-based (`EDIDC` da seleção, `EDIDS` dos listados via `FOR ALL ENTRIES`), agregação em memória, decisão da policy por linha. Nada de `SELECT` dentro do `LOOP` de exibição — degrau 2 aplicado.

E ele **não reprocessa**, de propósito: reprocesso mora em `BD87`/`RBDMANI2`/`RBDAPP01`/`RSEOUT00`, que gravam status e respeitam lock de perfil. Monitor que também executa é como dois consumidores sem lock na mesma mensagem. Em Python: dashboard de DLQ não é o worker de replay.

## 8. Roteiro de replicação

1. Escreve o parser com as estruturas de segmento e os testes de offset primeiro — monta `SDATA` nos offsets reais no teste, como aqui, pra layout errado falhar no teste e não no parceiro.
2. Validação com severidade e a lista de segmentos conhecidos-ignorados.
3. Fingerprint + interfaces de store/creator + handler com fakes contando chamadas.
4. Policy de status como função pura + contagem de tentativas do histórico.
5. Adaptadores BAPI/VBAK por último, com as conversões ALPHA/ISO e os limites escritos.
6. Monitor read-only ligando `EDIDC`/`EDIDS` na policy.
7. `abaplint` 0 issues; README honesto sobre o que não rodou.

Num sistema de prática, o passo seguinte seria o entorno: `WE20` (parceiro/processo), FM inbound chamando o handler, `WE19` pra disparar IDoc de teste, `BD87` pra reprocessar e provar que o segundo pedido não nasce. Sem sistema, isso fica documentado — não simulado.

## 9. O que este degrau prova numa entrevista

Que você entende IDoc como mensageria com estado persistido: envelope vs payload, qualificador como discriminador, hierarquia de segmentos, status como máquina de estados operacional (não semáforo), idempotência como pré-condição de reprocessamento seguro, e a fronteira entre núcleo testável e adaptador que encosta no standard. E que você sabe onde o standard já resolve (`IDOC_INPUT_ORDERS`) e o que um requisito real adicionaria por cima.
